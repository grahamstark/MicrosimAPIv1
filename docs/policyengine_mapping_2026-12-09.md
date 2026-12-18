t# MicrosimAPIv1 and the PolicyEngine API: a mapping

Claude (Opus 5.5), 9 December 2026.

**Question:** could MicrosimAPI become a superset of PolicyEngine's API? Then a client written for PolicyEngine could drive ScotBen, and MicrosimAPI would add what PolicyEngine doesn't have.

**Sources:**
- PolicyEngine's public GitHub repositories, read at their latest commits (8 December 2026):
  - `PolicyEngine/policyengine-api`
  - `PolicyEngine/policyengine-household-api`
  - `PolicyEngine/policyengine-sim-api`
- This note describes their code, not their live service; no calls were made to their API.
- Their API is changing quickly (they're part-way through a v1 → v2 migration and moving simulations to a new service), so check the details with them.

## 1. What PolicyEngine has

There are three services.

| Service | What it is | Access |
|---|---|---|
| `policyengine-api` | The main back end behind their web app. **v1:** Flask routes. **v2:** a newer FastAPI resource API under `/v2`, with its own OpenAPI spec at `/v2/openapi.json`. | v1 and catalog reads are public; user-owned items need a bearer token |
| `policyengine-household-api` | A single `/{country}/calculate` endpoint for one household | The hosted service needs credentials. Also published as a Docker image you can run yourself |
| `policyengine-sim-api` | The internal economy simulation service: an entry point that routes requests to versioned simulation workers | Behind the main API; not something you'd call directly |

### v1 routes (Flask)

| Route | Purpose |
|---|---|
| `GET /{country}/metadata` | Parameter tree, variables, entities, economy options |
| `POST /{country}/policy` | Store a reform: `{"data": {"param.path": {"2025-01-01.2100-12-31": value}}}`. Returns `policy_id`; identical content (by hash) is reused |
| `GET /{country}/policy/{id}` | Fetch a stored policy |
| `POST /{country}/household`, `GET …/household/{id}` | Store and fetch a household |
| `POST /{country}/calculate`, `/calculate-full` | Calculate one household |
| `GET /{country}/economy/{policy_id}/over/{baseline_policy_id}?region=…&time_period=…` | Population impact. Returns `{status: "computing" \| "ok" \| "error", result, message}`; the client polls |
| `…/budget-window` | The same over several years |
| `POST/PATCH/GET /{country}/simulation`, `/{country}/report` | Stored simulations and report outputs |

### v2 resources (FastAPI)

| Resource | Meaning |
|---|---|
| `tax-benefit-models`, `tax-benefit-model-versions` | A model and its versions. Results record the exact package versions used |
| `parameters`, `parameter-values` | The parameter catalog. Each parameter has `path`, `label`, `unit`, `description` and `editable`; values have start and end dates |
| `policies` | Immutable content: `country_id`, `tax_benefit_model_id`, and a list of `{parameter_id, value, start_date, end_date}` |
| `dynamics` | Behavioural or model assumptions, in the same shape as a policy |
| `datasets`, `regions` | Region codes such as `uk`, `country/scotland`, `state/ca` |
| `simulations` | A policy plus a dynamic, a year and a region |
| `reports`, `reports/{id}/runs` | A baseline and a reform simulation. Kinds: `economy`, `household` and `budget_window`. A report can be run again on newer model versions, and each run records its versions |
| `households`, `household-calculations` | Stored households and their calculations |
| `users`, `user-policies`, `user-reports`, … | Saved items that belong to signed-in users |

**Statuses:**
- v1: `computing`, `ok`, `error`.
- v2 runs: `pending`, `running`, `succeeded`, `failed`.

**Validation (v2):**
- inputs are strict, with unknown fields refused;
- `NaN` and `Inf` are refused;
- there's a maximum number of parameter values per policy;
- errors map to proper HTTP status codes (400, 401, 404, 409, 422).

**Economy results:** a JSON document of numbers, in sections:
- `budget` and `detailed_budget`;
- `decile` and `intra_decile`;
- `wealth_decile` and `intra_wealth_decile`;
- `poverty`, `deep_poverty`, `poverty_by_gender` and `poverty_by_race`;
- `inequality`;
- `labor_supply_response`;
- `cliff_impact`;
- `constituency_impact`, `local_authority_impact` and `congressional_district_impact`.

## 2. How the two line up

| Concept | PolicyEngine | MicrosimAPIv1 now | Notes |
|---|---|---|---|
| Model and version | `tax-benefit-models`, `…-versions` (records exact package versions) | `models`, `model_editions` | An "edition" in MicrosimAPI is closer to a *UI configuration* than a model version. See section 4 |
| Parameter catalog | Individual parameters by path, with label, unit, description, editability and **dated** values | Parameter *pages*: hand-written Julia structs with tags for labels, units, min/max and precision | PolicyEngine is finer-grained; MicrosimAPI's pages are curated views. See section 3 |
| Reform | Immutable `policy` with an id; identical content is reused | Parameters stored against the user's current run; the parameter hash is used only as the cache key | Same idea, made explicit: the hash *is* a policy id |
| Behavioural assumptions | `dynamics` | ScotBen's SFC behavioural correction, currently on all the time | A natural match |
| Region and dataset | `regions`, `datasets` | Scotland only, FRS/HBAI | PolicyEngine UK already has `country/scotland` |
| Simulation | Policy + dynamic + year + region | Implicit in a run | |
| Comparison | `report`: baseline and reform simulations, with re-runnable `runs` | A run (the baseline is always the default system) | Reports make the baseline explicit, which MicrosimAPI should too |
| Job status | `computing/ok/error`, or `pending/running/succeeded/failed` | `E/L/Q/X/C/D/Z` codes, plus per-thread phase and progress in `run_state` | MicrosimAPI's progress reporting is richer, so keep it as an extension |
| Results | One JSON document of numbers, in sections | Named items, mostly rendered HTML and SVG, a JSON `headlines` item, and a zip with the PDF report | MicrosimAPI needs data outputs; its rendered items are extras |
| Household | Stored households, `calculate`, household reports | None in the API (ScotBen has example households and budget constraints) | Feasible to add |
| Identity | Signed-in users with bearer tokens; anonymous access to public reads | Anonymous temporary uid in the query string | |
| Spec | OpenAPI for v2 | Oxygen-generated OpenAPI at `/docs/schema` | |

## 3. What "superset" should mean

### Compatible with PolicyEngine

1. **The same resource shapes and run lifecycle.**
   - Store a policy and get an id; define simulations and reports; create a report and poll its status; read the result.
   - Use the same status words and the same HTTP error codes.
   - This is what lets a PolicyEngine client drive ScotBen. It's also the "runs as explicit resources" change the review recommended anyway, so it would be worth doing even without PolicyEngine.
2. **Parameters as a catalog with paths, labels, units and dated values.**
   - ScotBen's `TaxBenefitSystem` can be flattened generically into paths (e.g. `it.non_savings_rates[2]`, `uc.age_25_and_over`) by walking the structs.
   - Dates map onto ScotBen's financial years: a value applies to the system for the year that starts on 6 April.
3. **The economy result sections ScotBen can produce:** `budget`, `decile`, `intra_decile`, `poverty`, `deep_poverty` and `inequality`.
   - Same names, same layout.
   - Then PolicyEngine's front-end components could, in principle, show ScotBen results.

### MicrosimAPI's extensions

1. **Parameter pages:** curated, ordered groups of catalog parameters, with labels and validation rules (min/max, precision, linked arrays such as rates and bands). Each page is a view onto the catalog, and setting a page just produces ordinary parameter values.
2. **Output catalogue:** rendered items (HTML, SVG, Typst) and the PDF report bundle, listed by `/outputs` and fetched by name, *alongside* the data.
3. **Progress detail:** run phases and per-thread progress.
4. **Distributional extras PolicyEngine doesn't have:**
   - marginal effective tax rates (METRs) and how they change;
   - gain/lose tables by household type and tenure;
   - poverty transitions;
   - the SFC behavioural table.

### What not to try

- **Matching PolicyEngine's parameter names** (`gov.hmrc.income_tax…`) or using their UUIDs as parameter ids. Their ids belong to a particular catalog version. A model-neutral spec needs paths the model itself defines.
- **Signed-in users and saved items.** That's their product, not part of a model API.
- **Copying their code.** I believe it's AGPL. Implementing a compatible *interface* raises no licensing issue.

## 4. A draft of what MicrosimAPI v2 could look like

The routes below are PolicyEngine-compatible unless marked *(extension)*.

```
GET  /models                                          models available
GET  /models/{model}/versions                         versions, with package and data versions
GET  /models/{model}/versions/{v}/parameters          catalog: path, label, unit, description, values by date
GET  /models/{model}/versions/{v}/regions             e.g. country/scotland
GET  /models/{model}/versions/{v}/pages               (extension) curated parameter pages
GET  /models/{model}/versions/{v}/pages/{page}        (extension) page layout, validation rules, defaults
GET  /models/{model}/versions/{v}/outputs             (extension) catalogue of output items and formats

POST /policies        {model, parameter_values:[{path, value, start_date, end_date}]}  -> {id}
                      (an id derived from the content; resubmitting the same content returns it again)
POST /policies/from-page/{page}                       (extension) page values -> policy id
POST /dynamics        behavioural assumptions, e.g. SFC elasticities on or off
POST /reports         {kind:"economy", year, region, baseline:{policy_id, dynamic_id},
                       reform:{policy_id, dynamic_id}}  -> {id, status}
GET  /reports/{id}                                    {status, result (sections of numbers), runs}
GET  /reports/{id}/runs/{run}/progress                (extension) phases and per-thread progress
GET  /reports/{id}/outputs/{item}.{json|html|svg|typ} (extension) one output item
GET  /reports/{id}/bundle.zip                         (extension) the full report pack

POST /households, POST /household-calculations       later: ScotBen example households and budget constraints
```

**How the current system fits:**
- The existing Postgres queue, the runner and the cache keyed by parameter hash carry over almost unchanged. A report is a queued job, and the policy id is the hash.
- The current "edited run / displayed run" behaviour moves into the front end: the browser just remembers which report it's showing.
- Both of today's sims (the simple ScotBen page and the basic income page) become pages that produce policies.

**The baseline:** reports make the baseline explicit. The basic income site's opening "current system" view is then just the report "current law over current law", and pressing Run creates "default UBI over current law". That also removes the cache snag described in the review, where a run with unchanged defaults may show the current-system results again.

## 5. A pitch worth making

PolicyEngine UK already produces results for Scotland (`country/scotland`). ScotBen is a separate model of the same population: different code, Scottish-specific benefits, and the SFC behavioural correction.

If both served the same report format, a client could ask both engines the same question and show the answers side by side. That's a genuine mashup, it's useful for checking both models, and it gives PolicyEngine a reason to care.

## 6. Questions to put to PolicyEngine

1. Is `/v2` intended as a stable, public contract? If so, under what versioning policy?
2. Would they agree to a shared, model-neutral spec covering:
   - catalog and policies by path;
   - reports and runs;
   - the economy result sections;
   - an extension mechanism?
   The spec would be co-owned, with their API and MicrosimAPI as the first two implementations.
3. How do they want third-party engines identified in results? Their runs already record package versions, which is the right idea.
4. Would they host or link to a ScotBen engine for `country/scotland` reports?

## 7. Suggested first steps

1. Add a parameter catalog to MicrosimAPI: flatten ScotBen's `TaxBenefitSystem` into paths with labels and units.
   - This needs labels in ScotBen's parameter structs. Some may exist; the `StructUtils` tags approach could be extended.
2. Add `POST /policies` and `POST /reports` (economy kind) on top of the existing queue and cache, with status words matching PolicyEngine's. Keep the current routes working, so the two live sims don't break.
3. Produce the `budget`, `decile`, `poverty` and `inequality` sections as JSON from the MicroVisualisations table data.
4. Write the OpenAPI spec for this core plus the extensions, and take it to PolicyEngine.
