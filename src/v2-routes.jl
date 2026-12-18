#=
The microapi routes (spec 0.2), one handler per route in the spec's `openapi.yaml`.
They sit beside v1's routes in the same Oxygen server; none of v1's paths start with
`/models`. Handlers throw `MicroapiProblem`s for errors; `microapi_guard` (v2-problems.jl),
which wraps every handler's body, turns those into responses.
=#

const ED = "/models/{model}/editions/{edition}"

"""The request body as parsed JSON; a 400 if it's missing or isn't JSON."""
function body_json( req::HTTP.Request )
    s = String( copy( req.body ))
    isempty( strip( s )) && throw( bad_request( "expected a JSON body" ))
    try
        return JSON.parse( s; dicttype=MicroapiJSON )
    catch
        throw( bad_request( "the body isn't valid JSON" ))
    end
end

query( req::HTTP.Request, key::String ) = Base.get( queryparams( req ), key, nothing )

"""A description with child subsystems below `depth` cut down to their key and text."""
function trim_depth( items, depth::Int )
    map( items ) do it
        if it["kind"] == "group"
            merge( it, MicroapiJSON( "items"=>trim_depth( it["items"], depth )))
        elseif it["kind"] == "subsystem" && haskey( it, "items" )
            depth <= 0 ? MicroapiJSON( k=>v for (k, v) in it if k ∉ ("items", "rules", "x-unsupported") ) :
                         merge( it, MicroapiJSON( "items"=>trim_depth( it["items"], depth - 1 )))
        else
            it
        end
    end
end

"""
What differs between two sets' values, following the description: child subsystems are
compared field by field; arrays, sets and maps are compared whole.
"""
function value_changes( items, to, from, prefix="" )
    out = MicroapiJSON[]
    for it in flat_items( items )
        k = it["key"]
        a, b = Base.get( to, k, nothing ), Base.get( from, k, nothing )
        if it["kind"] == "subsystem" && a isa AbstractDict && b isa AbstractDict
            append!( out, value_changes( Base.get( it, "items", Any[] ), a, b, prefix * k * "." ))
        elseif a != b
            push!( out, MicroapiJSON( "key"=>prefix * k, "from"=>b, "to"=>a ))
        end
    end
    return out
end

"""The set `ref` of `path` as microapi JSON, named or stored, or a 404."""
function set_json( ed::MicroapiEdition, path::AbstractString, ref::AbstractString )
    n = find_named( ed, path, ref )
    isnothing( n ) || return named_json( n )
    s = load_v2_set( String( ref ), ed.model, ed.edition, String( path ))
    isnothing( s ) && throw( not_found( "no set $ref of $path" ))
    return s
end

function run_row( ed::MicroapiEdition, run::AbstractString )
    row = load_v2_run_row( String( run ))
    (isnothing( row ) || row.model != ed.model || row.edition != ed.edition) && throw( not_found( "no run $run" ))
    return row
end

const OUTPUT_CONTENT_TYPES = Dict( "html"=>"text/html; charset=utf-8", "svg"=>"image/svg+xml",
    "json"=>"application/json", "csv"=>"text/csv; charset=utf-8", "typ"=>"text/plain; charset=utf-8" )

function zip_response( path::AbstractString, filename::AbstractString )
    isfile( path ) || throw( not_found( "the bundle's file is no longer on the server" ))
    return HTTP.Response( 200, ["Content-Type"=>"application/zip",
        "Content-Disposition"=>"attachment; filename=\"$filename\""]; body=read( path ))
end

# ------------------------------------------------------------------ models

@get "/models" function( req::HTTP.Request )
    microapi_guard() do
        json_response( 200, MicroapiJSON( "items"=>[model_json( m ) for m in models_on_server()], "next_cursor"=>nothing ))
    end
end

@get "/models/{model}" function( req::HTTP.Request, model::String )
    microapi_guard() do
        json_response( 200, model_json( model ))
    end
end

@get ED function( req::HTTP.Request, model::String, edition::String )
    microapi_guard() do
        json_response( 200, edition_json( get_edition( model, edition )))
    end
end

# ------------------------------------------------------------------ subsystems

@get "$ED/subsystems" function( req::HTTP.Request, model::String, edition::String )
    microapi_guard() do
        ed = get_edition( model, edition )
        json_response( 200, MicroapiJSON( "items"=>[node_summary( ed.nodes[p] ) for p in ed.top] ))
    end
end

@get "$ED/subsystems/{path}" function( req::HTTP.Request, model::String, edition::String, path::String )
    microapi_guard() do
        ed = get_edition( model, edition )
        json_response( 200, node_json( ed, get_node( ed, path )))
    end
end

@get "$ED/subsystems/{path}/description" function( req::HTTP.Request, model::String, edition::String, path::String )
    microapi_guard() do
        ed = get_edition( model, edition )
        d = get_node( ed, path ).description
        depth = query( req, "depth" )
        if ! isnothing( depth )
            n = tryparse( Int, depth )
            (isnothing( n ) || n < 0) && throw( bad_request( "depth must be a whole number, 0 or more" ))
            d = merge( d, MicroapiJSON( "items"=>trim_depth( d["items"], n )))
        end
        json_response( 200, d )
    end
end

@get "$ED/subsystems/{path}/sets" function( req::HTTP.Request, model::String, edition::String, path::String )
    microapi_guard() do
        ed = get_edition( model, edition )
        get_node( ed, path )
        json_response( 200, MicroapiJSON( "items"=>[named_summary( s ) for s in Base.get( ed.named, path, NamedSet[] )],
                                          "next_cursor"=>nothing ))
    end
end

@post "$ED/subsystems/{path}/sets" function( req::HTTP.Request, model::String, edition::String, path::String )
    microapi_guard() do
        ed = get_edition( model, edition )
        node = get_node( ed, path )
        body = body_json( req )
        (body isa AbstractDict && haskey( body, "values" )) || throw( bad_request( "expected {\"values\": {...}}" ))
        for k in keys( body )
            k in ("values", "text", "dates") || throw( bad_request( "unexpected field $k" ))
        end
        vals, filled, errors = validate_values( node.description, body["values"] )
        isempty( errors ) || throw( invalid( errors ))
        id = set_id( ed, path, vals )
        is_new = store_v2_set!( id, ed.model, ed.edition, path, vals, Base.get( body, "text", nothing ), Base.get( body, "dates", nothing ))
        out = MicroapiJSON( "id"=>id, "subsystem"=>path, "values"=>vals )
        for k in ("text", "dates")
            haskey( body, k ) && (out[k] = body[k])
        end
        isempty( filled ) || (out["filled"] = filled)
        loc = "/models/$model/editions/$edition/subsystems/$path/sets/$id"
        is_new ? json_response( 201, out; headers=["Location"=>loc] ) : json_response( 200, out )
    end
end

@get "$ED/subsystems/{path}/sets/{set}" function( req::HTTP.Request, model::String, edition::String, path::String, set::String )
    microapi_guard() do
        ed = get_edition( model, edition )
        get_node( ed, path )
        json_response( 200, set_json( ed, path, set ))
    end
end

@get "$ED/subsystems/{path}/sets/{set}/changes" function( req::HTTP.Request, model::String, edition::String, path::String, set::String )
    microapi_guard() do
        ed = get_edition( model, edition )
        against = query( req, "against" )
        isnothing( against ) && throw( bad_request( "give the set to compare with as ?against=" ))
        a, b = set_json( ed, path, set ), set_json( ed, path, against )
        changes = value_changes( get_node( ed, path ).description["items"], a["values"], b["values"] )
        json_response( 200, MicroapiJSON( "set"=>a["id"], "against"=>b["id"], "changes"=>changes ))
    end
end

@post "$ED/subsystems/{path}/validate" function( req::HTTP.Request, model::String, edition::String, path::String )
    microapi_guard() do
        ed = get_edition( model, edition )
        node = get_node( ed, path )
        body = body_json( req )
        (body isa AbstractDict && haskey( body, "values" )) || throw( bad_request( "expected {\"values\": {...}}" ))
        _, _, errors = validate_values( node.description, body["values"] )
        isempty( errors ) || throw( invalid( errors ))
        json_response( 204, nothing )
    end
end

# ------------------------------------------------------------------ outputs and runs

@get "$ED/outputs" function( req::HTTP.Request, model::String, edition::String )
    microapi_guard() do
        json_response( 200, MicroapiJSON( "items"=>get_edition( model, edition ).outputs ))
    end
end

@post "$ED/runs" function( req::HTTP.Request, model::String, edition::String )
    microapi_guard() do
        ed = get_edition( model, edition )
        request = resolve_run_request( ed, body_json( req ))
        id = string( content_id( "run", run_content( ed, request )))
        is_new = create_v2_run!( id, ed.model, ed.edition, request, ed.versions )
        out = run_json( load_v2_run_row( id ))
        is_new ? json_response( 202, out; headers=["Location"=>"/models/$model/editions/$edition/runs/$id"] ) :
                 json_response( 200, out )
    end
end

@get "$ED/runs/{run}" function( req::HTTP.Request, model::String, edition::String, run::String )
    microapi_guard() do
        row = run_row( get_edition( model, edition ), run )
        headers = row.status in ("pending", "running") ? ["Retry-After"=>"2"] : Pair{String,String}[]
        json_response( 200, run_json( row ); headers=headers )
    end
end

@post "$ED/runs/{run}/cancel" function( req::HTTP.Request, model::String, edition::String, run::String )
    microapi_guard() do
        row = run_row( get_edition( model, edition ), run )
        cancel_v2_run!( row.id ) || throw( conflict( "only a pending run can be cancelled; this one is $(row.status)" ))
        json_response( 200, run_json( load_v2_run_row( row.id )))
    end
end

function finished_row( ed, run )
    row = run_row( ed, run )
    row.status == "succeeded" || throw( conflict( "the run is $(row.status), so it has no outputs yet" ))
    return row
end

@get "$ED/runs/{run}/outputs" function( req::HTTP.Request, model::String, edition::String, run::String )
    microapi_guard() do
        ed = get_edition( model, edition )
        row = finished_row( ed, run )
        stored = v2_output_keys( row.id )
        items = MicroapiJSON[]
        for o in ed.outputs
            fmts = [f for f in o["formats"] if (o["item"], f) in stored]
            isempty( fmts ) || push!( items, merge( o, MicroapiJSON( "formats"=>fmts )))
        end
        json_response( 200, MicroapiJSON( "items"=>items ))
    end
end

@get "$ED/runs/{run}/outputs/{item}" function( req::HTTP.Request, model::String, edition::String, run::String, item::String )
    microapi_guard() do
        ed = get_edition( model, edition )
        row = finished_row( ed, run )
        entry = findfirst( o -> o["item"] == item, ed.outputs )
        isnothing( entry ) && throw( not_found( "no output item $item" ))
        pair = query( req, "pair" )
        (isnothing( pair ) || pair == "0,1") || throw( not_found( "this run compares only scenarios 0 and 1" ))
        stored = [f for (i, f) in v2_output_keys( row.id ) if i == item]
        isempty( stored ) && throw( not_found( "this run has no $item output" ))
        fmt = something( query( req, "format" ), first( [f for f in ed.outputs[entry]["formats"] if f in stored] ))
        fmt in stored || throw( not_found( "no $fmt format of $item for this run" ))
        data = load_v2_output( row.id, item, fmt )
        fmt == "zip" && return zip_response( data, "$item-$(row.id).zip" )
        return HTTP.Response( 200, ["Content-Type"=>Base.get( OUTPUT_CONTENT_TYPES, fmt, "application/octet-stream" )]; body=data )
    end
end

@get "$ED/runs/{run}/bundle.zip" function( req::HTTP.Request, model::String, edition::String, run::String )
    microapi_guard() do
        row = finished_row( get_edition( model, edition ), run )
        data = load_v2_output( row.id, "phunpack", "zip" )
        isnothing( data ) && throw( not_found( "this run has no bundle" ))
        return zip_response( data, "scotben-$(row.id).zip" )
    end
end
