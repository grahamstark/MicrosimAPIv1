#=
microapi descriptions and values, for any Julia struct.

* `describe_struct` makes a subsystem description (microapi `description.json`) from a struct:
  its fields, their runtime types and values (as defaults), and any StructUtils `@tags`
  `edit=(; label, min, max, unit, prec, agroup)` annotations, as on `SimpleParams`.
* `struct_values` turns a struct into plain JSON data (a Dict), following the same rules.
* `validate_values` checks submitted JSON values against a description, collecting every
  problem, fills defaults and puts the values in normal form.
* `apply_values!` writes validated values back into a struct.

Julia types map onto microapi types like this:

    Bool -> boolean        Integer -> integer       Real -> number
    String, Symbol -> string                        Date -> date
    an @enum -> enum       Vector of any of those -> array
    Set of an enum -> set  Dict keyed by Symbol, String or an enum -> map
    a nested mutable struct -> child subsystem

A field of any other type (e.g. a Vector of structs) is left out of the description and the
values, and listed under "x-unsupported". When a page is applied, such fields keep whatever
the struct already held, so nothing is lost.
=#

using Dates

const MicroapiJSON = Dict{String,Any}

utf16( s ) = transcode( UInt16, string( s ))

"""`uc_taper` -> "Uc taper"."""
function humanise( s )::String
    t = replace( string( s ), "_"=>" " )
    return isempty( t ) ? t : uppercasefirst( t )
end

"""A key that matches microapi's key pattern, e.g. "Scottish Income Tax" -> "scottish_income_tax"."""
function keyify( s )::String
    k = strip( lowercase( replace( string( s ), r"[^A-Za-z0-9]+" => "_" )), '_' )
    return (isempty( k ) || isdigit( k[1] )) ? "g_" * k : k
end

# ------------------------------------------------------------------ type mapping

"""
The microapi type of a value as a NamedTuple `(type=..., of=..., enum=..., keys=...)`, with
`enum` an enum Type (or nothing), or `nothing` if the value can't be represented.
"""
function spec_type( v )
    v isa Bool && return (type="boolean",)
    v isa Integer && return (type="integer",)
    v isa Real && return (type="number",)
    v isa Union{AbstractString,Symbol} && return (type="string",)
    v isa Date && return (type="date",)
    v isa Enum && return (type="enum", enum=typeof( v ))
    if v isa AbstractVector
        s = scalar_type( eltype( v ))
        return isnothing( s ) ? nothing : (type="array", of=s.type, enum=s.enum)
    end
    if v isa AbstractSet
        T = eltype( v )
        return T <: Enum ? (type="set", enum=T) : nothing
    end
    if v isa AbstractDict
        K, V = keytype( v ), valtype( v )
        s = scalar_type( V )
        isnothing( s ) && return nothing
        if K <: Union{Symbol,AbstractString}
            return (type="map", of=s.type, enum=s.enum, keys=sort( string.( collect( keys( v ))); by=utf16 ))
        elseif K <: Enum
            return (type="map", of=s.type, enum=s.enum, keyenum=K)
        end
        return nothing
    end
    if isstructtype( typeof( v )) && ismutable( v ) && fieldcount( typeof( v )) > 0
        return (type="subsystem",)
    end
    return nothing
end

"""The microapi scalar type for an element type, or nothing."""
function scalar_type( T::Type )
    T <: Bool && return (type="boolean", enum=nothing)
    T <: Integer && return (type="integer", enum=nothing)
    T <: Real && return (type="number", enum=nothing)
    T <: Union{AbstractString,Symbol} && return (type="string", enum=nothing)
    T <: Date && return (type="date", enum=nothing)
    T <: Enum && return (type="enum", enum=T)
    return nothing
end

enum_name( T::Type ) = string( nameof( T ))
enum_values( T::Type ) = [string( i ) for i in instances( T )]

function enum_value( T::Type, s::AbstractString )
    for i in instances( T )
        string( i ) == s && return i
    end
    throw( ArgumentError( "$s is not a value of $(nameof(T))" ))
end

"""The fields of `x` that can be represented, as (name, value, spec), and the names of those that can't."""
function supported_fields( x )
    T = typeof( x )
    out = Tuple{Symbol,Any,NamedTuple}[]
    unsupported = String[]
    for f in fieldnames( T )
        isdefined( x, f ) || (push!( unsupported, string( f )); continue)
        v = getfield( x, f )
        s = spec_type( v )
        if isnothing( s )
            push!( unsupported, string( f ))
        else
            push!( out, (f, v, s) )
        end
    end
    return out, unsupported
end

# ------------------------------------------------------------------ values

"""A value as plain JSON data. Sets are sorted, as microapi's normal form requires."""
json_value( v::Union{Bool,Real,AbstractString} ) = v
json_value( v::Symbol ) = string( v )
json_value( v::Date ) = string( v )
json_value( v::Enum ) = string( v )
json_value( v::AbstractVector ) = Any[json_value( x ) for x in v]
json_value( v::AbstractSet ) = sort( [json_value( x ) for x in v]; by=utf16 )
json_value( v::AbstractDict ) = MicroapiJSON( string( k ) => json_value( x ) for (k, x) in v )

"""All the representable fields of struct `x`, as plain JSON data, child structs nested."""
function struct_values( x )::MicroapiJSON
    out = MicroapiJSON()
    for (f, v, s) in supported_fields( x )[1]
        out[string( f )] = s.type == "subsystem" ? struct_values( v ) : json_value( v )
    end
    return out
end

"""Convert validated JSON value `j` to the Julia type of `old`, the field's current value."""
function from_json( old, s::NamedTuple, j )
    t = s.type
    t == "boolean" && return Bool( j )
    t in ("integer", "number") && return convert( typeof( old ), j )
    t == "string" && return old isa Symbol ? Symbol( j ) : String( j )
    t == "date" && return Date( j )
    t == "enum" && return enum_value( typeof( old ), j )
    if t == "array"
        T = eltype( old )
        return T <: Enum ? T[enum_value( T, x ) for x in j] :
               T <: Symbol ? T[Symbol( x ) for x in j] : T[x for x in j]
    end
    t == "set" && return Set{eltype( old )}( enum_value( eltype( old ), x ) for x in j )
    if t == "map"
        K, V = keytype( old ), valtype( old )
        key( k ) = K <: Symbol ? Symbol( k ) : K <: Enum ? enum_value( K, k ) : String( k )
        val( x ) = V <: Enum ? enum_value( V, x ) : V <: Symbol ? Symbol( x ) : convert( V, x )
        return Dict{K,V}( key( k ) => val( x ) for (k, x) in j )
    end
    throw( ArgumentError( "can't convert to $(typeof(old))" ))
end

"""
Write validated JSON `values` into struct `x`, in place. Keys absent from `values` keep the
struct's current values; child subsystems are updated in place, recursively.
"""
function apply_values!( x, values::AbstractDict )
    fields = Dict( string( f ) => (f, v, s) for (f, v, s) in supported_fields( x )[1] )
    for (k, j) in values
        haskey( fields, k ) || throw( ArgumentError( "$(typeof(x)) has no representable field $k" ))
        f, old, s = fields[k]
        if s.type == "subsystem"
            apply_values!( old, j )
        else
            setfield!( x, f, from_json( old, s, j ))
        end
    end
    return x
end

# ------------------------------------------------------------------ descriptions

"""
`(unit, period)` from a v1 tag unit such as "£s pw", "£s pa", "£s pm", "%", "Years".
"""
function parse_unit( u::AbstractString )
    m = match( r"^£\w*\s*p([wma])$", strip( u ))
    if ! isnothing( m )
        return "£", Dict( "w"=>"week", "m"=>"month", "a"=>"year" )[m[1]]
    end
    return (lowercase( u ) == "years" ? "years" : String( u )), nothing
end

"""The `edit=(; ...)` tags of struct type T, by field name; empty if it has none."""
function edit_tags( T::Type )::Dict{Symbol,NamedTuple}
    out = Dict{Symbol,NamedTuple}()
    tags = try
        ftags( DefStyle(), T )
    catch
        return out
    end
    # StructUtils gives the contents of `edit=(; ...)` directly, keyed by field name, and
    # leaves out fields with no tags. Allow for a nested `edit` too, to be safe.
    for (f, t) in pairs( tags )
        if t isa NamedTuple
            out[f] = haskey( t, :edit ) && t.edit isa NamedTuple ? t.edit : t
        end
    end
    return out
end

"""
Settings for `describe_struct`:
* `periods`: dotted field path (from the description's root) => "week" | "month" | "year";
* `rules`: dotted path of a struct (from the root; "" for the root) => rules for it;
* `hidden`: dotted field paths to leave out altogether;
* `maps_to`: for curated pages, field path => the model paths that field sets;
* `map_codes`: field path => the keys a `map` field allows, replacing those in the instance
  (e.g. the union over several systems' council codes);
* `depth`: levels of child subsystems to describe in full (`nothing` = all).
"""
Base.@kwdef struct DescribeOptions
    periods :: Dict{String,String} = Dict{String,String}()
    rules   :: Dict{String,Vector{MicroapiJSON}} = Dict{String,Vector{MicroapiJSON}}()
    hidden  :: Set{String} = Set{String}()
    maps_to :: Dict{String,Vector{String}} = Dict{String,Vector{String}}()
    map_codes :: Dict{String,Vector{String}} = Dict{String,Vector{String}}()
    depth   :: Union{Int,Nothing} = nothing
end

function parameter_item( f::Symbol, v, s::NamedTuple, tag, path::String, opts::DescribeOptions, enums::Dict )
    item = MicroapiJSON( "kind"=>"parameter", "key"=>string( f ), "type"=>s.type )
    if haskey( s, :of )
        item["of"] = s.of
    end
    if haskey( s, :enum ) && ! isnothing( s.enum )
        item["enum"] = enum_name( s.enum )
        enums[enum_name( s.enum )] = s.enum
    end
    if s.type == "map"
        if haskey( s, :keyenum )
            item["keys"] = MicroapiJSON( "enum"=>enum_name( s.keyenum ))
            enums[enum_name( s.keyenum )] = s.keyenum
        else
            item["keys"] = MicroapiJSON( "codes"=>Base.get( opts.map_codes, path, s.keys ))
        end
    end
    label = isnothing( tag ) ? humanise( f ) : string( Base.get( tag, :label, humanise( f )))
    item["text"] = MicroapiJSON( "label"=>label )
    edit = MicroapiJSON()
    if ! isnothing( tag )
        haskey( tag, :min ) && (edit["min"] = tag.min)
        haskey( tag, :max ) && (edit["max"] = tag.max)
        haskey( tag, :prec ) && (edit["precision"] = tag.prec)
        if haskey( tag, :unit )
            unit, period = parse_unit( string( tag.unit ))
            edit["unit"] = unit
            isnothing( period ) || (edit["period"] = period)
        end
    end
    if ! haskey( edit, "period" ) && haskey( opts.periods, path )
        edit["period"] = opts.periods[path]
    end
    isempty( edit ) || (item["edit"] = edit)
    item["default"] = json_value( v )
    haskey( opts.maps_to, path ) && (item["maps_to"] = opts.maps_to[path])
    return item
end

function struct_items( x, prefix::String, level::Int, opts::DescribeOptions, enums::Dict )
    tags = edit_tags( typeof( x ))
    fields, unsupported = supported_fields( x )
    items = MicroapiJSON[]
    current_group = nothing   # (agroup label, group item)
    for (f, v, s) in fields
        path = prefix * string( f )
        path in opts.hidden && continue
        item = if s.type == "subsystem"
            child = MicroapiJSON( "kind"=>"subsystem", "key"=>string( f ), "text"=>MicroapiJSON( "label"=>humanise( f )))
            if isnothing( opts.depth ) || level < opts.depth
                child["items"], child_unsupported = struct_items( v, path * ".", level + 1, opts, enums )
                rules = Base.get( opts.rules, path, MicroapiJSON[] )
                isempty( rules ) || (child["rules"] = rules)
                isempty( child_unsupported ) || (child["x-unsupported"] = child_unsupported)
            end
            child
        else
            parameter_item( f, v, s, Base.get( tags, f, nothing ), path, opts, enums )
        end
        agroup = haskey( tags, f ) ? Base.get( tags[f], :agroup, nothing ) : nothing
        if isnothing( agroup )
            current_group = nothing
            push!( items, item )
        elseif ! isnothing( current_group ) && current_group[1] == agroup
            push!( current_group[2]["items"], item )
        else
            g = MicroapiJSON( "kind"=>"group", "group"=>keyify( agroup ),
                              "text"=>MicroapiJSON( "label"=>string( agroup )), "items"=>MicroapiJSON[item] )
            current_group = (agroup, g)
            push!( items, g )
        end
    end
    return items, unsupported
end

"""
The microapi description of struct `x`, as subsystem `subsystem` with role `role`.
`text` is the subsystem's display text (default: its last path part, made readable).
"""
function describe_struct( x; subsystem::String, role::String="system", origin::String="model",
                          text::Union{MicroapiJSON,Nothing}=nothing, opts::DescribeOptions=DescribeOptions(),
                          extra::MicroapiJSON=MicroapiJSON() )::MicroapiJSON
    enums = Dict{String,Type}()
    items, unsupported = struct_items( x, "", 0, opts, enums )
    d = MicroapiJSON( "subsystem"=>subsystem, "role"=>role, "origin"=>origin,
        "text"=>something( text, MicroapiJSON( "label"=>humanise( last( split( subsystem, '.' ))))),
        "items"=>items )
    if ! isempty( enums )
        d["enums"] = MicroapiJSON( n => MicroapiJSON( "values"=>[MicroapiJSON( "value"=>v ) for v in enum_values( T )])
                                   for (n, T) in enums )
    end
    rules = Base.get( opts.rules, "", MicroapiJSON[] )
    isempty( rules ) || (d["rules"] = rules)
    isempty( unsupported ) || (d["x-unsupported"] = unsupported)
    d["x-julia-type"] = string( typeof( x ))
    merge!( d, extra )
    return d
end

"""
The keys of every Symbol- or String-keyed `map` field in each of `instances` (structs of the
same type), merged: dotted path => sorted keys. For `DescribeOptions(map_codes=...)`.
"""
function map_codes_union( instances )
    out = Dict{String,Set{String}}()
    function walk( x, prefix )
        for (f, v, s) in supported_fields( x )[1]
            path = prefix * string( f )
            if s.type == "subsystem"
                walk( v, path * "." )
            elseif s.type == "map" && haskey( s, :keys )
                union!( Base.get!( out, path, Set{String}() ), s.keys )
            end
        end
    end
    foreach( x -> walk( x, "" ), instances )
    return Dict( k => sort( collect( v ); by=utf16 ) for (k, v) in out )
end

# ------------------------------------------------------------------ validation

err( key, message; index=nothing, rule=nothing ) = begin
    e = Dict{String,Any}( "key"=>key, "message"=>message )
    isnothing( index ) || (e["index"] = index)
    isnothing( rule ) || (e["rule"] = rule)
    e
end

"""The parameter and subsystem items of a description's items, looking through groups."""
function flat_items( items )
    out = Any[]
    for it in items
        if it["kind"] == "group"
            append!( out, flat_items( it["items"] ))
        else
            push!( out, it )
        end
    end
    return out
end

"""Every rule in `items`, including those on groups (but not on child subsystems)."""
function group_rules( items )
    out = Any[]
    for it in items
        if it["kind"] == "group"
            append!( out, Base.get( it, "rules", Any[] ))
            append!( out, group_rules( it["items"] ))
        end
    end
    return out
end

isnum( v ) = v isa Real && ! (v isa Bool)

"""
Check one scalar `v` of microapi type `t`; returns (ok, normalised value, message).
"""
function check_scalar( t::AbstractString, v, enum_vals )
    if t == "number"
        return isnum( v ) ? (true, Float64( v ), "") : (false, v, "must be a number")
    elseif t == "integer"
        if v isa Integer && ! (v isa Bool)
            return true, Int( v ), ""
        elseif v isa AbstractFloat && isinteger( v )
            return true, Int( v ), ""
        end
        return false, v, "must be a whole number"
    elseif t == "boolean"
        return v isa Bool ? (true, v, "") : (false, v, "must be true or false")
    elseif t == "string"
        return v isa AbstractString ? (true, String( v ), "") : (false, v, "must be a string")
    elseif t == "date"
        ok = v isa AbstractString && ! isnothing( tryparse( Date, v ))
        return ok ? (true, String( v ), "") : (false, v, "must be a date, YYYY-MM-DD")
    elseif t == "enum"
        return (v isa AbstractString && v in enum_vals) ? (true, String( v ), "") :
               (false, v, "must be one of: " * join( enum_vals, ", " ))
    end
    return false, v, "unsupported type $t"
end

function check_limits!( errors, key, item, v; index=nothing )
    edit = Base.get( item, "edit", Dict() )
    isnum( v ) || return
    if haskey( edit, "min" ) && v < edit["min"]
        push!( errors, err( key, "must be at least $(edit["min"])"; index ))
    end
    if haskey( edit, "max" ) && v > edit["max"]
        push!( errors, err( key, "must be at most $(edit["max"])"; index ))
    end
end

function check_length!( errors, key, item, n )
    haskey( item, "length" ) || return
    l = item["length"]
    if l isa Integer
        n == l || push!( errors, err( key, "must have exactly $l entries" ))
    else
        haskey( l, "min" ) && n < l["min"] && push!( errors, err( key, "must have at least $(l["min"]) entries" ))
        haskey( l, "max" ) && n > l["max"] && push!( errors, err( key, "must have at most $(l["max"]) entries" ))
    end
end

function check_parameter!( errors, key, item, v, enums )
    t = item["type"]
    evals( name ) = isnothing( name ) ? String[] : [e["value"] for e in enums[name]["values"]]
    enum_vals = evals( Base.get( item, "enum", nothing ))
    if t in ("number", "integer", "boolean", "string", "date", "enum")
        ok, nv, msg = check_scalar( t, v, enum_vals )
        ok || (push!( errors, err( key, msg )); return v)
        check_limits!( errors, key, item, nv )
        return nv
    elseif t == "array"
        v isa AbstractVector || (push!( errors, err( key, "must be a list" )); return v)
        out = Any[]
        for (i, x) in enumerate( v )
            ok, nx, msg = check_scalar( item["of"], x, enum_vals )
            ok ? check_limits!( errors, key, item, nx; index=i-1 ) : push!( errors, err( key, msg; index=i-1 ))
            push!( out, nx )
        end
        check_length!( errors, key, item, length( out ))
        if haskey( Base.get( item, "edit", Dict() ), "sums_to" ) && all( isnum, out ) && ! isapprox( sum( out ), item["edit"]["sums_to"] )
            push!( errors, err( key, "must add up to $(item["edit"]["sums_to"])" ))
        end
        return out
    elseif t == "set"
        v isa AbstractVector || (push!( errors, err( key, "must be a list" )); return v)
        for (i, x) in enumerate( v )
            x in enum_vals || push!( errors, err( key, "must be one of: " * join( enum_vals, ", " ); index=i-1 ))
        end
        allunique( v ) || push!( errors, err( key, "mustn't contain duplicates" ))
        check_length!( errors, key, item, length( v ))
        return sort( unique( [string( x ) for x in v] ); by=utf16 )
    elseif t == "map"
        v isa AbstractDict || (push!( errors, err( key, "must be an object" )); return v)
        keys_ok = if haskey( item["keys"], "enum" )
            Set( evals( item["keys"]["enum"] ))
        else
            Set( item["keys"]["codes"] )
        end
        out = MicroapiJSON()
        for (k, x) in v
            k in keys_ok || (push!( errors, err( "$key.$k", "isn't an allowed key" )); continue)
            ok, nx, msg = check_scalar( item["of"], x, enum_vals )
            ok ? check_limits!( errors, "$key.$k", item, nx ) : push!( errors, err( "$key.$k", msg ))
            out[k] = nx
        end
        return out
    end
    push!( errors, err( key, "type $t isn't supported by this server" ))
    return v
end

"""Look up dotted `path` in nested Dict `d`, or `nothing`."""
function lookup( d, path::AbstractString )
    for p in split( path, '.' )
        (d isa AbstractDict && haskey( d, p )) || return nothing
        d = d[p]
    end
    return d
end

function check_rule!( errors, rule, values, prefix )
    kind = rule["kind"]
    ks = rule["keys"]
    vs = [lookup( values, k ) for k in ks]
    any( isnothing, vs ) && return
    msg( default ) = string( Base.get( rule, "message", default ))
    key1 = prefix * ks[1]
    if kind == "length"
        (vs[1] isa AbstractVector && vs[2] isa AbstractVector) || return
        n1, n2 = length( vs[1] ), length( vs[2] )
        ok = rule["relation"] == "equal" ? n1 == n2 : rule["relation"] == "one_fewer" ? n1 == n2 - 1 : n1 == n2 + 1
        ok || push!( errors, err( key1, msg( "has the wrong number of entries compared with $(ks[2])" ); rule=kind ))
    elseif kind in ("increasing", "decreasing")
        strict = Base.get( rule, "strict", true )
        for (k, v) in zip( ks, vs )
            (v isa AbstractVector && all( isnum, v )) || continue
            for i in 2:length( v )
                a, b = v[i-1], v[i]
                bad = kind == "increasing" ? (strict ? b <= a : b < a) : (strict ? b >= a : b > a)
                if bad
                    push!( errors, err( prefix * k, msg( "must be $(kind)" ); index=i-1, rule=kind ))
                    break
                end
            end
        end
    elseif kind == "sums_to"
        total = sum( v isa AbstractVector ? sum( v ) : v for v in vs )
        isapprox( total, rule["value"] ) || push!( errors, err( key1, msg( "must add up to $(rule["value"])" ); rule=kind ))
    elseif kind == "less_or_equal"
        a, b = vs
        ok = (a isa AbstractVector && b isa AbstractVector) ? all( a .<= b ) : (isnum( a ) && isnum( b ) ? a <= b : true)
        ok || push!( errors, err( key1, msg( "must be no more than $(ks[2])" ); rule=kind ))
    end
    # enabled_when only affects forms; there's nothing to check
end

"""
Check `values` (parsed JSON) against description `items` (and `rules`). Returns
`(normalised, filled, errors)`: the values with defaults filled and normal form applied, the
dotted keys that were filled from defaults, and every problem found.
"""
function validate_values( items, values, enums::AbstractDict; rules=Any[], prefix::String="" )
    errors = Dict{String,Any}[]
    filled = String[]
    out = MicroapiJSON()
    if ! (values isa AbstractDict)
        push!( errors, err( rstrip( prefix, '.' ), "must be an object" ))
        return out, filled, errors
    end
    known = Set{String}()
    for it in flat_items( items )
        k = it["key"]
        push!( known, k )
        key = prefix * k
        if it["kind"] == "subsystem"
            if ! haskey( it, "items" )
                push!( errors, err( key, "can't be checked: its description wasn't loaded" ))
                continue
            end
            sub, f, e = validate_values( it["items"], Base.get( values, k, MicroapiJSON() ), enums;
                                         rules=Base.get( it, "rules", Any[] ), prefix=key * "." )
            out[k] = sub
            append!( filled, f )
            append!( errors, e )
        elseif ! haskey( values, k )
            if haskey( it, "default" )
                out[k] = it["default"]
                push!( filled, key )
            else
                push!( errors, err( key, "is missing, and has no default" ))
            end
        else
            out[k] = check_parameter!( errors, key, it, values[k], enums )
        end
    end
    for k in keys( values )
        k in known || push!( errors, err( prefix * k, "isn't a parameter of this subsystem" ))
    end
    if isempty( errors )
        for r in vcat( group_rules( items ), collect( rules ))
            check_rule!( errors, r, out, prefix )
        end
    end
    return out, filled, errors
end

"""Check values against a whole description."""
validate_values( description::AbstractDict, values ) =
    validate_values( description["items"], values, Base.get( description, "enums", MicroapiJSON() );
                     rules=Base.get( description, "rules", Any[] ))
