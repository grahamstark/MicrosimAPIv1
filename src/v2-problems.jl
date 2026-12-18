#=
microapi errors: RFC 9457 "problem details", served as application/problem+json.

Route handlers report a problem by throwing a `MicroapiProblem`; `microapi_guard`, which
wraps each microapi handler, turns it into a response. Anything else that escapes a handler
is a bug: it is logged with its backtrace and the client gets a 500 with a safe message.
v1's routes don't use the guard, so they behave exactly as before.
=#

"""
A problem to report to the client. `errors` lists every validation problem, each a Dict with
"message" and optionally "key", "index" and "rule".
"""
struct MicroapiProblem <: Exception
    status :: Int
    title  :: String
    detail :: Union{String,Nothing}
    errors :: Vector{Dict{String,Any}}
end

MicroapiProblem( status::Int, title::AbstractString; detail=nothing, errors=Dict{String,Any}[] ) =
    MicroapiProblem( status, String(title), isnothing(detail) ? nothing : String(detail), errors )

Base.showerror( io::IO, p::MicroapiProblem ) = print( io, "MicroapiProblem $(p.status): $(p.title)",
    isnothing(p.detail) ? "" : " - $(p.detail)" )

not_found( what::AbstractString ) = MicroapiProblem( 404, "Not found"; detail=what )
bad_request( what::AbstractString ) = MicroapiProblem( 400, "Malformed request"; detail=what )
conflict( what::AbstractString ) = MicroapiProblem( 409, "Conflict"; detail=what )
invalid( errors::Vector{Dict{String,Any}}; title="Invalid parameters" ) = MicroapiProblem( 422, title; errors=errors )

function problem_response( p::MicroapiProblem; headers=Pair{String,String}[] )::HTTP.Response
    doc = Dict{String,Any}( "type"=>"about:blank", "title"=>p.title, "status"=>p.status )
    isnothing( p.detail ) || (doc["detail"] = p.detail)
    isempty( p.errors ) || (doc["errors"] = p.errors)
    return HTTP.Response( p.status,
        ["Content-Type"=>"application/problem+json", headers...];
        body = JSON.json( doc ))
end

"""
A JSON response with the right content type; `nothing` gives an empty 204.
"""
function json_response( status::Int, body; headers=Pair{String,String}[] )::HTTP.Response
    if status == 204
        return HTTP.Response( 204, headers )
    end
    return HTTP.Response( status, ["Content-Type"=>"application/json", headers...]; body = JSON.json( body ))
end

"""
Run a route's body, turning a thrown `MicroapiProblem` into its problem response, and
anything else into a safe 500 (logged with its backtrace). Every microapi route wraps its
body in this: Oxygen catches handler errors itself, before any middleware sees them, and
answers with its own 500.

    @get "/models/{model}" function( req, model::String )
        microapi_guard() do
            ...
        end
    end
"""
function microapi_guard( f::Function )::HTTP.Response
    try
        return f()
    catch e
        e isa MicroapiProblem && return problem_response( e )
        @error "unhandled error in microapi route" exception=(e, catch_backtrace())
        return problem_response( MicroapiProblem( 500, "Internal server error";
            detail="Something went wrong on the server. The details have been logged." ))
    end
end
