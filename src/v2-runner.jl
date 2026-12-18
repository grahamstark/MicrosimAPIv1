#=
microapi runs: checking and resolving a run request, and the queue that executes runs.

The queue works as v1's does (`scotben-runner.jl`): handler tasks take the oldest pending
run with `for update skip locked`; a run that throws is logged with its backtrace and marked
`failed`, and the handler carries on; if marking it failed throws too, the handler dies and
`watch_handlers` stops the process so systemd restarts it.
=#

"""
The set `ref` (a name or an id) of subsystem `path`, as (id, values), or `nothing`. Named
sets are looked up first, then stored ones.
"""
function resolve_set( ed::MicroapiEdition, path::AbstractString, ref::AbstractString )
    n = find_named( ed, path, ref )
    isnothing( n ) || return (n.id, n.values)
    s = load_v2_set( String( ref ), ed.model, ed.edition, String( path ))
    return isnothing( s ) ? nothing : (s["id"], s["values"])
end

"""
The compared pairs a `compare` value means, for `n` scenarios, or `nothing` if it's not valid.
"""
function compare_pairs( compare, n::Int )
    compare == "first" && return [[0, i] for i in 1:n-1]
    compare == "previous" && return [[i-1, i] for i in 1:n-1]
    compare isa AbstractVector || return nothing
    pairs = Vector{Int}[]
    for p in compare
        (p isa AbstractVector && length( p ) == 2 && all( x -> x isa Integer && 0 <= x < n, p )) || return nothing
        p[1] < p[2] || return nothing   # compare a later scenario with an earlier one
        push!( pairs, [Int( p[1] ), Int( p[2] )] )
    end
    return isempty( pairs ) ? nothing : pairs
end

"""
Check a run request and resolve it: names become set ids, defaults are filled in, outputs
are sorted. Throws a 400 or 422 `MicroapiProblem` listing every problem. The result is what
the run's id is computed from (with the model versions).
"""
function resolve_run_request( ed::MicroapiEdition, body )::MicroapiJSON
    body isa AbstractDict || throw( bad_request( "expected a JSON object" ))
    for k in keys( body )
        k in ("scenarios", "settings", "compare", "outputs") || throw( bad_request( "unexpected field $k" ))
    end
    scs = Base.get( body, "scenarios", nothing )
    (scs isa AbstractVector && ! isempty( scs )) || throw( bad_request( "expected a non-empty list of scenarios" ))
    errors = Dict{String,Any}[]
    n = length( scs )
    if ! (ed.min_scenarios <= n <= ed.max_scenarios)
        push!( errors, err( "scenarios", "this edition takes $(ed.min_scenarios == ed.max_scenarios ? ed.min_scenarios :
               "$(ed.min_scenarios) to $(ed.max_scenarios)") scenarios, not $n" ))
    end
    resolved = MicroapiJSON[]
    for (i, sc) in enumerate( scs )
        where = "scenarios.$(i-1)"
        if ! (sc isa AbstractDict)
            push!( errors, err( where, "must be an object" )); continue
        end
        for k in keys( sc )
            k in ("label", "base", "system") || push!( errors, err( "$where.$k", "isn't a scenario field" ))
        end
        out = MicroapiJSON( "label"=>string( Base.get( sc, "label", "Scenario $i" )), "system"=>MicroapiJSON() )
        if haskey( sc, "base" )
            if isnothing( ed.base_subsystem )
                push!( errors, err( "$where.base", "this edition doesn't take a base" ))
            else
                r = resolve_set( ed, ed.base_subsystem, string( sc["base"] ))
                isnothing( r ) ? push!( errors, err( "$where.base", "no set $(sc["base"]) of $(ed.base_subsystem)" )) :
                                 (out["base"] = r[1])
            end
        elseif ed.base_required
            push!( errors, err( "$where.base", "is required: name a set of $(ed.base_subsystem), e.g. one of its named sets" ))
        end
        system = Base.get( sc, "system", MicroapiJSON() )
        if ! (system isa AbstractDict)
            push!( errors, err( "$where.system", "must be an object" ))
        else
            problems = page_problems( ed, system, where )
            append!( errors, problems )
            if isempty( problems )
                for (p, ref) in system
                    r = resolve_set( ed, p, string( ref ))
                    isnothing( r ) ? push!( errors, err( "$where.system.$p", "no set $ref of $p" )) :
                                     (out["system"][p] = r[1])
                end
            end
        end
        push!( resolved, out )
    end
    settings = MicroapiJSON()
    given = Base.get( body, "settings", MicroapiJSON() )
    if ! (given isa AbstractDict)
        push!( errors, err( "settings", "must be an object" ))
    else
        for (p, ref) in given
            node = Base.get( ed.nodes, p, nothing )
            if isnothing( node ) || node.role != "settings"
                push!( errors, err( "settings.$p", "isn't a settings subsystem of this edition" ))
            else
                r = resolve_set( ed, p, string( ref ))
                isnothing( r ) ? push!( errors, err( "settings.$p", "no set $ref of $p" )) : (settings[p] = r[1])
            end
        end
        for (p, node) in ed.nodes   # every settings subsystem gets a set
            (node.role == "settings" && ! haskey( settings, p )) || continue
            d = find_named( ed, p, "default" )
            isnothing( d ) ? push!( errors, err( "settings.$p", "is required" )) : (settings[p] = d.id)
        end
    end
    compare = Base.get( body, "compare", "first" )
    isnothing( compare_pairs( compare, n )) && n > 1 &&
        push!( errors, err( "compare", "must be first, previous, or a list of [earlier, later] scenario indexes" ))
    catalogue = Set( o["item"] for o in ed.outputs )
    outputs = Base.get( body, "outputs", nothing )
    if isnothing( outputs )
        outputs = sort( collect( catalogue ))
    elseif ! (outputs isa AbstractVector)
        push!( errors, err( "outputs", "must be a list of output items" )); outputs = String[]
    else
        for o in outputs
            o in catalogue || push!( errors, err( "outputs", "no output item $o" ))
        end
        outputs = sort( unique( string.( outputs )); by=utf16 )
    end
    isempty( errors ) || throw( invalid( errors; title="Invalid run" ))
    return MicroapiJSON( "scenarios"=>resolved, "settings"=>settings, "compare"=>compare, "outputs"=>outputs )
end

run_content( ed::MicroapiEdition, request ) =
    merge( MicroapiJSON( "model"=>ed.model, "edition"=>ed.edition, "versions"=>ed.versions ), request )

"""The run's microapi JSON, from its database row."""
function run_json( row )
    out = MicroapiJSON( "id"=>row.id, "model"=>row.model, "edition"=>row.edition, "status"=>row.status,
        "request"=>parse_json( row.request_json ), "versions"=>parse_json( row.versions_json ),
        "created"=>row.created_iso, "started"=>nothing_if_missing( row.started_iso ),
        "finished"=>nothing_if_missing( row.finished_iso ), "error"=>nothing_if_missing( row.error ),
        "queue_position"=>queue_position( row ))
    p = load_v2_progress( row.id )
    out["progress"] = isnothing( p ) ? MicroapiJSON( "phase"=>row.status ) : p
    return out
end

# ------------------------------------------------------------------ the queue

"""Compose every scenario of a run and run the model; store the outputs it asked for."""
function execute_v2_run( row )
    ed = get_edition( row.model, row.edition )
    req = parse_json( row.request_json )
    scenarios = map( req["scenarios"] ) do sc
        base = haskey( sc, "base" ) ? (sc["base"], resolve_set( ed, ed.base_subsystem, sc["base"] )[2]) : nothing
        pages = Pair{String,MicroapiJSON}[p => resolve_set( ed, p, id )[2] for (p, id) in sc["system"]]
        # the key identifies what the scenario computes, so results for a base can be reused
        key = canonical_json( MicroapiJSON( "base"=>Base.get( sc, "base", nothing ), "system"=>sc["system"] ))
        (system = ed.compose( base, pages ), label = sc["label"], key = key)
    end
    outputs = ed.run( row.id, scenarios, p -> record_v2_progress!( row.id, p ))
    wanted = Set( req["outputs"] )
    save_v2_outputs!( row.id, filter( kv -> kv[1][1] in wanted, outputs ))
    finish_v2_run!( row.id, "succeeded" )
end

function grab_v2_runs_from_queue( handler_number::Integer )
    while true
        row = claim_next_v2_run()
        if isnothing( row )
            sleep( 1 )
            continue
        end
        @info "microapi run $(row.id) ($(row.model)/$(row.edition)) started in handler $handler_number"
        try
            @time execute_v2_run( row )
            @info "microapi run $(row.id) succeeded"
        catch e
            @error "microapi run failed in handler $handler_number" row.id exception=(e, catch_backtrace())
            finish_v2_run!( row.id, "failed"; error="The model run failed. The details have been logged on the server." )
        end
    end
end

"""Start `num_handlers` tasks running microapi runs. Watch them with `watch_handlers`."""
function create_v2_queues( num_handlers=2 )
    return [Threads.@spawn grab_v2_runs_from_queue( i ) for i in 1:num_handlers]
end
