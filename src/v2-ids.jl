#=
microapi content-derived ids.

    id = UUIDv5( MICROAPI_NAMESPACE, kind * "\n" * canonical_json( content ) )

where `canonical_json` is the JSON Canonicalization Scheme, RFC 8785, and `kind` is
"parameter-set" or "run". See `docs/conventions.md` in the microapi repo for what `content`
holds for each kind. `test/v2-ids-tests.jl` checks this against the spec's test vectors.

`content` must already be plain JSON data: Dicts with String keys, Vectors, Strings,
Numbers, Bools and `nothing` - e.g. what `JSON.parse` returns.
=#

using SHA
using UUIDs

const MICROAPI_NAMESPACE = UUID("60c7cb4f-89cd-4b03-8c9f-05b83d946797")
const ID_KINDS = ("parameter-set", "run")

"""
A number written as ECMAScript's `Number.prototype.toString` does (RFC 8785, 3.2.2.3).
"""
function canonical_number( x :: Real )::String
    if x isa Bool
        throw( ArgumentError( "a Bool is not a JSON number" ))
    end
    f = Float64( x )
    if x isa Integer && Integer( f ) != x
        throw( ArgumentError( "integer $x can't be represented exactly as an IEEE 754 double" ))
    end
    isfinite( f ) || throw( ArgumentError( "NaN and Inf aren't allowed in JSON" ))
    f == 0 && return "0" # covers -0.0 too
    sign = f < 0 ? "-" : ""
    # Julia's `repr` gives the shortest digits that round-trip, as ECMAScript requires,
    # in forms like "123.45", "1.0e-7" or "1.0e21". Pull out the digits and the exponent,
    # then lay them out the ECMAScript way.
    r = repr( abs( f ))
    mant, exps = occursin( 'e', r ) ? split( r, 'e' ) : (r, "0")
    e10 = parse( Int, exps )
    whole, frac = occursin( '.', mant ) ? split( mant, '.' ) : (mant, "")
    alldigits = whole * frac
    lead_zeros = length( alldigits ) - length( lstrip( alldigits, '0' ))
    digits = rstrip( lstrip( alldigits, '0' ), '0' )
    n = length( whole ) + e10 - lead_zeros  # position of the decimal point
    k = length( digits )                    # number of significant digits
    s = if k <= n <= 21
        digits * "0"^(n - k)
    elseif 0 < n <= 21
        digits[1:n] * "." * digits[n+1:end]
    elseif -6 < n <= 0
        "0." * "0"^(-n) * digits
    else
        e = n - 1
        digits[1:1] * (k > 1 ? "." * digits[2:end] : "") * "e" * (e >= 0 ? "+" : "-") * string( abs( e ))
    end
    return sign * s
end

"""
A string as RFC 8785 requires: only `"`, `\\` and control characters escaped.
"""
function canonical_string( s :: AbstractString )::String
    io = IOBuffer()
    print( io, '"' )
    for c in s
        if c == '"'
            print( io, "\\\"" )
        elseif c == '\\'
            print( io, "\\\\" )
        elseif c == '\b'
            print( io, "\\b" )
        elseif c == '\f'
            print( io, "\\f" )
        elseif c == '\n'
            print( io, "\\n" )
        elseif c == '\r'
            print( io, "\\r" )
        elseif c == '\t'
            print( io, "\\t" )
        elseif c < ' '
            print( io, "\\u", string( UInt32( c ), base=16, pad=4 ))
        else
            print( io, c )
        end
    end
    print( io, '"' )
    return String( take!( io ))
end

canonical_json( ::Nothing ) = "null"
canonical_json( b :: Bool ) = b ? "true" : "false"
canonical_json( x :: Real ) = canonical_number( x )
canonical_json( s :: AbstractString ) = canonical_string( s )
canonical_json( s :: Symbol ) = canonical_string( string( s ))
canonical_json( v :: Union{AbstractVector,Tuple} ) = "[" * join( (canonical_json( x ) for x in v), "," ) * "]"

function canonical_json( d :: AbstractDict )::String
    ks = collect( keys( d ))
    for k in ks
        k isa Union{AbstractString,Symbol} || throw( ArgumentError( "JSON object keys must be strings, not $(typeof(k))" ))
    end
    # keys are sorted by their UTF-16 code units
    sort!( ks; by = k -> transcode( UInt16, string( k )))
    return "{" * join( (canonical_string( string( k )) * ":" * canonical_json( d[k] ) for k in ks), "," ) * "}"
end

canonical_json( x ) = throw( ArgumentError( "not plain JSON data: $(typeof(x))" ))

"""
UUID version 5 (RFC 9562): SHA-1 of the namespace's 16 bytes followed by the name's UTF-8
bytes. Written out here because `UUIDs.uuid5` calls `unescape_string` on the name first, so
backslash escapes in canonical JSON (`\\"`, `\\n`) would be hashed as the raw characters.
"""
function uuid5_bytes( ns :: UUID, name :: AbstractString )::UUID
    nsbytes = reverse( reinterpret( UInt8, [ns.value] ))  # big-endian
    h = sha1( vcat( nsbytes, Vector{UInt8}( codeunits( String( name )))))
    v = foldl( (acc, b) -> (acc << 8) | UInt128( b ), h[1:16]; init = UInt128( 0 ))
    v &= ~(UInt128( 0xf ) << 76); v |= UInt128( 5 ) << 76      # version 5
    v &= ~(UInt128( 0x3 ) << 62); v |= UInt128( 0x2 ) << 62    # RFC variant
    return UUID( v )
end

"""
The content-derived id of `content`, for `kind` "parameter-set" or "run".
"""
function content_id( kind :: AbstractString, content )::UUID
    kind in ID_KINDS || throw( ArgumentError( "kind must be one of $ID_KINDS" ))
    return uuid5_bytes( MICROAPI_NAMESPACE, kind * "\n" * canonical_json( content ))
end
