#=
Content ids, checked against the microapi spec's test vectors.
`v2-data/ids.json` is a copy of `conformance/vectors/ids.json` from the microapi repo:
copy it again whenever the spec's vectors change.
=#

@testset "v2 ids: spec test vectors" begin
    vectors = JSON.parsefile( joinpath( @__DIR__, "v2-data", "ids.json" ))
    @test vectors["namespace"] == string( MICROAPI_NAMESPACE )
    for v in vectors["vectors"]
        @test canonical_json( v["content"] ) == v["canonical"]
        @test string( content_id( v["kind"], v["content"] )) == v["id"]
    end
end

@testset "v2 ids: numbers, RFC 8785 appendix B and others" begin
    for (x, expected) in [
            (0.0, "0"), (-0.0, "0"), (1e-7, "1e-7"), (1e21, "1e+21"), (1e20, "100000000000000000000"),
            (333333333.3333333, "333333333.3333333"), (1e23, "1e+23"), (9007199254740992.0, "9007199254740992"),
            (295147905179352830000.0, "295147905179352830000"), (5e-324, "5e-324"),
            (1.7976931348623157e308, "1.7976931348623157e+308"), (0.000001, "0.000001"), (4.5, "4.5"),
            (12570, "12570"), (12570.0, "12570"), (-1.5e-9, "-1.5e-9")]
        @test canonical_json( x ) == expected
    end
    @test_throws ArgumentError canonical_json( NaN )
    @test_throws ArgumentError canonical_json( 2^60 + 1 )
end

@testset "v2 ids: strings and key order" begin
    @test canonical_json( Dict( "ﬁ"=>1, "\U1F600"=>2, "€"=>3 )) == "{\"€\":3,\"😀\":2,\"ﬁ\":1}"
    @test canonical_json( "a\"b\\c\nd\u01" ) == "\"a\\\"b\\\\c\\nd\\u0001\""
end
