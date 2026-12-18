module MicrosimAPIv1

include( "uses.jl")
include( "utils.jl")
include( "examples.jl")
include( "scotben-functions.jl")
include( "db-functions-and-consts.jl")
include( "microsim-api-oxygen.jl")
include( "scotben-runner.jl")
include( "initialisation-functions.jl")
# microapi (spec 0.2) routes, beside v1's
include( "v2-ids.jl")
include( "v2-problems.jl")
include( "v2-descriptions.jl")
include( "v2-backend.jl")
include( "v2-db.jl")
include( "v2-scotben.jl")
include( "v2-runner.jl")
include( "v2-routes.jl")

const TEST_PORT = 8999
const LIVE_PORT = 9091

export doserve, testserve

"""
Build and register the microapi editions (descriptions, named sets, output catalogue).
Needs the database, for v1's output descriptions. Called by the servers and the runner.
"""
function initialise_microapi!()
    register_scotben_editions!( get_output_descriptions( "scotben" )[2] )
end


function create_logger( postfix :: String )
    datestring = Dates.format(now(), "dd-u-YYYY")
    io = open( joinpath( homedir(), "api-logging", "MicrosimAPI-$(datestring)-$(postfix).log"), "w+")
    base_logger = SimpleLogger(io, Logging.Info ) # or Debug, Warn, Error
    logger = FlushingLogger(base_logger, io)
    global_logger(logger)
end

function doserve()
    create_logger( "server-live")
    initialise_microapi!()
    serve(; middleware=[CorsMiddleware], port=LIVE_PORT)
end

function testserve()
    create_logger( "server-dev")
    initialise_microapi!()
    serve(; middleware=[CorsMiddleware], port=TEST_PORT, revise=:eager)
end

end # module
