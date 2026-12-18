#=
The microapi routes, on a toy edition built from the test structs in v2-descriptions-tests.jl
(include that first). Needs the database, for stored sets and runs, but not ScotBen.
Requests go through Oxygen's `internalrequest`, so no server is started.
=#

using Test

function toy_edition()
    page = newpage()
    desc = describe_struct( page; subsystem="page", role="system",
        opts=DescribeOptions( rules=Dict( ""=>[MicroapiJSON( "kind"=>"length", "keys"=>["bands", "rates"], "relation"=>"one_fewer" )] )))
    nodes = Dict( "page"=>SubsystemNode( "page", "system", "model", desc["text"], String[], ["page"], desc ))
    named = Dict( "page"=>[make_named_set( "toy", "t1", nodes["page"], "current-law", MicroapiJSON( "label"=>"Current law" ), struct_values( page ))] )
    MicroapiEdition( model="toy", edition="t1", model_text=MicroapiJSON( "label"=>"Toy" ),
        text=MicroapiJSON( "label"=>"Toy edition" ), versions=Dict( "code"=>"toy 1" ),
        min_scenarios=1, max_scenarios=2, base_required=false, base_subsystem=nothing,
        capabilities=["changes", "named_sets"], nodes=nodes, top=["page"], named=named,
        outputs=[MicroapiJSON( "item"=>"total", "formats"=>["json"], "kind"=>"headline", "scenarios"=>"each",
                               "text"=>MicroapiJSON( "label"=>"Total" ))],
        compose=(base, pages) -> pages, run=(id, scs, progress) -> Dict(("total", "json")=>"1") )
end

function req( method, target, body=nothing )
    r = isnothing( body ) ? HTTP.Request( method, target ) :
        HTTP.Request( method, target, ["Content-Type"=>"application/json"], body isa String ? body : JSON.json( body ))
    resp = internalrequest( r )
    text = String( resp.body )
    j = (isempty( text ) || ! occursin( "json", HTTP.header( resp, "Content-Type" ))) ? nothing :
        JSON.parse( text; dicttype=MicroapiJSON )
    return resp.status, j, resp
end

const TOY = "/models/toy/editions/t1"

function clear_toy_rows()
    execonn( "delete from v2_runs where model = 'toy'" )
    execonn( "delete from v2_param_sets where model = 'toy'" )
end

@testset "microapi routes (toy edition)" begin
    register_edition!( toy_edition() )
    clear_toy_rows()

    @testset "read-only" begin
        st, j, _ = req( "GET", "/models" )
        @test st == 200
        @test "toy" in [m["model"] for m in j["items"]]
        st, j, _ = req( "GET", TOY )
        @test st == 200 && j["spec_version"] == MICROAPI_SPEC_VERSION
        st, j, _ = req( "GET", "$TOY/subsystems/page/description" )
        @test st == 200 && j["subsystem"] == "page"
        st, j, r = req( "GET", "/models/nope" )
        @test st == 404
        @test HTTP.header( r, "Content-Type" ) == "application/problem+json"
        st, j, _ = req( "GET", "$TOY/subsystems/nope" )
        @test st == 404
        st, j, _ = req( "GET", "$TOY/subsystems/page/sets" )
        @test [s["name"] for s in j["items"]] == ["current-law"]
    end

    named = find_named( get_edition( "toy", "t1" ), "page", "current-law" )

    @testset "sets" begin
        vals = deepcopy( named.values )
        vals["rates"] = [20.0, 41.0, 45.0]
        st, j, _ = req( "POST", "$TOY/subsystems/page/sets", MicroapiJSON( "values"=>vals ))
        @test st == 201
        id = j["id"]
        st2, j2, _ = req( "POST", "$TOY/subsystems/page/sets", MicroapiJSON( "values"=>vals ))
        @test st2 == 200 && j2["id"] == id      # same content, same id
        st, j, _ = req( "GET", "$TOY/subsystems/page/sets/$id" )
        @test st == 200 && j["values"]["rates"] == [20.0, 41.0, 45.0]
        st, j, _ = req( "GET", "$TOY/subsystems/page/sets/$id/changes?against=current-law" )
        @test st == 200
        @test [c["key"] for c in j["changes"]] == ["rates"]
        bad = merge( vals, MicroapiJSON( "rates"=>[20.0], "nonsense"=>1 ))
        st, j, _ = req( "POST", "$TOY/subsystems/page/sets", MicroapiJSON( "values"=>bad ))
        @test st == 422
        @test Set( e["key"] for e in j["errors"] ) ⊇ Set( ["nonsense"] )
        st, j, _ = req( "POST", "$TOY/subsystems/page/sets", "{not json" )
        @test st == 400
        st, _, _ = req( "POST", "$TOY/subsystems/page/validate", MicroapiJSON( "values"=>vals ))
        @test st == 204
    end

    @testset "run requests" begin
        ed = get_edition( "toy", "t1" )
        r = resolve_run_request( ed, MicroapiJSON( "scenarios"=>[MicroapiJSON( "label"=>"a", "system"=>MicroapiJSON( "page"=>"current-law" ))] ))
        @test r["scenarios"][1]["system"]["page"] == named.id   # names become ids
        @test r["outputs"] == ["total"] && r["compare"] == "first"
        @test_throws MicroapiProblem resolve_run_request( ed, MicroapiJSON( "scenarios"=>[] ))
        @test_throws MicroapiProblem resolve_run_request( ed, MicroapiJSON( "scenarios"=>[MicroapiJSON()], "outputs"=>["nope"] ))
        @test compare_pairs( "first", 3 ) == [[0, 1], [0, 2]]
        @test compare_pairs( "previous", 3 ) == [[0, 1], [1, 2]]
        @test compare_pairs( [[0, 2]], 3 ) == [[0, 2]]
        @test isnothing( compare_pairs( [[2, 0]], 3 ))
        st, j, _ = req( "POST", "$TOY/runs", MicroapiJSON( "scenarios"=>[MicroapiJSON( "system"=>MicroapiJSON( "page"=>"current-law" ))] ))
        @test st == 202
        @test j["status"] == "pending" && j["queue_position"] isa Integer
        st, j2, _ = req( "GET", "$TOY/runs/$(j["id"])" )
        @test st == 200 && j2["id"] == j["id"]
        st, j3, _ = req( "POST", "$TOY/runs/$(j["id"])/cancel" )
        @test st == 200 && j3["status"] == "cancelled"
        st, _, _ = req( "GET", "$TOY/runs/$(j["id"])/outputs" )
        @test st == 409
    end
    clear_toy_rows()
end
