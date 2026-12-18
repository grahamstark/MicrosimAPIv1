# A reading guide to the microapi code

This guide covers the code on the `microapi` branch that implements the microapi spec (0.2.0)
in MicrosimAPIv1: about 2,000 lines in eight `src/v2-*.jl` files, plus tests. It says what
each file is for, the order to read them in, and how one request travels through them. It
also lists the parts that are more complicated than they need to be, and one known bug.

v1's code is unchanged, apart from a few lines that load and start the new code (end of
this guide). The v1 and microapi routes run side by side in the same Oxygen server. None of
v1's paths start with `/models`, so the two never collide.

## The idea in one paragraph

A **model** (ScotBen) has **editions** (`simple-2026a`, `basic-income-2026a`). An edition is a
tree of **subsystems** (pages): `it`, `ni`, `lmt.premia`, `SimpleParams`, and so on. Each
subsystem has a **description**, the spec's JSON form of its struct: labels, types, limits,
units and rules. A client sends a page's complete **values**. The server validates them,
stores them as an immutable **set**, and returns an id computed from the content. A **run**
names a base set and some page sets for each scenario. The runner rebuilds each scenario's
`TaxBenefitSystem` from those sets, runs ScotBen exactly as v1 does, and stores the outputs.

## Reading order

Read in this order. Each file uses only the ones before it.

| # | File | Lines | What it does | How much to read |
|---|------|------:|--------------|------------------|
| 1 | `v2-problems.jl` | 72 | Error responses | All of it: it's short, and every route uses it |
| 2 | `v2-backend.jl` | 185 | The edition registry and the structs everything shares | All of it: this is the core |
| 3 | `v2-routes.jl` | 273 | One handler per URL in the spec | Skim: most handlers are 5 lines |
| 4 | `v2-scotben.jl` | 403 | Everything ScotBen-specific | Carefully: this is the part you know best |
| 5 | `v2-runner.jl` | 186 | Checking run requests; the run queue | The queue part looks like v1's `scotben-runner.jl` |
| 6 | `v2-db.jl` | 146 | SQL for sets, runs, progress and outputs | Skim, with `db/microapi-v2.sql` beside it |
| 7 | `v2-descriptions.jl` | 583 | Structs to descriptions, JSON to structs, validation | As needed: the biggest and most general file |
| 8 | `v2-ids.jl` | 129 | Canonical JSON and content ids | Probably never: it's checked against the spec's test vectors |

### 1. `v2-problems.jl`: errors

* **`MicroapiProblem`** is an exception carrying an HTTP status, a title and an optional list
  of field errors.
* **Helpers** for the common ones: `not_found`, `bad_request`, `conflict`, and `invalid`
  (a 422 with field errors).
* **`microapi_guard`** wraps every route's body. A thrown `MicroapiProblem` becomes an
  `application/problem+json` response; anything else is logged and becomes a plain 500.
  It's needed because Oxygen catches handler errors itself, before any middleware sees them.

### 2. `v2-backend.jl`: the shared shapes

The whole design hangs on three structs.

* **`SubsystemNode`**: one page. It holds:
  * its path (`"lmt.premia"`);
  * its role (`system`, or `settings`);
  * its origin: `model` if it's one of ScotBen's own structs, `curated` if it's a hand-made
    page like `SimpleParams`;
  * its children;
  * `covers`: the model paths it sets, so that two overlapping pages can't go in one
    scenario;
  * its `description`.
* **`NamedSet`**: a set built in at start-up, such as `scotland-2026-27`. Named sets aren't
  stored in the database.
* **`MicroapiEdition`**: everything about one edition, including two functions:
  * `compose(base, pages)` builds a scenario's system object;
  * `run(run_id, scenarios, progress)` runs the model and returns the outputs.

  These two are the only places the generic code calls into ScotBen. Another model would
  supply its own.

Editions live in the `EDITIONS` dictionary, filled by `register_edition!` when the server
starts. The rest of the file turns these structs into the spec's JSON (`edition_json`,
`node_json`, …), finds sets by name or id (`find_named`), and checks that a scenario's pages
exist and don't overlap (`page_problems`).

### 3. `v2-routes.jl`: the URLs

Each `@get`/`@post` matches one path in the spec's `openapi.yaml`, in the same order. A typical
handler looks up the edition, and perhaps the node, then calls one function from another file
and returns `json_response(...)`. The handlers with real logic are:

* `POST …/sets`;
* `…/changes`, which uses `value_changes`;
* `GET …/outputs/{item}`.

### 4. `v2-scotben.jl`: ScotBen as a microapi model

Start at the bottom, with `register_scotben_editions!`. It builds both editions. For each one:

1. **Model nodes.** `add_model_nodes!` walks `DEFAULT_PARAMS` and makes a node for every
   sub-struct, recursively. A node's description comes from `describe_struct` (file 7).
2. **The base node.** A `TaxBenefitSystem` node covers the whole system. Its named sets are
   the bases. It's the edition's `base_subsystem`, the field added to the spec in 0.2.0.
3. **The curated node** (`SimpleParams` or `UBIParams`). `SIMPLE_MAPS_TO` and `UBI_MAPS_TO` say
   which model fields each curated field sets. They're used for the description and for
   `covers`; the real mapping is still your `map_simple_to_full!`.
4. **Named sets.** For each base from `scotben_bases()` (Scotland and rUK, 2025-26 and
   2026-27), it makes a named set for every node. Curated pages get theirs through your
   `map_full_to_simple` and `map_full_to_ubi`.

The supporting pieces:

* **`detect_periods`** works out which amounts are annual or monthly. It runs `weeklyise!` on
  a copy and looks for values that were divided by `WEEKS_PER_YEAR` or `WEEKS_PER_MONTH`.
* **The rules** (`SCOTBEN_MODEL_RULES`, `SCOTBEN_CURATED_RULES`) say, for example, that there's
  one fewer income tax threshold than rates. `keep_valid_rules` drops any rule that current
  law itself breaks (the empty property tax arrays). That's the warning printed at start-up.
* **`scotben_compose`** builds one scenario's system:
  1. take the base;
  2. apply the model pages with `apply_values!`;
  3. apply a curated page with `map_simple_to_full!`;
  4. `weeklyise!`.
* **`scotben_run`** is v1's `do_run`, with two changes: the base is the first scenario
  instead of always the default system, and the results are keyed `(item, format)`. Base
  results are cached, as in v1.
* **`scotben_outputs`** turns v1's `result_description` rows into the spec's output catalogue.

### 5. `v2-runner.jl`: runs

* **`resolve_run_request`** checks a `POST …/runs` body and reports every problem at once.
  It turns set names into ids and fills in defaults. The result is exactly what the run's
  id is computed from, so two identical requests get the same run.
* **`execute_v2_run`** is what a queue handler does with a claimed run:
  1. load each set's values;
  2. `compose` each scenario;
  3. call `run`;
  4. store the outputs that were asked for;
  5. mark the run succeeded.
* **`grab_v2_runs_from_queue`** and **`create_v2_queues`** are the same pattern as v1's
  runner: poll, claim with `skip locked`, catch and log failures.

### 6. `v2-db.jl`: SQL

One small function per statement, over four tables:

* `v2_param_sets`;
* `v2_runs`;
* `v2_run_progress`, which works like v1's `run_state`;
* `v2_outputs`.

JSON is stored as text, as in v1. Three details:

* **Timestamps** are formatted as ISO 8601 by Postgres (`RUN_COLUMNS`), which avoids adding a
  time zone package.
* **Nulls:** LibPQ sends Julia's `nothing` as the string "nothing", so SQL nulls are passed as
  `missing`.
* **Resubmitting** a failed or cancelled run puts it back in the queue (`create_v2_run!`).

### 7. `v2-descriptions.jl`: structs ⇄ the spec's JSON

This file is general: it knows nothing about ScotBen, and works on any `@tags` struct. Its
three jobs:

* **Describing:** `describe_struct` turns a struct and its `edit` tags into a description:
  * `spec_type` maps Julia types to the spec's types;
  * `parameter_item` describes one field;
  * `struct_items` groups consecutive fields that share the same `agroup`;
  * fields with no JSON form (e.g. `Vector{SomeStruct}`) are listed under `x-unsupported`
    and left alone.
* **Values:** `struct_values` turns a struct into JSON values; `apply_values!` writes them
  back, into the struct you give it.
* **Validation:** `validate_values` checks values against a description. It checks types,
  limits, lengths, unknown or missing keys, and the rules, and returns every error with its
  key. Rules are checked only when the fields themselves are valid.

### 8. `v2-ids.jl`: content ids

An id is `UUIDv5(namespace, kind + "\n" + canonical JSON of the content)`. Canonical JSON (RFC
8785) fixes key order and number formatting, so every implementation gets the same id. The
UUIDv5 is written out by hand because `UUIDs.uuid5` unescapes backslashes in its input.
`test/v2-ids-tests.jl` checks it against the spec's vectors.

## One request, end to end

What happens when the basic-income page asks for a run in which the basic rate is 22%.

1. **Store the page.** The client posts the complete `SimpleParams` values to
   `POST /models/scotben/editions/simple-2026a/subsystems/SimpleParams/sets`:
   * the handler (`v2-routes.jl`) calls `validate_values` against the node's description;
   * if anything is wrong, the client gets a 422 listing every bad field;
   * otherwise `set_id` computes the id and `store_v2_set!` inserts the set (201). If the same
     values were stored before, nothing is inserted and the answer is a 200 with the same id.
2. **Submit the run** to `POST …/runs`:

   ```json
   {"scenarios": [
       {"label": "Now", "base": "scotland-2026-27"},
       {"label": "22p", "base": "scotland-2026-27", "system": {"SimpleParams": "<id from 1>"}}]}
   ```

   * `resolve_run_request` checks it and swaps the names for ids;
   * `content_id("run", …)` gives the run's id;
   * `create_v2_run!` inserts a pending row;
   * the client gets 202 and the run's JSON.
3. **Claim it.** A runner handler (`grab_v2_runs_from_queue`) claims the run with
   `claim_next_v2_run`.
4. **Build and run.** `execute_v2_run` composes each scenario and calls `scotben_run`. That
   reports progress through `record_v2_progress!`, which works like v1's `update_progress`.
   Then it stores the outputs with `save_v2_outputs!`.
5. **Poll and fetch.** The client polls `GET …/runs/{id}` (`Retry-After: 2`) until the status
   is `succeeded`. Then it fetches `GET …/runs/{id}/outputs/deciles?format=svg`, or the
   bundle at `…/bundle.zip`.

## Changes to v1's files

* **`src/MicrosimAPIv1.jl` and `src/loadall.jl`:** include the eight files and define
  `initialise_microapi!()`. `doserve` and `testserve` call it before `serve`.
* **`bin/runner-listener.jl`:** also starts two microapi queue handlers.
* **`src/uses.jl`:** loads `Incomes` (ScotBen 0.2) or `STBIncomes` (0.1.7).
* **`test/runtests.jl`:** runs the three new test files.

## A bug fixed on 18 December

`scotben_compose` should use a named base's own Julia object, so that fields the API can't
represent (BRMA tables and others) come from the chosen base. It used to find that object
through an `IdDict` that kept one id per system object. A set's id includes its edition, so
the second edition registered overwrote the first one's ids. In `simple-2026a` the lookup
never matched, and the unrepresentable fields came from `DEFAULT_PARAMS`.

The base systems are now kept in `SCOTBEN_BASE_SYSTEMS`, a Dict keyed by set id, so each
edition's bases have their own entries.

## Candidates for simplification

These would make the code easier to follow:

1. **`initialise_microapi!` is defined twice,** in `MicrosimAPIv1.jl` and `loadall.jl`. That
   follows v1's pattern of loading the files two ways, but one definition in
   `v2-scotben.jl` would do.
2. **`v2-descriptions.jl` handles more types than ScotBen uses** (dates, Symbol-keyed maps,
   sets of enums). They're tested, but if you only ever describe ScotBen's structs, some of
   it could go.

## Tests

| File | Needs | Checks |
|------|-------|--------|
| `test/v2-ids-tests.jl` | nothing | ids against the spec's vectors; number and string formatting |
| `test/v2-descriptions-tests.jl` | nothing | descriptions, round trips and validation, on small test structs |
| `test/v2-routes-tests.jl` | the database | every kind of route, on a toy edition made from the same test structs |

The conformance suite in the microapi repo (`conformance/`) tests a running server from the
outside.

## Current state

* **Dev ScotBen (`claude-dev`, with `LocalPreferences.toml` pointing at the December data):**
  the model run works, but MicroVisualisations `claude-dev` then fails. Its
  `src/scotben/table-data.jl:195` still uses `pl_from_settings`, which ScotBen `a7acfae8`
  replaced with `pl_pre_computed` and `pl_from_official`.
* **Released ScotBen 0.1.7:** the full conformance suite passes, including a real run.
