#=
ScotBen as a microapi model.

Two editions, as in v1: `simple-2026a` (with the curated `SimpleParams` page) and
`basic-income-2026a` (with `UBIParams`). Both also offer every sub-struct of
`TaxBenefitSystem` as a page of its own (`it`, `ni`, `uc`, `lmt.premia`, ...), generated from
the structs themselves, and `TaxBenefitSystem` as the base subsystem, whose named sets are the
current-law systems from ScotBen's `params/` loaders.

A run takes exactly two scenarios, base and reform, because MicroVisualisations builds its
tables and charts for a pair. The work is the same as v1's `do_run`.
=#

const SCOTBEN = "scotben"
const SCOTBEN_BASE = "TaxBenefitSystem"
# Financial years offered as named bases. 2027 is left out: the Scottish 2027-28 system needs
# lha_rates_scotland_2026_27.csv, which isn't in the augdata artifact yet.
const SCOTBEN_YEARS = [2025, 2026]

fin_year_label( y ) = "$y-$(lpad( (y + 1) % 100, 2, '0' ))"

# ------------------------------------------------------------------ rules

"""
Rules between ScotBen's paired rate and band arrays. Income tax keeps one fewer threshold than
rates; NI keeps a band for every rate, the last a very large number. Rules the current-law
systems don't satisfy are dropped with a warning (see `keep_valid_rules`).
"""
function rate_band_rules( rates::String, bands::String, relation::String )
    [MicroapiJSON( "kind"=>"length", "keys"=>[bands, rates], "relation"=>relation ),
     MicroapiJSON( "kind"=>"increasing", "keys"=>[bands] )]
end

const SCOTBEN_MODEL_RULES = Dict{String,Vector{MicroapiJSON}}(
    "it" => vcat(
        rate_band_rules( "non_savings_rates", "non_savings_thresholds", "one_fewer" ),
        rate_band_rules( "savings_rates", "savings_thresholds", "one_fewer" ),
        rate_band_rules( "dividend_rates", "dividend_thresholds", "one_fewer" ),
        rate_band_rules( "property_rates", "property_thresholds", "one_fewer" )),
    "ni" => vcat(
        rate_band_rules( "primary_class_1_rates", "primary_class_1_bands", "equal" ),
        rate_band_rules( "secondary_class_1_rates", "secondary_class_1_bands", "equal" ),
        rate_band_rules( "class_4_rates", "class_4_bands", "equal" )))

const SCOTBEN_CURATED_RULES = vcat(
    rate_band_rules( "taxrates", "taxbands", "one_fewer" ),
    rate_band_rules( "nirates", "nibands", "one_fewer" ))

"""
The rules among `rules` that `values` satisfies. ScotBen has some unused rate structures
(e.g. empty property tax arrays) that a general rule wouldn't fit.
"""
function keep_valid_rules( rules, values, where )
    kept = MicroapiJSON[]
    for r in rules
        errors = Dict{String,Any}[]
        check_rule!( errors, r, values, "" )
        if isempty( errors )
            push!( kept, r )
        else
            @warn "dropping rule for $where: current law doesn't satisfy it" r errors
        end
    end
    return kept
end

# ------------------------------------------------------------------ periods

"""
Which amounts are weekly, monthly or annual, found by running `weeklyise!` on a copy of `sys`
and comparing every number before and after. Returns dotted path => "month" | "year".
Amounts `weeklyise!` doesn't touch (weekly amounts, rates, ages) get no period.
"""
function detect_periods( sys::TaxBenefitSystem )::Dict{String,String}
    before = struct_values( sys )
    w = deepcopy( sys )
    weeklyise!( w )
    after = struct_values( w )
    out = Dict{String,String}()
    function ratio_period( b, a )
        (isnum( b ) && isnum( a ) && a != 0 && b != 0) || return nothing
        r = b / a
        isapprox( r, WEEKS_PER_YEAR; rtol=1e-6 ) && return "year"
        isapprox( r, WEEKS_PER_MONTH; rtol=1e-6 ) && return "month"
        return nothing
    end
    function walk( b, a, prefix )
        for (k, bv) in b
            av = Base.get( a, k, nothing )
            path = prefix * k
            if bv isa AbstractDict && av isa AbstractDict
                walk( bv, av, path * "." )
            elseif bv isa AbstractVector && av isa AbstractVector && length( bv ) == length( av )
                for (x, y) in zip( bv, av )
                    p = ratio_period( x, y )
                    if ! isnothing( p )
                        out[path] = p
                        break
                    end
                end
            else
                p = ratio_period( bv, av )
                isnothing( p ) || (out[path] = p)
            end
        end
    end
    walk( before, after, "" )
    return out
end

"""The entries of a dotted-path Dict under `prefix`, with the prefix removed."""
function under( d::Dict{String,T}, prefix::String ) where T
    prefix == "" && return copy( d )
    p = prefix * "."
    return Dict{String,T}( k[length( p )+1:end] => v for (k, v) in d if startswith( k, p ))
end

# ------------------------------------------------------------------ base systems

"""
The named base systems: Scotland and the rest of the UK for each of `SCOTBEN_YEARS`, as
stored (not weeklyised). Returns (name, text, system) triples. Loaded once and cached.
"""
const SCOTBEN_BASES = Ref{Vector{Tuple{String,MicroapiJSON,TaxBenefitSystem}}}()

function scotben_bases()
    if ! isassigned( SCOTBEN_BASES )
        bases = Tuple{String,MicroapiJSON,TaxBenefitSystem}[]
        for y in SCOTBEN_YEARS, (scotland, nation, label) in ((true, "scotland", "Scotland"), (false, "ruk", "Rest of the UK"))
            sys = get_default_system_for_fin_year( y; scotland=scotland, autoweekly=false )
            text = MicroapiJSON( "label"=>"$label, $(fin_year_label( y ))",
                                 "description"=>"Current law in $label for the financial year starting 6 April $y." )
            push!( bases, ("$nation-$(fin_year_label( y ))", text, sys) )
        end
        SCOTBEN_BASES[] = bases
    end
    return SCOTBEN_BASES[]
end

"""The value at dotted `path` inside struct `x`, e.g. "lmt.premia"."""
function getpath( x, path::AbstractString )
    for p in split( path, '.' )
        x = getfield( x, Symbol( p ))
    end
    return x
end

# ------------------------------------------------------------------ the tree

"""Labels for TaxBenefitSystem's sub-structs, which have no tags of their own."""
const SCOTBEN_LABELS = Dict(
    "it"=>"Income Tax", "ni"=>"National Insurance", "lmt"=>"Legacy means-tested benefits",
    "uc"=>"Universal Credit", "ctr"=>"Council Tax Reduction", "scottish_child_payment"=>"Scottish Child Payment",
    "age_limits"=>"Age limits", "hours_limits"=>"Hours limits", "child_limits"=>"Child limits",
    "minwage"=>"Minimum wage", "hr"=>"Housing restrictions", "loctax"=>"Local taxes",
    "nmt_bens"=>"Non-means-tested benefits", "bencap"=>"Benefit cap", "ubi"=>"Basic income",
    "wealth"=>"Wealth tax", "othertaxes"=>"Other taxes", "indirect"=>"Indirect taxes",
    "adjustments"=>"Adjustments", "legalaid"=>"Legal aid", "scottish_adjustments"=>"Scottish adjustments",
    "other_scottish_benefits"=>"Other Scottish benefits", "other_benefits"=>"Other benefits" )

"""
Model nodes for every sub-struct of `x` under `prefix`, recursively, added to `nodes`.
Returns the paths of `x`'s direct children.
"""
function add_model_nodes!( nodes::Dict{String,SubsystemNode}, x, prefix::String, periods, rules_for, codes )
    children = String[]
    for (f, v, s) in supported_fields( x )[1]
        s.type == "subsystem" || continue
        path = prefix * string( f )
        grandchildren = add_model_nodes!( nodes, v, path * ".", periods, rules_for, codes )
        rules = rules_for( path, v )
        desc = describe_struct( v; subsystem=path, role="system",
            text=haskey( SCOTBEN_LABELS, path ) ? MicroapiJSON( "label"=>SCOTBEN_LABELS[path] ) : nothing,
            opts=DescribeOptions( periods=under( periods, path ), rules=Dict( ""=>rules ), map_codes=under( codes, path )))
        nodes[path] = SubsystemNode( path, "system", "model", desc["text"], grandchildren, [path], desc )
        push!( children, path )
    end
    return children
end

const SIMPLE_MAPS_TO = Dict(
    "taxrates"=>["it.non_savings_rates", "it.non_savings_basic_rate"], "taxbands"=>["it.non_savings_thresholds"],
    "nirates"=>["ni.primary_class_1_rates"], "nibands"=>["ni.primary_class_1_bands"],
    "taxallowance"=>["it.personal_allowance"],
    "child_benefit"=>["nmt_bens.child_benefit.first_child", "nmt_bens.child_benefit.other_children"],
    "pension"=>["nmt_bens.pensions"],
    "scottish_child_payment"=>["scottish_child_payment.amounts"], "scp_age"=>["scottish_child_payment.maximum_ages"],
    "uc_single"=>["uc"], "uc_taper"=>["uc.taper"] )

const UBI_MAPS_TO = merge(
    Dict( k=>SIMPLE_MAPS_TO[k] for k in ("taxrates", "taxbands", "nirates", "nibands", "taxallowance")),
    Dict( string( f )=>["ubi.$f"] for f in (:abolished, :adult_amount, :child_amount, :universal_pension,
          :adult_age, :retirement_age, :mt_bens_treatment, :abolish_sickness_bens, :abolish_jsa_esa,
          :abolish_pensions, :abolish_others)),
    Dict( "ubi_as_mt_income"=>["ubi.ub_as_mt_income", "uc.other_income", "lmt.income_rules"],
          "ubi_taxable"=>["ubi.ub_taxable", "it.non_savings_income"] ))

"""
A curated page's node, e.g. `SimpleParams`, from `template` (an instance) and `maps_to`.
`covers` is every model path its fields set, so it can't be combined with model pages that
set the same things.
"""
function curated_node( name::String, template, text::MicroapiJSON, maps_to::Dict, rules )
    desc = describe_struct( template; subsystem=name, role="system", origin="curated", text=text,
        opts=DescribeOptions( maps_to=Dict( k=>v for (k, v) in maps_to ), rules=Dict( ""=>rules )))
    covers = unique( vcat( values( maps_to )... ))
    return SubsystemNode( name, "system", "curated", text, String[], covers, desc )
end

"""Build a `SimpleParams` or `UBIParams` from a page's values."""
function curated_struct( name::String, values )
    template = deepcopy( DEFAULT_MINI_PARAMS[Symbol( name )] )
    return apply_values!( template, values )
end

# ------------------------------------------------------------------ composing a scenario

"""
Build the weekly `TaxBenefitSystem` for one scenario: the base, then the model pages, then a
curated page (whose mapping scales some values relative to the system it's applied to),
then `weeklyise!`, as v1 does.

`base` is (id, values): if `id` is a named base, its Julia system is used directly, so fields
the API can't represent (e.g. the BRMA tables) are right for that base; a stored base's
values are applied to the default system.
"""
function scotben_compose( base, pages::Vector{Pair{String,MicroapiJSON}}, nodes )
    sys = if isnothing( base )
        deepcopy( DEFAULT_PARAMS )
    else
        id, values = base
        named = findfirst( b -> scotben_base_id( b[3] ) == id, scotben_bases() )
        if isnothing( named )
            apply_values!( deepcopy( DEFAULT_PARAMS ), values )
        else
            deepcopy( scotben_bases()[named][3] )
        end
    end
    for (path, values) in pages
        nodes[path].origin == "model" && apply_values!( getpath( sys, path ), values )
    end
    for (path, values) in pages
        nodes[path].origin == "curated" && map_simple_to_full!( sys, curated_struct( path, values ))
    end
    weeklyise!( sys )
    return sys
end

# ids of the named bases, filled in when the editions are built
const SCOTBEN_BASE_IDS = IdDict{TaxBenefitSystem,String}()
scotben_base_id( sys ) = Base.get( SCOTBEN_BASE_IDS, sys, "" )

# ------------------------------------------------------------------ running

const SCOTBEN_V2_BASE_CACHE = Dict{String,NamedTuple}()   # base scenario key => results of a 1-system run
const SCOTBEN_V2_BASE_CACHE_LOCK = ReentrantLock()

"""
Run a pair of scenarios and build every output. `scenarios` are NamedTuples
`(system, label, key)`; `key` identifies the scenario's content, so results for a base can be
reused. `progress(::Progress)` is called as the run goes. Returns `(item, format) => data`.
Mirrors v1's `do_run`, with the base taken from the first scenario instead of always the
default system.
"""
function scotben_run( run_id::String, scenarios, progress::Function )
    @argcheck length( scenarios ) == 2
    base, reform = scenarios
    settings = Settings()
    settings.output_dir = joinpath( homedir(), "model-runs", "scotben-v2", run_id )
    obs = Observable( Progress( settings.uuid, "", 0, 0, 0, 0 ))
    on( obs ) do p
        progress( p )
    end
    progress( Progress( settings.uuid, "starting", 0, 0, 0, 0 ))
    base_results = lock( SCOTBEN_V2_BASE_CACHE_LOCK ) do
        Base.get( SCOTBEN_V2_BASE_CACHE, base.key, nothing )
    end
    if isnothing( base_results )
        base_results = do_one_run( settings, [base.system], obs )
        lock( SCOTBEN_V2_BASE_CACHE_LOCK ) do
            length( SCOTBEN_V2_BASE_CACHE ) >= 4 && empty!( SCOTBEN_V2_BASE_CACHE ) # keep memory bounded
            SCOTBEN_V2_BASE_CACHE[base.key] = base_results
        end
    end
    results = do_one_run( settings, [reform.system], obs )
    insert!( results.hh, 1, base_results.hh[1] )
    insert!( results.bu, 1, base_results.bu[1] )
    insert!( results.indiv, 1, base_results.indiv[1] )
    insert!( results.income, 1, base_results.income[1] )
    bh = SFCBehavioural.calc_behavioural_response( results.income[1], results.income[2], base.system, reform.system )
    push!( results.behavioural_results, bh )
    summaries = summarise_frames!( results, settings )
    headlines = mv.format_headline_numbers( summaries.headline_figures[2] )
    html_tabs = mv.construct_tables( settings, results, summaries, mv.MV_HTML() )
    typst_tabs = mv.construct_tables( settings, results, summaries, mv.MV_TYPST() )
    graphs = lock( graphlock ) do   # Makie isn't thread-safe
        mv.construct_images( settings, results, summaries, [base.system, reform.system] )
    end
    _, zippath = mv.phunpackify( settings, graphs, typst_tabs, html_tabs, summaries )
    out = Dict{Tuple{String,String},Any}()
    for k in keys( html_tabs )
        out[(string( k ), "html")] = html_tabs[k].data
    end
    for k in keys( graphs )
        out[(string( k ), "svg")] = mv.fig_to_svg_string( graphs[k].data )
    end
    out[("headlines", "json")] = JSON.json( headlines )
    out[("phunpack", "zip")] = zippath    # the file's path, as v1 stores it
    progress( Progress( settings.uuid, "completed", -99, -99, -99, -99 ))
    return out
end

# ------------------------------------------------------------------ outputs

"""
The output catalogue, from v1's `result_description` rows `(item, datatype, info)`.
Items ending `_thumb` become thumbnail variants of the item they shrink.
"""
function scotben_outputs( rows )
    byitem = Dict{String,MicroapiJSON}()
    order = String[]
    for r in rows
        item, fmt, info = strip( r.item ), strip( r.datatype ), r.info
        if ! haskey( byitem, item )
            kind = fmt == "svg" ? "chart" : fmt == "zip" ? "bundle" : item == "headlines" ? "headline" : "table"
            byitem[item] = MicroapiJSON( "item"=>item, "formats"=>String[], "kind"=>kind,
                "scenarios"=>(kind == "bundle" ? "all" : "pair"),
                "text"=>MicroapiJSON( "label"=>humanise( replace( item, r"_thumb$"=>"" )), "description"=>info ))
            push!( order, item )
        end
        fmt in byitem[item]["formats"] || push!( byitem[item]["formats"], fmt )
    end
    for item in order
        m = match( r"^(.*)_thumb$", item )
        if ! isnothing( m ) && haskey( byitem, m[1] )
            push!( Base.get!( byitem[m[1]], "variants", MicroapiJSON[] ), MicroapiJSON( "item"=>item, "variant"=>"thumbnail" ))
        end
        occursin( "metrs", item ) && (byitem[item]["needs"] = ["metrs"])
    end
    return [byitem[i] for i in order]
end

# ------------------------------------------------------------------ the editions

function scotben_versions()
    v = pkgversion( ScottishTaxBenefitModel )
    years = join( Settings().included_data_years, "-" )
    return Dict( "code"=>"ScottishTaxBenefitModel $v", "data"=>"frs-$years" )
end

"""
Build and register ScotBen's editions. `output_rows` are v1's `result_description` rows for
scotben (see `get_output_descriptions`).
"""
function register_scotben_editions!( output_rows )
    template = DEFAULT_PARAMS
    periods = detect_periods( template )
    bases = scotben_bases()
    rules_for( path, v ) = keep_valid_rules( Base.get( SCOTBEN_MODEL_RULES, path, MicroapiJSON[] ), struct_values( v ), path )
    outputs = scotben_outputs( output_rows )
    codes = map_codes_union( [b[3] for b in bases] )   # e.g. council codes differ between Scotland and rUK
    model_text = MicroapiJSON( "label"=>"ScotBen", "description"=>"A Scottish tax-benefit microsimulation model." )
    for (edition, curated, label, ed_label, maps_to) in (
            ("simple-2026a", "SimpleParams", "Basic set of ScotBen parameters", "ScotBen with a basic set of parameters, 2026", SIMPLE_MAPS_TO),
            ("basic-income-2026a", "UBIParams", "Basic income simulation", "ScotBen basic income simulation, 2026", UBI_MAPS_TO))
        nodes = Dict{String,SubsystemNode}()
        top_model = add_model_nodes!( nodes, template, "", periods, rules_for, codes )
        base_desc = describe_struct( template; subsystem=SCOTBEN_BASE,
            text=MicroapiJSON( "label"=>"The whole tax and benefit system",
                               "description"=>"Used as a base: choose one of its named sets, such as scotland-2026-27." ),
            opts=DescribeOptions( periods=periods, map_codes=codes,
                rules=Dict( p=>rules_for( p, getpath( template, p )) for p in keys( SCOTBEN_MODEL_RULES ))))
        nodes[SCOTBEN_BASE] = SubsystemNode( SCOTBEN_BASE, "system", "model", base_desc["text"], String[], [SCOTBEN_BASE], base_desc )
        cur_template = DEFAULT_MINI_PARAMS[Symbol( curated )]
        nodes[curated] = curated_node( curated, cur_template, MicroapiJSON( "label"=>label ), maps_to,
            keep_valid_rules( SCOTBEN_CURATED_RULES, struct_values( cur_template ), curated ))
        # named sets: every base, and each base's version of every page
        named = Dict{String,Vector{NamedSet}}()
        for (name, text, sys) in bases
            b = make_named_set( SCOTBEN, edition, nodes[SCOTBEN_BASE], name, text, struct_values( sys ))
            push!( Base.get!( named, SCOTBEN_BASE, NamedSet[] ), b )
            SCOTBEN_BASE_IDS[sys] = b.id
            for (path, node) in nodes
                path == SCOTBEN_BASE && continue
                values = node.origin == "curated" ?
                    struct_values( path == "SimpleParams" ? map_full_to_simple( sys ) : map_full_to_ubi( sys )) :
                    struct_values( getpath( sys, path ))
                push!( Base.get!( named, path, NamedSet[] ), make_named_set( SCOTBEN, edition, node, name, text, values ))
            end
        end
        ed = MicroapiEdition(
            model = SCOTBEN, edition = edition, model_text = model_text,
            text = MicroapiJSON( "label"=>ed_label ),
            versions = scotben_versions(),
            min_scenarios = 2, max_scenarios = 2, base_required = true, base_subsystem = SCOTBEN_BASE,
            capabilities = ["progress", "bundle", "changes", "named_sets"],
            nodes = nodes, top = vcat( [SCOTBEN_BASE, curated], top_model ), named = named,
            outputs = outputs,
            compose = (base, pages) -> scotben_compose( base, pages, nodes ),
            run = scotben_run )
        register_edition!( ed )
    end
end
