# MicrosimAPI v2: a draft PolicyEngine-compatible API

Claude (Opus 5.5), 15 December 2026. **Draft for discussion; nothing is implemented.**

The spec is in [`openapi.yaml`](openapi.yaml) (OpenAPI 3.1). It follows on from [`../policyengine_mapping_2026-12-09.md`](../policyengine_mapping_2026-12-09.md). To browse it, paste it into <https://editor.swagger.io>, or run `npx @redocly/cli preview-docs openapi.yaml`.

The PolicyEngine side was checked against `PolicyEngine/policyengine-api` (`policyengine_api/fastapi_routes/v2` and `services/v2`) as of 15 December 2026.

## What it is

There are two layers.

1. **The core** copies PolicyEngine's `/v2` routes, bodies, envelopes, status words and error codes:
   - `/countries`, `/tax-benefit-models`, `/tax-benefit-model-versions`, `/parameters`, `/regions`;
   - `POST/GET /policies`, `POST/GET /dynamics`;
   - `POST/GET /reports`, `GET/POST /reports/{id}/runs`;
   - the economy result object, field for field.

   A client written for PolicyEngine should be able to point at a ScotBen server with `country_id=uk` and `region_code=country/scotland`, create a policy and an economy report, poll it, and read `budget`, `decile`, `poverty` and the rest.
2. **Extensions** (tagged `Extension`) are MicrosimAPI's own, each on its own path:
   - **`/pages`:** curated parameter forms. These are v1's `SimpleParams` and `UBIParams`, generalised. `POST /pages/{page}/policies` turns a filled-in form into an ordinary policy.
   - **`/outputs`:** the output catalogue, v1's `result_description`.
   - **`/reports/{id}/runs/{run}/progress`:** per-thread progress, v1's `run_state`.
   - **`/reports/{id}/runs/{run}/outputs/{item}.{format}`:** rendered tables and charts, as now.
   - **`/reports/{id}/runs/{run}/bundle.zip`:** v1's `phunpack`.

## Main decisions

- **Extensions never add fields to core objects.** PolicyEngine's response models set `extra="forbid"`, so a strict client could reject a ScotBen result that had extra fields. Anything extra goes on another path.
- **Parameters can be named by path as well as by UUID.** A parameter value may give `parameter_name` (e.g. `uc.taper`) instead of PolicyEngine's `parameter_id`. A parameter's UUID is a UUIDv5 of the model and the path, so it's stable without a lookup table.
- **Policy ids are UUIDv5s of the policy's canonical content.**
  - This is v1's parameter hash, in UUID form, so it fits PolicyEngine's id fields.
  - Identical content gets the same id on any server, which helps mashups: two engines can agree they were given the same policy.
- **Reports replace v1's "edited run" and "displayed run".**
  - Which report is on screen is the browser's business.
  - The results cache becomes report deduplication: posting the same definition returns the existing report.
  - The cache key includes the model version, which fixes the stale-cache bug in v1.
- **The basic income site's opening view becomes "current law over current law".** Pressing Run creates "default UBI over current law". That removes the cache snag in the review, where pressing Run with the defaults may show the no-UBI results again.
- **Run statuses map from v1's codes:**

  | v1 code | v2 status |
  |---|---|
  | `Q` | `pending` |
  | `L`, `X` | `running` |
  | `C`, `D` | `succeeded` |
  | `Z` | `failed` |

  `E` (editing) goes away. `error_message` is short and safe to show; the stack trace stays in the log, as the runner already does.
- **`429 Too Many Requests` with `Retry-After` is added** for queue limits, which deals with the resource-exhaustion risk in the review. It isn't in PolicyEngine's spec, but any HTTP client handles it.
- **Identity is left out for now.**
  - Reports are shared and content-addressed, so there's no per-user state to protect.
  - That removes the uid in the query string altogether.
  - Rate limits would go by IP, or by an API key if one is added later.

## How it maps onto the current code

| v2 | Comes from |
|---|---|
| `/parameters` | New: walk `TaxBenefitSystem` to produce paths. Labels and units need adding to ScotBen's parameter structs, or a side table |
| `/pages`, `/pages/{p}` | `struct_to_labels` and the `@tags` on `SimpleParams` and `UBIParams` (label, min, max, unit, prec, agroup) |
| `POST /pages/{p}/policies` | `tvalidate` plus `map_simple_to_full!` and its UBI twin, then a diff of the result against current law, giving the parameter values |
| `POST /reports` | Today's queue insert in `/run/submit`; `runs` gains `report_id` and `model_version` |
| Runner | Unchanged in outline: `grab_runs_from_queue` and `execute_run`. It applies the reform policy to `DEFAULT_PARAMS` rather than the page structs |
| `result` | New: build `budget`, `decile`, `intra_decile`, `inequality` and `poverty` from MicroVisualisations' table data |
| Extensions' outputs | Today's `output` table, unchanged |

The v1 routes can stay up beside `/v2` until the two front ends have moved over.

## Things to check or decide

1. **Weekly, monthly and annual amounts.**
   - ScotBen stores parameters in mixed periods and turns them into weekly amounts internally (`weeklyise!`). PolicyEngine's parameters are mostly annual.
   - The draft adds a `period` field to the catalog as an extension. Values are in the period the parameter is stored in.
   - The alternative is to convert everything to annual at the API boundary, which is friendlier for comparisons with PolicyEngine but means rounding round trips.
2. **`poverty_by_gender`** is required, not nullable, in PolicyEngine's result. ScotBen can compute it, but it needs adding to the outputs.
3. **The `intra_decile` category names** have to match PolicyEngine's exactly. I believe they are "Gain more than 5%" … "Lose more than 5%", but I haven't checked this in their code.
4. **Poverty line:** before or after housing costs, and which median.
   - PolicyEngine UK's choice should be confirmed.
   - Scotland's statutory targets use after housing costs (AHC), so the extension outputs should keep both.
5. **`policyengine_version` in runs** is required by their schema. The draft fills it with the engine's API version. Agree a neutral name with PolicyEngine, e.g. `engine_version`.
6. **The UUIDv5 namespace and the canonical JSON rules** must be written down exactly, or two servers will compute different ids.
7. **Their parameter tree:** PolicyEngine's client builds its parameter browser from `/parameters/children` and `/model-catalog`. Those aren't in this draft. Add them only if their front end turns out to need them.
8. **Household reports** (`kind: household`) are left out. ScotBen's example households and budget constraints would fit there later.

## Suggested next step

Implement the smallest useful slice behind `/v2`, leaving v1 alone:

- `POST /policies` (by path only);
- `POST /reports` and `GET /reports/{id}`;
- the `budget` and `decile` sections.

Then point a copy of the basic income page at it. That shows whether the shapes work before anything is taken to PolicyEngine.
