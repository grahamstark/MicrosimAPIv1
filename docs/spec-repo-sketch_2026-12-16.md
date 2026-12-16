# MicrosimAPI: a separate spec project, and PolicyEngine behind it

Claude (Opus 5.5), 16 December 2026. **A sketch for discussion; nothing has been moved or created.**

This follows the decisions of 16 December:

1. The API becomes a separate, language-neutral project. MicrosimAPIv1 becomes the first implementation of it.
2. PolicyEngine sits *behind* the API, through an adapter. We don't aim to be a superset of their API, but we keep their ideas where they're better.

It replaces the "PolicyEngine core plus extensions" framing of [`v2-draft/README.md`](v2-draft/README.md). Most of [`v2-draft/openapi.yaml`](v2-draft/openapi.yaml) carries over, with the core and the extensions swapping places.

## 1. Projects

There are three repositories, plus the front ends.

| Repository | What it holds | Language |
|---|---|---|
| `microsim-api` (name to be decided) | The spec, its docs, the conformance tests, id test vectors | Language-neutral (YAML, JSON Schema, Markdown); tests in Python |
| `MicrosimAPIv1` (this repo, renaming optional) | The ScotBen server: the reference implementation | Julia |
| `microsim-api-policyengine` | The adapter: our API in front, PolicyEngine's `/v2` behind | Python suggested; see 5.6 |

The front ends (`~/VirtualWorlds/vwebsites/models`) talk only to our API. They never talk to PolicyEngine directly.

## 2. Layout of the spec repository

```
microsim-api/
├── README.md                  what it is, status, links to implementations
├── LICENSE                    e.g. CC-BY-4.0 for spec and docs, MIT for tests and tools
├── CHANGELOG.md               spec versions, independent of any implementation
├── spec/
│   ├── openapi.yaml           root document: info, servers, tags, $refs only
│   ├── paths/                 one file per resource group
│   │   ├── models.yaml
│   │   ├── parameters.yaml
│   │   ├── pages.yaml
│   │   ├── policies.yaml
│   │   ├── assumptions.yaml
│   │   ├── reports.yaml
│   │   └── outputs.yaml
│   ├── schemas/               JSON Schema 2020-12, one object per file
│   │   ├── model.json, model-version.json, capabilities.json
│   │   ├── parameter.json, schedule.json, dated-value.json
│   │   ├── page.json, page-field.json, page-rule.json
│   │   ├── policy.json, assumption-set.json
│   │   ├── report.json, run.json, progress.json
│   │   ├── output-item.json
│   │   └── problem.json       errors (RFC 9457)
│   ├── standard-outputs/      optional output types with fixed schemas (section 4.7)
│   │   ├── budget-summary.json
│   │   ├── decile-impacts.json
│   │   ├── poverty-rates.json
│   │   └── inequality.json
│   └── examples/              request and response examples, used by the docs AND the tests
├── docs/
│   ├── index.md               overview and a five-minute tour
│   ├── concepts.md            models, parameters, pages, policies, reports, runs, outputs
│   ├── conventions.md         ids, canonical JSON, periods and units, dates, errors, paging
│   ├── standard-outputs.md
│   ├── implementers-guide.md  what a new engine must provide, smallest first
│   ├── mashups.md             several engines behind one front end; linking models (later)
│   └── adapters/policyengine.md   how PolicyEngine's concepts map onto ours
├── conformance/
│   ├── README.md              how to run it against any server URL
│   ├── vectors/
│   │   └── policy-ids.json    canonical JSON → id test vectors (section 3.2)
│   ├── test_core.py           scenario tests for the core
│   ├── test_pages.py          one file per optional capability
│   ├── test_assumptions.py
│   ├── test_standard_outputs.py
│   └── test_schema_fuzz.py    generated from the spec with Schemathesis
└── .github/workflows/
    ├── lint.yml               Redocly or Spectral lint; all examples validate against the schemas
    └── docs.yml               build and publish the docs (e.g. Redoc plus MkDocs)
```

Some notes on the layout:

- **Splitting the spec into files** keeps diffs readable. Tools bundle it into one file for publishing.
- **Examples are shared** between the docs and the tests, so the docs can't show something the tests would reject.
- **The conformance tests are language-neutral** because they test over HTTP. Running them looks like `pytest conformance --server https://… --model scotben`. They are written in Python only because that's the easiest test tool to install. They report which capabilities a server passes.
- **Spec versions follow SemVer.**
  - Servers say which spec version they implement.
  - Within a major version, changes only add things.

## 3. Conventions

### 3.1 Requests and responses

- **No envelope.** A success returns the object itself, with HTTP 200 or 201.
  - Errors are RFC 9457 "problem details": `{"type", "title", "status", "detail", "errors": [...]}`, served as `application/problem+json`.
  - This is plainer than PolicyEngine's `{status, message, result}` wrapper and better supported by tools in every language. The adapter converts between the two.
  - *Decision needed: see 6.2.*
- **Lists are paged** with `?limit=&cursor=` and return `{"items": [...], "next_cursor": ...}`.
- **Status codes:**
  - 400 for malformed requests;
  - 404 for unknown resources;
  - 409 for conflicts;
  - 422 for validation failures, with every failing field in `errors`;
  - 429 with `Retry-After` for queue and rate limits.
- **Everything belongs to a model:** routes start `/models/{model_id}/…`. One server can host several models (ScotBen, PolicyEngine UK through the adapter, a macro model), which is what a mashup front end needs.

### 3.2 Ids

- **Models and versions have readable ids:** `scotben`, `scotben/2026a`, `policyengine-uk/2.14.0`.
- **Policy, assumption and report ids are content-addressed UUIDv5s:**
  - The input is the canonical JSON of the content, under a fixed namespace UUID written in the spec.
  - "Canonical" is RFC 8785 (JSON Canonicalization Scheme). It isn't invented here, and libraries exist for most languages.
  - `conformance/vectors/policy-ids.json` gives inputs and the ids they must produce, so implementations can check themselves.
- **Run ids** are server-assigned, because rerunning the same report gives a new run.

### 3.3 Periods, units and dates

- **Every parameter states its own `period`** (`week`, `month`, `year` or `none`) and its `unit` (`currency`, `percent`, `fraction`, `count`, `years`, `boolean`, …).
  - Values are exchanged in the period the parameter is stored in, so there's no conversion and no rounding round trips.
  - Clients that want annual figures can convert, because the period is stated.
  - ScotBen's parameters stay weekly or as stored; PolicyEngine's stay annual.
- **Percent and fraction are kept apart.**
  - ScotBen's pages show rates as percentages (20), and PolicyEngine stores them as fractions (0.2).
  - The catalogue states which applies to each parameter. A page field can show a fraction as a percentage, using the field's `display_unit`.
- **Dates are ISO 8601.**
  - Parameter values carry `start` and optional `end`, as PolicyEngine's do.
  - A report states the period it simulates.

### 3.4 Identity and limits

- **There are no user accounts in the core.** Policies and reports are shared and content-addressed. This removes v1's uid in the query string.
- **API keys are optional**, sent in an `Authorization: Bearer` header. Servers may need them, mainly so they can apply limits per key.

## 4. Spec outline

The spec has a **core**, which every server implements, and **capabilities**, which are optional and which a server declares.

### 4.1 Models and versions (core)

```
GET /models
GET /models/{model}
GET /models/{model}/versions
GET /models/{model}/versions/{version}
```

A model version gives the following:

- `kind`: `microsimulation`, `macro`, `cge`, … This is free text, with suggested values.
- `datasets` and `regions`, e.g. `country/scotland`, with the default for each.
- **`capabilities`**: what this server offers for this version, e.g.
  ```json
  { "spec_version": "1.0",
    "capabilities": ["pages", "assumptions", "progress", "bundle"],
    "standard_outputs": ["budget-summary", "decile-impacts", "poverty-rates"] }
  ```
  A client reads this before showing a menu, and the conformance tests read it to decide what to test.

Most requests can leave the version out. The server then uses the current version and says which one it used in the response.

### 4.2 Parameter catalogue (core)

```
GET /models/{model}/parameters?prefix=income_tax.&limit=&cursor=
GET /models/{model}/parameters/{path}
```

This is complete and flat, and designed for programs to use. Each entry has:

- `path`: stable and dotted, e.g. `income_tax.non_savings.rates`;
- `label`, `description`, `unit`, `period`;
- `type`: `number`, `integer`, `boolean`, `enum` (with options), or **`schedule`**;
- `values`: dated values (current law), each with `start` and `end`.

A **schedule** is the list object for banded systems: income tax rates and thresholds, NI bands, taper steps.

```json
{ "type": "schedule",
  "columns": [ {"key": "rate", "unit": "percent"}, {"key": "threshold", "unit": "currency", "period": "year"} ],
  "values": [ { "start": "2026-04-06",
                "value": [ {"rate": 19, "threshold": 0}, {"rate": 20, "threshold": 2827}, … ] } ] }
```

- On the ScotBen side, this replaces paired arrays such as `taxrates` plus `taxbands`, where the bands must have one fewer entry than the rates.
- On the PolicyEngine side, it replaces their `brackets[n].rate` and `brackets[n].threshold` leaf parameters.
- A schedule can be changed as a whole, which allows adding and removing bands. Neither of the other two layouts handles that cleanly.

### 4.3 Pages (capability `pages`)

```
GET  /models/{model}/pages
GET  /models/{model}/pages/{page}?policy={policy_id}
POST /models/{model}/pages/{page}/validate
POST /models/{model}/pages/{page}/policies
```

A page is a curated view over the catalogue. It doesn't replace the catalogue. Most of this comes from `v2-draft`'s `PageField`:

- **Fields** have:
  - `key`, `label`, `type` (including `schedule`) and `group` (v1's `agroup`);
  - `unit`, `display_unit`, `min`, `max`, `precision`, `default`;
  - `value`, which is the value under `?policy=` if given.
- **`maps_to`** lists the catalogue paths each field sets. A field may set several paths, e.g. one "child payment" field setting both the SCP and the UC child element. The page says so openly.
- **`rules`** across fields are machine-readable, e.g. "thresholds increase". The server always checks them too.
- **`origin`** is `curated` or `generated`:
  - curated pages are written by hand, like v1's `SimpleParams` and `UBIParams`;
  - generated pages are made from the catalogue's path tree, one per subtree, so any model has *some* pages.

`POST …/policies` takes the filled-in form and returns an ordinary policy, containing only the paths that differ from current law. After that, everything uses the catalogue paths, so a policy made on a page and one made by a script work the same.

### 4.4 Policies (core) and assumptions (capability `assumptions`)

```
POST /models/{model}/policies           {label?, values: [{path, value, start?, end?}]}
GET  /models/{model}/policies/{id}
POST /models/{model}/assumptions        same shape, but behavioural parameters
GET  /models/{model}/assumptions/{id}
```

- **Policies and assumptions are immutable**, and their ids come from their content. Posting the same content twice returns the same id, with 200 rather than 201.
- **The policy is the diff from current law**, not a full parameter set.
- **No policy means current law.**
- **Assumptions are PolicyEngine's "dynamics"**: behavioural responses kept apart from the policy itself.
  - In ScotBen these would be the labour-supply response settings, if and when they're exposed.
  - *Name to be decided, see 6.5.*

### 4.5 Reports and runs (core); progress (capability `progress`)

```
POST /models/{model}/reports            {baseline?, reform, assumptions?, dataset?, region?, period, version?}
GET  /models/{model}/reports/{id}
GET  /models/{model}/reports/{id}/runs
POST /models/{model}/reports/{id}/runs  rerun, e.g. after a new model version
GET  /models/{model}/reports/{id}/runs/{run}
```

- **A report is the comparison** of one baseline against one reform.
  - Its id comes from its content, which **includes the model version**.
  - Posting an identical report returns the existing one. That deduplication replaces v1's results cache and fixes its stale-cache bug.
- **A run is one execution of a report.** It records:
  - `status`: `pending`, `running`, `succeeded` or `failed` (v1's codes map onto these as in `v2-draft`);
  - its timestamps;
  - the exact model, data and engine versions;
  - `error`, a short message that is safe to show.
- **Progress is part of the run object**, under the `progress` capability:
  - `phase`;
  - an optional `fraction_done`;
  - optional per-thread entries, as v1's `run_state` has now.

  Clients poll the run. `Retry-After` hints at the polling interval.

### 4.6 Outputs (core)

```
GET /models/{model}/versions/{version}/outputs            the catalogue
GET /models/{model}/reports/{id}/runs/{run}/outputs
GET /models/{model}/reports/{id}/runs/{run}/outputs/{item}?format=json|csv|html|svg
GET /models/{model}/reports/{id}/runs/{run}/bundle.zip    capability "bundle"
```

**The output catalogue is the core**, and it describes itself. Each item has:

- `item`, `title` and `description`;
- `formats`;
- `shape`: `table`, `series`, `scalar` or `chart`;
- a `schema` for its JSON form;
- optionally, `standard_type` (section 4.7).

This is v1's `result_description`, generalised, and it's what lets a macro model and a microsimulation sit behind the same front end.

### 4.7 Standard output types (optional)

A standard type is a named output with a schema fixed by the spec. A model's catalogue says which of its items implements which type. They make side-by-side comparisons possible ("ScotBen and PolicyEngine on the same reform") without making every model produce deciles.

The first set is taken from PolicyEngine's economy result, because those are good definitions:

- **`budget-summary`:** tax revenue, benefit spending and the net budget change, each for the baseline, the reform and the difference.
- **`decile-impacts`:** average and relative change by income decile, plus "winners and losers" shares within each decile.
- **`poverty-rates`:** by age group and by sex, before and after housing costs (BHC/AHC). Scottish targets need AHC.
- **`inequality`:** Gini, and the top 10% and top 1% income shares.

Each standard type states its definitions: the income concept, the equivalence scale and the poverty line. Without those, numbers from different models aren't comparable.

## 5. The PolicyEngine adapter

The adapter is a server that implements our spec and calls PolicyEngine's `/v2` API on the other side. To our clients, PolicyEngine UK (and US, …) appears as `policyengine-uk` and so on, just another model.

### 5.1 How their concepts map onto ours

| Ours | PolicyEngine `/v2` | Notes |
|---|---|---|
| `/models`, versions | tax-benefit models and versions | Version ids taken from theirs |
| datasets, regions | datasets, regions | Passed through |
| parameter catalogue | `/parameters` | Paths as theirs (`gov.hmrc.income_tax…`). `brackets[n].rate` and `brackets[n].threshold` are folded into `schedule` objects. Their `unit` values are mapped onto ours |
| pages (`generated`) | built from their parameter tree | One page per subtree at a chosen depth |
| pages (`curated`) | none | Hand-written YAML in the adapter repo, e.g. "UK income tax", "Universal Credit", mirroring ScotBen's pages where the concepts match |
| policies | `POST /policies` | Our paths are looked up to get their `parameter_id`s. Our content id is stored against their id. Schedules are split back into bracket leaves |
| assumptions | dynamics | Same shape on both sides |
| reports, runs | economy reports and runs | Their status words map onto ours (nearly the same) |
| progress | status only | `phase` is their status, and there are no thread entries |
| output catalogue | their fixed result object | **Each section of the result (`budget`, `decile`, `intra_decile`, `poverty`, `inequality`, …) becomes a catalogue item**, tagged with the matching `standard_type`. The adapter adds CSV and HTML forms |
| errors | `{status, message}` envelope | Mapped to problem details |

### 5.2 What the adapter stores

The adapter needs only a small store. SQLite is enough.

- **Our ids and their ids:** our policy, assumption and report ids against PolicyEngine's.
- **The parameter catalogue:**
  - It's cached for each PolicyEngine model version.
  - It's rebuilt when they release a new version.
  - The cache also holds the schedule folding.

### 5.3 Keeping up with PolicyEngine

- **Pin the adapter to the PolicyEngine API it was tested against.**
- **Contract tests** replay recorded PolicyEngine responses, which catches changes in their response shapes.
- **A nightly job** runs the same tests against their live API and opens an issue when something breaks.
- Their changes then cost one adapter release, not changes to every client.

### 5.4 Practical points to raise with PolicyEngine

- **Their terms of use and rate limits** for a third party calling their API on behalf of a public site.
  - We may need an API key, or a polite volume agreement.
  - This is worth raising early with the developers you know, as a courtesy rather than a request to change anything.
- **Whether they'd host the adapter themselves one day.** It's in their language, so the cost to them is low.

### 5.5 What the adapter doesn't do

- It doesn't **resell compute**: every report runs on PolicyEngine's servers.
- It doesn't **cache their results** beyond deduplicating reports.
- It doesn't **make PolicyEngine's clients talk to ScotBen.** That's the reverse adapter, which we've decided to leave until someone asks for it.

### 5.6 Language

I suggest Python, using FastAPI and httpx:

- PolicyEngine's ecosystem is Python, which helps if they ever take it over;
- it's a second implementation in a second language, which tests whether the spec is really language-neutral.

Julia would also work, and would mean one fewer language to maintain.

## 6. Decisions needed

1. **The name** of the spec project and repo.
   - `microsim-api` is a placeholder.
   - A neutral name may help if PolicyEngine or others are ever to adopt it.
2. **The response envelope:** plain objects with RFC 9457 errors (my recommendation), or keep PolicyEngine-style `{status, message, result}`?
3. **Licences:** CC-BY-4.0 for the spec and MIT for code is the usual pairing.
4. **The adapter's language:** Python (my recommendation) or Julia.
5. **The name for behavioural assumptions:** "assumptions", or PolicyEngine's "dynamics"?
6. **Spec version numbering.**
   - Should the first release be 1.0, to mark it as distinct from MicrosimAPI v1's routes?
   - Or should it be 0.x, until a second engine has implemented it?
   - I'd go with 0.x.

## 7. Order of work

1. **Create the spec repo** from `v2-draft/openapi.yaml`, restructured as above.
   - The first version holds the core only: models, catalogue, policies, reports, runs and the outputs catalogue.
   - Add the id test vectors and the lint workflow.
2. **Make the ScotBen server implement the core under a new prefix**, keeping the v1 routes.
   - Start with the smallest slice: catalogue, policies, reports and runs, plus one output item.
   - Write the conformance core tests alongside it.
3. **Add pages to the spec and to ScotBen**, generalised from `SimpleParams` and `UBIParams`. Move the basic income front end over.
4. **Build the adapter skeleton:** models, catalogue (with schedule folding) and generated pages, read-only to begin with.
5. **Complete the adapter:** policies, reports and the output catalogue, then the standard output types on both sides.
6. **Build a comparison page** in the front end: one reform, two engines, side by side. That's the demonstration to show PolicyEngine.

## 8. Mashups (later)

The spec deliberately leaves out linking models, e.g. a macro model's output feeding a microsimulation's input. Once two engines speak the same spec, linking can be added as reports whose inputs refer to another report's output items:

```json
{ "reform": "…", "inputs": [{ "from_report": "…", "item": "gdp_path", "to": "uprating.earnings" }] }
```

That's a design of its own, best done once there are two real engines to try it on.
