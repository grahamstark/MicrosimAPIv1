#=
Descriptions, values and validation, on small structs defined here (no ScotBen needed).
=#

@enum TestTreatment tt_keep tt_abolish tt_halve

@tags mutable struct TestChild
    amount :: Float64 & (edit=(; label="Amount", min=0.0, unit="£s pw", prec=2))
end

@tags mutable struct TestPage
    rates :: Vector{Float64} & (edit=(; label="Rates", min=0.0, max=100.0, agroup="Income Tax", unit="%", prec=2))
    bands :: Vector{Float64} & (edit=(; label="Thresholds", min=0.0, agroup="Income Tax", unit="£s pa", prec=0))
    allowance :: Float64 & (edit=(; label="Allowance", min=0.0, unit="£s pa"))
    age :: Int & (edit=(; label="Age", min=0, max=18, unit="Years"))
    abolished :: Bool & (edit=(; label="Abolish it"))
    treatment :: TestTreatment & (edit=(; label="Treatment"))
    included :: Set{TestTreatment} & (edit=(; label="Included"))
    by_code :: Dict{Symbol,Float64} & (edit=(; label="By code"))
    child :: TestChild & (edit=(; label="Child"))
    opaque :: Vector{TestChild} & (edit=(; label="Not representable"))
end

newpage() = TestPage( [20.0, 40.0, 45.0], [30000.0, 125000.0], 12570.0, 16, false, tt_keep,
                      Set([tt_keep, tt_halve]), Dict(:S1=>1.5, :S2=>2.5), TestChild( 10.0 ), [TestChild( 1.0 )] )

const TEST_RULES = Dict( "" => [MicroapiJSON( "kind"=>"length", "keys"=>["bands", "rates"], "relation"=>"one_fewer" ),
                                MicroapiJSON( "kind"=>"increasing", "keys"=>["bands"] )] )

@testset "v2 descriptions: describe_struct" begin
    d = describe_struct( newpage(); subsystem="TestPage", origin="curated", opts=DescribeOptions( rules=TEST_RULES ))
    @test d["subsystem"] == "TestPage" && d["role"] == "system" && d["origin"] == "curated"
    items = d["items"]
    # rates and bands share an agroup, so they become one group
    @test items[1]["kind"] == "group" && items[1]["group"] == "income_tax"
    @test [i["key"] for i in items[1]["items"]] == ["rates", "bands"]
    rates, bands = items[1]["items"]
    @test rates["type"] == "array" && rates["of"] == "number"
    @test rates["edit"] == Dict( "min"=>0.0, "max"=>100.0, "unit"=>"%", "precision"=>2 )
    @test bands["edit"]["unit"] == "£" && bands["edit"]["period"] == "year"
    byk = Dict( i["key"] => i for i in flat_items( items ))
    @test byk["age"]["type"] == "integer" && byk["age"]["edit"]["unit"] == "years"
    @test byk["abolished"]["type"] == "boolean" && byk["abolished"]["text"]["label"] == "Abolish it"
    @test byk["treatment"]["type"] == "enum" && byk["treatment"]["enum"] == "TestTreatment"
    @test byk["included"]["type"] == "set" && byk["included"]["default"] == ["tt_halve", "tt_keep"]
    @test byk["by_code"]["type"] == "map" && byk["by_code"]["keys"]["codes"] == ["S1", "S2"]
    @test byk["child"]["kind"] == "subsystem" && byk["child"]["items"][1]["edit"]["period"] == "week"
    @test d["enums"]["TestTreatment"]["values"] == [Dict("value"=>v) for v in ["tt_keep", "tt_abolish", "tt_halve"]]
    @test d["x-unsupported"] == ["opaque"]
    @test length( d["rules"] ) == 2
    # untagged structs get labels made from field names
    @test describe_struct( TestChild( 1.0 ); subsystem="x.child" )["text"]["label"] == "Child"
end

@testset "v2 descriptions: values round trip" begin
    p = newpage()
    v = struct_values( p )
    @test !haskey( v, "opaque" )
    @test v["child"] == Dict( "amount"=>10.0 )
    v["rates"] = [20.0, 41.0, 46.0]
    v["treatment"] = "tt_halve"
    v["included"] = ["tt_abolish"]
    v["by_code"] = Dict( "S1"=>3.0, "S2"=>4.0 )
    v["child"]["amount"] = 12.5
    q = newpage()
    apply_values!( q, v )
    @test q.rates == [20.0, 41.0, 46.0] && q.treatment == tt_halve && q.included == Set([tt_abolish])
    @test q.by_code == Dict( :S1=>3.0, :S2=>4.0 ) && q.child.amount == 12.5
    @test q.opaque[1].amount == 1.0   # untouched
    @test struct_values( q ) == v
end

@testset "v2 descriptions: validation" begin
    d = describe_struct( newpage(); subsystem="TestPage", opts=DescribeOptions( rules=TEST_RULES ))
    good = struct_values( newpage() )
    vals, filled, errors = validate_values( d, good )
    @test isempty( errors ) && isempty( filled ) && vals == good

    # missing keys are filled from defaults and reported
    partial = copy( good ); delete!( partial, "age" ); delete!( partial, "child" )
    vals, filled, errors = validate_values( d, partial )
    @test isempty( errors ) && sort( filled ) == ["age", "child.amount"] && vals["age"] == 16

    # every problem is reported, not just the first
    bad = deepcopy( good )
    bad["rates"] = [20.0, 140.0, -1.0]   # two out of range
    bad["age"] = 2.5                      # not whole
    bad["treatment"] = "tt_nonsense"
    bad["included"] = ["tt_keep", "tt_keep"]
    bad["by_code"] = Dict( "S9"=>1.0 )
    bad["child"]["amount"] = -3.0
    bad["surplus"] = 1
    vals, filled, errors = validate_values( d, bad )
    keys_ = sort( [e["key"] for e in errors] )
    @test keys_ == sort( ["rates", "rates", "age", "treatment", "included", "by_code.S9", "child.amount", "surplus"] )
    @test sort( [e["index"] for e in errors if e["key"] == "rates"] ) == [1, 2]

    # rules run once the fields themselves are valid
    r = deepcopy( good ); r["bands"] = [125000.0, 30000.0]
    _, _, errors = validate_values( d, r )
    @test length( errors ) == 1 && errors[1]["rule"] == "increasing" && errors[1]["index"] == 1
    r = deepcopy( good ); r["bands"] = [30000.0]
    _, _, errors = validate_values( d, r )
    @test length( errors ) == 1 && errors[1]["rule"] == "length"

    # sets are put in normal (sorted) order, so ids don't depend on order
    s = deepcopy( good ); s["included"] = ["tt_keep", "tt_halve"]
    vals, _, errors = validate_values( d, s )
    @test isempty( errors ) && vals["included"] == ["tt_halve", "tt_keep"]

    # integers given as 16.0 are normalised to 16
    s = deepcopy( good ); s["age"] = 16.0
    vals, _, _ = validate_values( d, s )
    @test vals["age"] === 16
end
