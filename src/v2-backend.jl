#=
The interface between microapi's routes and a model.

A model provides one `MicroapiEdition` per edition: a plain struct holding the edition's
subsystem tree, its named sets, its output catalogue, and functions to compose a scenario
and run a set of scenarios. `register_edition!` makes it available to the routes. Nothing
here knows about ScotBen: see `v2-scotben.jl` for that.
=#

"""
One node of an edition's subsystem tree.

* `path`: dotted path, e.g. "it" or "lmt.premia";
* `role`: "system" or "settings";
* `origin`: "model" (the model's own struct) or "curated" (a hand-made page);
* `children`: paths of the child nodes;
* `covers`: the model paths this node's values set, used to refuse overlapping pages in one
  scenario. For a model node, just its own path; for a curated page, every `maps_to` path.
"""
struct SubsystemNode
    path        :: String
    role        :: String
    origin      :: String
    text        :: MicroapiJSON
    children    :: Vector{String}
    covers      :: Vector{String}
    description :: MicroapiJSON
end

"""
A named set the server offers, e.g. "scotland-2026-27". `values` is plain JSON data; `id`
is its content id.
"""
struct NamedSet
    id        :: String
    name      :: String
    subsystem :: String
    text      :: MicroapiJSON
    values    :: MicroapiJSON
end

"""
Everything the routes need to serve one edition.

* `compose`: `(base, pages::Vector{Pair{String,MicroapiJSON}}) -> system`, building the
  model's own system object for one scenario. `base` is `nothing` or `(id, values)` of a set
  of the base subsystem; `pages` are (path => values), in no particular
  order: pages in one scenario can't overlap (`page_problems`), so order doesn't matter.
* `run`: `(run_id::String, scenarios, progress::Function) -> Dict`. `scenarios` are
  NamedTuples `(system, label, key)`, `key` being a string identifying the scenario's
  content. `progress` takes the model's progress reports. The result maps
  `(item, format)` to output data: a String, or for a bundle the path of its file.
"""
Base.@kwdef struct MicroapiEdition
    model         :: String
    edition       :: String
    model_text    :: MicroapiJSON
    model_kind    :: String = "microsimulation"
    text          :: MicroapiJSON
    versions      :: Dict{String,String}
    min_scenarios :: Int
    max_scenarios :: Int
    base_required :: Bool
    base_subsystem :: Union{String,Nothing}
    capabilities  :: Vector{String}
    nodes         :: Dict{String,SubsystemNode}
    top           :: Vector{String}             # top-level paths, in display order
    named         :: Dict{String,Vector{NamedSet}} # by subsystem path
    outputs       :: Vector{MicroapiJSON}       # the output catalogue
    compose       :: Function
    run           :: Function
end

const MICROAPI_SPEC_VERSION = "0.2.0"

const EDITIONS = Dict{Tuple{String,String},MicroapiEdition}()
const EDITIONS_LOCK = ReentrantLock()

register_edition!( ed::MicroapiEdition ) = lock( EDITIONS_LOCK ) do
    EDITIONS[(ed.model, ed.edition)] = ed
end

function get_edition( model::AbstractString, edition::AbstractString )::MicroapiEdition
    ed = lock( () -> Base.get( EDITIONS, (String( model ), String( edition )), nothing ), EDITIONS_LOCK )
    isnothing( ed ) && throw( not_found( "no edition $edition of model $model" ))
    return ed
end

models_on_server() = sort( unique( [k[1] for k in keys( EDITIONS )] ))
editions_of( model ) = sort( [ed for ((m, _), ed) in EDITIONS if m == model]; by = e -> e.edition )

function get_node( ed::MicroapiEdition, path::AbstractString )::SubsystemNode
    node = Base.get( ed.nodes, String( path ), nothing )
    isnothing( node ) && throw( not_found( "no subsystem $path in $(ed.model)/$(ed.edition)" ))
    return node
end

# ------------------------------------------------------------------ JSON shapes

node_summary( n::SubsystemNode ) = MicroapiJSON( "subsystem"=>n.path, "role"=>n.role, "origin"=>n.origin,
    "text"=>n.text, "has_children"=>!isempty( n.children ))

function node_json( ed::MicroapiEdition, n::SubsystemNode )
    MicroapiJSON( "subsystem"=>n.path, "role"=>n.role, "origin"=>n.origin, "text"=>n.text,
        "children"=>[node_summary( ed.nodes[c] ) for c in n.children] )
end

function model_json( model::AbstractString )
    eds = editions_of( model )
    isempty( eds ) && throw( not_found( "no model $model" ))
    MicroapiJSON( "model"=>model, "kind"=>eds[1].model_kind, "text"=>eds[1].model_text,
        "editions"=>[MicroapiJSON( "edition"=>e.edition, "text"=>e.text ) for e in eds] )
end

function edition_json( ed::MicroapiEdition )
    sc = MicroapiJSON( "min"=>ed.min_scenarios, "max"=>ed.max_scenarios, "base_required"=>ed.base_required )
    isnothing( ed.base_subsystem ) || (sc["base_subsystem"] = ed.base_subsystem)
    MicroapiJSON( "model"=>ed.model, "edition"=>ed.edition, "text"=>ed.text,
        "spec_version"=>MICROAPI_SPEC_VERSION, "versions"=>ed.versions,
        "subsystems"=>[node_summary( ed.nodes[p] ) for p in ed.top],
        "scenarios"=>sc, "capabilities"=>ed.capabilities )
end

named_summary( s::NamedSet ) = MicroapiJSON( "id"=>s.id, "name"=>s.name, "subsystem"=>s.subsystem, "text"=>s.text )
named_json( s::NamedSet ) = MicroapiJSON( "id"=>s.id, "name"=>s.name, "subsystem"=>s.subsystem, "text"=>s.text, "values"=>s.values )

# ------------------------------------------------------------------ sets

"""The content of a parameter set, for its id (microapi docs/conventions.md)."""
set_content( ed::MicroapiEdition, path::AbstractString, values ) =
    MicroapiJSON( "model"=>ed.model, "edition"=>ed.edition, "subsystem"=>String( path ), "values"=>values )

set_id( ed::MicroapiEdition, path::AbstractString, values ) = string( content_id( "parameter-set", set_content( ed, path, values )))

"""A named set of `path`, looked up by name or id, or `nothing`."""
function find_named( ed::MicroapiEdition, path::AbstractString, ref::AbstractString )
    for s in Base.get( ed.named, String( path ), NamedSet[] )
        (s.name == ref || s.id == ref) && return s
    end
    return nothing
end

"""
Make a NamedSet for `path` from plain JSON `values`, checking them against the node's
description first, so a named set is always valid and in normal form.
"""
function make_named_set( ed_model::String, ed_edition::String, node::SubsystemNode, name::String, text::MicroapiJSON, values )
    vals, _, errors = validate_values( node.description, values )
    isempty( errors ) || error( "named set $name of $(node.path) doesn't match its own description: $(errors[1:min(3,end)])" )
    content = MicroapiJSON( "model"=>ed_model, "edition"=>ed_edition, "subsystem"=>node.path, "values"=>vals )
    return NamedSet( string( content_id( "parameter-set", content )), name, node.path, text, vals )
end

# ------------------------------------------------------------------ scenarios

"""True if model paths `a` and `b` overlap: equal, or one contains the other."""
paths_overlap( a::AbstractString, b::AbstractString ) =
    a == b || startswith( a, b * "." ) || startswith( b, a * "." )

"""
Problems with one scenario's pages: unknown or non-system subsystems, the base subsystem used
as a page, and pages that overlap (set the same fields). `where` prefixes error keys.
"""
function page_problems( ed::MicroapiEdition, pages, where::String )
    errors = Dict{String,Any}[]
    paths = collect( keys( pages ))
    for p in paths
        node = Base.get( ed.nodes, p, nothing )
        if isnothing( node )
            push!( errors, err( "$where.system.$p", "isn't a subsystem of this edition" ))
        elseif node.role != "system"
            push!( errors, err( "$where.system.$p", "is a settings subsystem; give it under settings" ))
        elseif p == ed.base_subsystem
            push!( errors, err( "$where.system.$p", "is the base subsystem; give it as the scenario's base" ))
        end
    end
    for i in eachindex( paths ), j in eachindex( paths )
        i < j || continue
        a, b = Base.get( ed.nodes, paths[i], nothing ), Base.get( ed.nodes, paths[j], nothing )
        (isnothing( a ) || isnothing( b )) && continue
        if any( paths_overlap( x, y ) for x in a.covers, y in b.covers )
            push!( errors, err( "$where.system", "pages $(paths[i]) and $(paths[j]) set some of the same parameters" ))
        end
    end
    return errors
end
