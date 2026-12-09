# MicrosimAPIv1: critical review

Claude (Opus 5.5), 9 December 2026.

This review covers:
- the API (`src/`, `db/`, `bin/`, `etc/`);
- the Jekyll front end (`~/VirtualWorlds/vwebsites/models`);
- a few read-only requests to the live site (response headers, and which endpoints answer).

No active security testing was done.

**Summary:** the core idea is sound and parts of it are good. The code has real bugs, one of which affected results shown to users (fixed on `claude-dev`; see the end of this note). The largest security risk is that anyone can use up the server's resources, not that anyone can steal or change data.

## 1. Mistakes in the code

### Wrong results shown to users, and validation (fixed on `claude-dev`)

- **Universal Credit single allowance scaled twice** (`map_simple_to_full!` in `src/scotben-functions.jl`).
  - `age_25_and_over` was set to the user's value, then multiplied again by the new/old ratio. Any change to it ended up as roughly new² ÷ old.
  - The same block also scaled `minimum_income_floor_hours` (an hours figure) by the ratio of money amounts.
- **UBI tax and NI rates never validated.**
  - Those fields in `UBIParams` were tagged `group=` instead of `agroup=`, so `tvalidate` treated the vectors as non-numbers and skipped them.
  - The parameter description table also labelled them wrongly.
  - The group name `"Scottish Income Tax "` had a trailing space and didn't match the thresholds' group.

### Default basic income display: intended, but check the cache

- **This is deliberate, not a bug.** The basic income site first shows the current system (no UBI). Pressing Run switches to the default UBI, showing how expensive a bare-bones UBI would be.
  - The cached default run uses `DEFAULT_WEEKLY_PARAMS` (`ubi.abolished = true`).
  - The default UBI page has `abolished=false`.
- **A likely snag:** the no-UBI output is cached under the hash of the default UBI page.
  - A user who presses Run without changing anything has the same parameter hash.
  - So `/run/submit` would find the output already cached and show the no-UBI results again, not the default UBI.
  - Worth checking on the live site.
  - If it happens, one fix is to store the initial display separately from the results cache, so the cache only holds outputs that match their parameters.
- **The front end should explain this** ("these are the current system's figures; press Run to see the default basic income").

### Bugs still present

- **`get_user` mixes up fields** (`src/db-functions-and-consts.jl`). `rs_to_user` passes `description` and `password` in the wrong order. Nothing reads those fields yet.
- **"Latest run" returns the oldest.** `retrieve_latest_run` has `order by last_change limit 1` with no `desc`. The `@assert l in 0:1` after it can never fail.
- **`get_queue_counts` can't run.** It calls `execute(sql)` without a database connection. Nothing calls it yet.
- **One malformed run kills a runner thread for good.**
  - Nothing catches errors in `grab_runs_from_queue`. If `do_run` throws:
    - the run stays in state `X`;
    - the user's progress bar spins forever;
    - the handler task is gone, and the live server only has 2.
  - Mismatched rate and band lengths would do it, as would very long vectors. Validation checks only min and max: not lengths, and not that bands increase.
  - This isn't "the whole program dies" either. The process carries on with fewer handlers and gives no signal.
  - Suggested fix: treat the job as the unit of failure.
    - Record the error and stack trace against the run (status `Z` already exists), show it to the user, and log it.
    - Or let the process die and have systemd restart it, but then poisoned jobs need clearing first.
- **The parameter page used for a run depends on Dict order.** `collect(values(run.params))[1]` (existing FIXME).
- **State changes aren't atomic.**
  - Every statement opens its own connection, and there are no transactions.
  - So a crash part-way through `set_run_to_displayed!` (two updates) or the run creation in `get_run` leaves the database inconsistent.
  - The in-process `qlock` doesn't stop two processes taking the same job. `SELECT … FOR UPDATE SKIP LOCKED` in a single transaction is the standard fix.
- **Stale cached results after model changes.** The cache key is model, edition and a hash of the parameters, with no model or data version. After a ScotBen update the cache serves old results until it's cleared.
- **The base results are computed lazily without a lock.** `get_scotben_base_results` uses an untyped global that both handlers can fill at the same time on a cold start.
- **`/run/submit` uses `ss`, which is undefined when `subsys` is `nothing`.** The route always supplies `subsys`, so the `Union{Nothing,…}` has no effect.
- **`load_params!` calls `eval(Symbol(r.subsys))` on text read from the database.** A foreign key limits what that text can be, but a `Dict{String,Type}` registry would be safer and clearer.
- **Units typo:** `SimpleParams.nibands` has unit `"£a pw"`.

### Front end

- **`getSomething` (`_includes/js/utils.js`):**
  - The input-field fallback assigns to a global `uid` rather than `thing`, so the value is thrown away.
  - Then `localStorage.setItem(key, null)` stores the string `"null"`, which is truthy, so it is later sent as a uid.
- **The headlines JSON is encoded twice:** the server stores a JSON string, and `Oxygen.json` encodes it again. Hence `JSON.parse(data)` in `drawHeadlines`.
- **`submitRun` sends the parameters twice,** once through `submitParams` and again through `run/submit`.

## 2. How bad is the design?

The core idea isn't bad.

### What works

- Parameters come in self-describing pages (labels, units, min/max, precision) rather than one endpoint per field.
- Outputs come as a catalogue of named items.
- The results cache is shared across users and keyed by a hash of the parameters, so everyone who runs the defaults gets an instant answer.
- Runs are submitted, queued and monitored asynchronously.
- The web server and the model runner are separate processes, linked by a queue in Postgres.
  - This is a good choice for supporting many languages: a worker in Python or R could poll the same tables.

### What blocks the "generic, mashup" goal

1. **Runs are implicit, tied to the user's session.**
   - The API works on "the user's currently edited run" and "the displayed run", using the E/Q/L/X/C/D state machine.
   - A mashup needs runs as explicit resources: `POST /runs` with parameters returns an id, then `GET /runs/{id}` and `GET /runs/{id}/outputs/{item}`.
   - A macro model can't easily drive "whatever this uid is editing". Two browser tabs already step on each other.
2. **Outputs are rendered HTML and SVG.** That's fine for your own pages, but a macro model needs numbers.
   - Make data the main output (JSON, CSV or Arrow), with rendered views as optional extra formats.
   - The MicroVisualisations split (table and chart data types separate from rendering) is the natural basis.
3. **The model isn't actually pluggable yet.**
   - The API module imports ScotBen and defines the ScotBen parameter structs.
   - Parameter pages are named after Julia types; `DEFAULT_USER_ID` and ScotBen defaults are built in.
   - The contract between the API and a model should be language-neutral:
     - parameter pages described in JSON Schema (the `StructUtils` tags map almost one-to-one);
     - a run takes parameters and returns a bundle of outputs;
     - progress is reported by writing to `run_state`.
4. **HTTP conventions aren't followed.**
   - GETs have side effects: `/params/initialise` changes state, and any GET with a missing or unknown uid creates a user and a run.
   - Errors come back as `200 {msg:"no_run"}` or as raw 500s, with no consistent error format and no status codes to rely on.
5. **Smaller points:**
   - one-character status codes;
   - a fresh database connection per query, which is slow;
   - no API versioning beyond the "v1" in the package name.

## 3. Prior art

### Most similar

- **PolicyEngine API** (Python/Flask, open source). This is the closest match.
  - Reforms are stored as JSON parameter sets and get an id.
  - Population-wide impact is requested asynchronously and polled.
  - Results are cached by reform and baseline.
  - They've hit most of the same problems.
- **OpenFisca web API.** Its `/parameters`, `/variables`, `/calculate` and `/trace` endpoints are generic across country packages. It's mostly synchronous calculations for a single household, but it's a good model of self-describing metadata.
- **Compute Studio and ParamTools** (Policy Simulation Library). They wrap any model (Tax-Calculator, OG-USA) as a web app.
  - Inputs are described by a JSON parameter spec with validators and labels, very like the tags here.
  - Runs are asynchronous.
  - Outputs come as bundles of renderable items plus downloadable data.
  - Conceptually almost identical. Compute Studio itself is believed to be dormant; check before relying on it.

### For model-to-model mashups

- **Basic Model Interface (CSDMS).** A language-neutral standard (initialize / update / get_value / set_value) for coupling models, from the earth-science community.
- **OGC API – Processes.** A published standard for "list processes, describe inputs and outputs, submit a job, poll it, fetch the results". Even if it isn't adopted, borrowing its vocabulary would make the API feel familiar.
- **The literature on linking micro and macro models.** The mashup idea would sit here.

## 4. Security

### Done well

- Every SQL statement seen is parameterised; no injection was found.
- Postgres is reached over a Unix socket.
- The services run as a non-root user, with `PrivateTmp`.
- The site uses HTTPS. The live front-end site sends HSTS, CSP, `X-Frame-Options` and `nosniff` headers.
- Parameters are parsed as typed JSON, so text can't currently get into the generated HTML.

### Problems, most serious first

1. **Anyone can use up the server's resources.**
   - Any request without a valid uid creates a user row, a run row, a temp directory and copied parameters.
   - `clear_expired_temp_users` is only called from tests, so those rows are never cleaned up.
   - There's no limit on queued runs per user or overall. Each run costs minutes of CPU, and changing one parameter by 0.01 avoids the cache.
   - Combined with the runner-crash bug above, a handful of bad requests can stop the live model.
   - Fixes:
     - rate limiting at Apache;
     - caps on queue size and vector lengths;
     - a scheduled job to clear expired users;
     - creating users only on an explicit POST.
2. **Oxygen's metrics page is public.**
   - `/docs` and `/docs/schema` are public deliberately: they're the OpenAPI documentation that Oxygen generates from the docstrings.
   - `/docs/metrics` is different. It's Oxygen's monitoring dashboard: request counts, timings and recent request history, which may include uids.
   - Consider turning just that off (`serve(...; metrics=false)` in recent Oxygen versions) or blocking it in Apache.
3. **The uid is the only credential.**
   - It travels in the query string, so it ends up in Apache logs.
   - It's generated with Julia's default random generator, which isn't cryptographically secure.
   - The impact is low: all an attacker gets is someone's simulation parameters.
   - Better: a random token (for example a UUIDv4 from `RandomDevice`) sent in a header.
4. **The front end trusts the API's HTML completely** (it sets `innerHTML` directly).
   - The live CSP allows `'unsafe-inline'` and `'unsafe-eval'` scripts, which removes most of the protection CSP would give.
   - Acceptable while you control both ends; not once a mashup pulls output from someone else's API.
5. **The Apache configs in the repo don't match the live server** (the live server uses port 8444 and different headers), so the repo doesn't record what is actually deployed.

For a proper penetration test, use a staging copy rather than the live site.

## 5. Documentation

Split the documentation into four parts, along the lines of the Diátaxis framework, rather than writing one paper:

1. **Reference: an OpenAPI spec.**
   - Oxygen already generates one at `/docs/schema`, and SwaggerMarkdown is already in use.
   - Fill in the `@swagger` blocks, which are mostly TODOs now.
   - Treat the spec as the contract that a second model, or a mashup client, must meet.
2. **Concepts: a short guide to the model.**
   - Cover runs, parameter pages, output items, queue states and caching.
   - `docs/model-flow.md` is the start of this.
   - A state diagram of the E/Q/L/X/C/D states would help a lot.
3. **Tutorials:** "drive a model from curl" and "a minimal page in about 50 lines of JS". For a mashup audience this matters most.
4. **The paper, later.**
   - Once a second model (or a toy model in Python) implements the API, there's a real result to report.
   - It would suit the International Journal of Microsimulation.
   - The Typst draft's sections (online models, flow, features, problems) work as an outline.

Parts 1–3 could live on the existing Jekyll site.

## Suggested order of work

1. ~~UC double scaling; UBI validation tags~~ (done on `claude-dev`). Check the default-UBI cache snag above.
2. Catch errors per job and mark the run `Z`.
3. Validate vector lengths and band ordering.
4. Consider hiding `/docs/metrics` (the generated OpenAPI docs at `/docs` stay public).
5. Stop GETs creating users; clear expired users on a schedule.
6. Add `desc` to `retrieve_latest_run`; fix the field order in `get_user`.
7. The bigger design change: runs as explicit resources, with data outputs.

## Fixes made on `claude-dev`

**`src/scotben-functions.jl`:**
- The UC single allowance is no longer scaled a second time.
- `minimum_income_floor_hours` is no longer scaled.
- The `UBIParams` rate fields are tagged `agroup=` so they're validated, and the group names match.

These were checked by mapping changed parameters and validating out-of-range UBI rates; 6 checks pass.

**Deployment note:** delete any `run_results_cache` rows from runs that changed the UC single allowance, because the double-scaling bug affected them.
