# NOTES ON SPEC 

I'm excited about this. I really like the professionalism of your proposal - how
well it handles errors, the layout and so on. However it seems a bit too close
to the Policy Engine proposal. My existing one is very amateurish by comparison,
but I do think my version has not a bad design. Some notes:

1) Broadly, I'd like our API to be able to supply a client with enough
information allow it to build an interface itself, so labels, help text, editing
infomation for the parameters. In the docs directory, I've included
policy_parameters_for_inputs_lmem.xml which is quite an old xml file that
contains fields for such information. We don't need to follow this - it's just
an illustration. Most of this information should be optional for some model
using the API - we could just infer labels and descriptions for variable names,
for instance. Or should this info just be in an accompanying document?

2) that most models I know of distinguish between parameter systems (tax rates
and so on) and run settings (number of households to run over, weighting,
uprating and so on). The settings would apply to all all the parameter sets in a
run (pre- and post-, for example). Maybe other models don't have this
distinction though - climate, transport, perhaps. My attempt maintains this
distinction;

3) parameters might not be numeric; for example there might be an enumerated
type describing options for the tax base;

4) A lot of this, and Policy Engine generally, assume there's a base comparison
system. There should be for a microsimulation model, but I have clients who
don't bother with one. I imagine models 

## Section 2

layout - all fine. 

- The standard-outputs/ contents look all like Policy Engine things.

Testing in Python: not my favourite language but fine. I need to learn pytest.

## 3

A general point: I think we should keep descriptions of parameters
(min/max/period, etc.) and parameter values distinct. My current version does
that. So one call to get descriptions, optionally one to get lists of possible
parameter sets, and then one to get the parameters themsselves. The descriptions
might have default values, perhaps.

### 3.1 

Explain 'no envelope' please?

### 3.2

### 3.3

This OT for now, but one thing I'd like to work on is annotations for parameters
built in to the Julia structs that declare them. There is a basic version in the
'SimpleParams' struct in scotben-functions.jl using the StuctUtils package. 

`start` and `end` should probably be kept around for the PolicyEngine mapping but
should be optional - there might be multiple systems that have the same date,
e.g. different party's election manifesto pledges, and you might want to compare
an old system with a new one. Dates might be relevant in an entire system's
metadata: maybe several dates: a policy might be announced on one date, come in
to force on another, be abolished on a third, and so on. 

## 4

### 4.1

capabilities: our current version version has a quite rich set of information on
outputs, and I'd like that retained.

### 4.2 

A lot of this is from Policy Engine, and there it's mostly a hangover from the
Python package PM was origonally build from (forget the name). Clearly we'll
need something like this to map to and from the Policy Engine API but I don't
know of it fits in our API.

### 4.3 

See above: we need quite a lot of fields here, similar to the xml file above.

### 4.4

• "Policies and assumptions are immutable:" explain 'immutable' here?
• "The policy is the diff from current law, not a full parameter set": the
current API just sends and receives everything. Diffs could be awkward if e.g. a
there are fewer tax rates and bands;
• No policy means current law. ": as above, some systems might not have
defaults;
• "Assumptions are PolicyEngine's "dynamics": behavioural responses kept apart
from the policy itself." this the model's run settings; there's a /settings/
path in the current API.


### 4.6 Outputs

All fine

### 4.7


These are the Policy Engine outputs. I don't think we need these - not sure
exactly what the mean anyway. A macro or climate model probably wouldn't have
these. 

## 5. The PolicyEngine adapter

Probably needs a wee tweak if we revise the API.







