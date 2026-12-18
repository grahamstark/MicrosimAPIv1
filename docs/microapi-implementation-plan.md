# Plan: making MicrosimAPIv1 implement microapi 0.1

Claude (Opus 5.5), 18 December 2026. **A plan for discussion; no code has been written yet.**

The spec is at <https://github.com/grahamstark/microapi>. This plan turns this package into a
server for it, keeping as much of the existing code and style as possible.

## 1. The approach

* **Same package, same server, v1 left alone.**
  * The spec's routes all start with `/models/…`, and v1's start with `/info`, `/params`,
    `/run` or `/output`, so both sets can be served by the one Oxygen server.
  * The two current front ends carry on working unchanged until they're moved over.
* **New tables beside the old ones.**
  * The v2 tables go in a new `db/microapi-v2.sql`, in the same `microapi` database.
  * The v1 tables (`users`, `runs`, `run_params`, `run_results_cache`, …) aren't touched.
* **The same kind of runner.** The runner keeps v1's shape:
  * a queue in Postgres, taken from with `for update skip locked`;
  * several handler tasks, each catching errors per job and marking the run `failed`;
  * `watch_handlers` exiting the process if a handler dies.

  The existing runner service would start both v1 and v2 handlers.
* **New files in `src/`, named `v2-*.jl`, in the existing flat style.** Shared helpers are
  reused (`tvalidate`'s approach, `structname`, the logging, `execonn`).

## 2. New files

| File | What it does | About |
|---|---|---|
| `src/v2-ids.jl` | Canonical JSON (RFC 8785) and content ids (UUIDv5), checked against the spec's test vectors | 120 lines |
| `src/v2-problems.jl` | `problem(status, title; detail, errors)` responses, and a middleware that turns an uncaught exception into a logged 500 with a safe message | 60 |
| `src/v2-descriptions.jl` | **Generic**, for any Julia struct: <ul><li>making a description from the struct's fields and `@tags`;</li><li>turning values into JSON and back;</li><li>validating values against a description, collecting every error;</li><li>applying a page to a base struct</li></ul> | 350 |
| `src/v2-backend.jl` | The interface a model implements (section 3), so other Julia models can be served the same way | 80 |
| `src/v2-scotben.jl` | ScotBen's editions, subsystem tree, named base sets, curated pages and outputs | 300 |
| `src/v2-db.jl` | Queries for sets, runs, progress and outputs | 200 |
| `src/v2-routes.jl` | The Oxygen routes, one function per route in the spec | 300 |
| `src/v2-runner.jl` | Queue handlers for v2 runs | 120 |
| `db/microapi-v2.sql` | The new tables | 60 |
| `test/v2-*.jl` | Unit tests. The spec's conformance tests are also run against a local server | |

That's roughly 1,600 lines, compared with about 2,100 in the package now.

## 3. The model interface

These are plain Julia functions dispatching on an edition type, which a model defines:

```julia
abstract type MicroapiEdition end

edition_info( ed )                       # text, versions, scenario limits, capabilities
subsystem_tree( ed )                     # nodes: path, role, origin, Julia type, children
named_sets( ed, path )                   # e.g. "scotland-2026-27" => a TaxBenefitSystem
base_subsystem( ed )                     # the path whose sets are bases (section 5)
apply_page!( ed, sys, path, page )       # put a page's values into a base system
run_scenarios( ed, systems, settings; progress ) # returns the outputs
output_catalogue( ed )
```

ScotBen's `simple-2026a` and `basic-income-2026a` would each be a type implementing these.

## 4. ScotBen specifics

### Subsystems

* **Model subsystems** are generated from `TaxBenefitSystem`'s own sub-structs: `it`, `ni`,
  `uc`, `lmt` with its children (`lmt.premia`, …), `nmt_bens` with its children, and so on.
  Nothing is written by hand, and the structs stay as they are.
* **Curated pages:** `SimpleParams` and `UBIParams` remain, applied with the existing
  `map_simple_to_full!` functions.

### How Julia types map onto the spec's types

| Julia | Spec |
|---|---|
| `Bool` | `boolean` |
| `Int` | `integer` |
| `Real`, `Float64` | `number` |
| `String` | `string` |
| `Date` | `date` |
| an `@enum` | `enum` |
| `Vector{<:Real}`, e.g. `RateBands` | `array` of `number` |
| `Set{<:Enum}`, e.g. income definitions | `set` |
| `Dict{Symbol,<:Real}`, e.g. `band_d` | `map` |
| `Dict{<:Enum,<:Real}`, e.g. fuel types | `map` keyed by the enum |
| a nested struct | child `subsystem` |

**Fields of any other type** (e.g. the BRMA tables) are left out of the description and of the
values. When a page is applied, those fields keep the base system's values, so nothing is lost.

### Labels and limits

* `SimpleParams` and `UBIParams` take theirs from their `@tags`, as now.
* `STBParameters`' structs have no tags, so labels come from field names (`personal_allowance`
  becomes "Personal allowance"), with no limits. Adding `@tags` to ScotBen's structs later
  would improve this without any change to the API code.

### Periods, worked out automatically

* `weeklyise!` already knows which amounts are annual and which are monthly.
* The plan is to run it on a copy of the base system and compare each number before and
  after:
  * divided by 52.18 means `year`;
  * divided by 4.35 means `month`;
  * unchanged means no period is stated.
* This gives most descriptions their `period` without anyone writing it down. It needs
  checking against ScotBen, because some fields are scaled by other factors, e.g. the child
  benefit withdrawal rate.

### Named base sets

* These come from `get_default_system_for_fin_year(year; scotland, autoweekly=false)`:
  `scotland-2026-27`, `ruk-2026-27`, and the same for other years.
* They're served unconverted, i.e. without `weeklyise!`. The runner composes each scenario
  (base, then pages) and only then calls `weeklyise!`.

### Runs

* `do_one_run` already takes a vector of systems. MicroVisualisations builds its tables and
  charts for a pair of systems.
* **The first version therefore takes exactly two scenarios**, compared `first`: base and
  reform, as now.
* More scenarios, and `previous` (cumulative) comparison, need MicroVisualisations to build
  outputs for any pair. That's a later step.
* The base results are cached, as now. The cache is keyed by the base scenario's content, so
  a different base isn't served stale results.

### Settings and outputs

* **Settings:** none at first. The edition simply has no `settings` subsystem, which the spec
  allows. A small curated settings page (e.g. marginal rates on or off) can follow.
* **Outputs:** v1's `result_description` list, mapped to catalogue items, with thumbnails as
  `variants`. The outputs themselves are stored by run id instead of by parameter hash.

## 5. A gap in the spec: where base sets come from

The spec says a scenario's `base` is "a complete base set for the whole system", but sets belong
to subsystems, and the spec never says which subsystem's sets can be bases.

The proposal for microapi 0.2.0 is to add `scenarios.base_subsystem` to the edition:

```json
"scenarios": { "min": 2, "max": 2, "base_required": true, "base_subsystem": "TaxBenefitSystem" }
```

* **For ScotBen,** `TaxBenefitSystem` is a top-level node covering the whole system. Its named
  sets are the bases.
* **Clients** mostly refer to bases by name and never fetch their values.
* **The toy server** would gain the same field. The conformance tests would use it to find a
  base for the run test, which they currently skip when an edition needs one.

## 6. Order of work, with a check at the end of each stage

1. **Ids, errors and descriptions:** pure Julia, with no database.
   * **Check:** the Julia ids match all 7 spec vectors, and `IncomeTaxSys`, `SimpleParams` and
     `UBIParams` produce descriptions that pass the spec's schema.
2. **Read-only routes:** models, editions, the subsystem tree, descriptions and named sets.
   * **Check:** the conformance tests for those routes pass against a local server.
3. **Stored sets:** `POST …/sets`, `…/validate`, `…/changes`, and the new tables.
   * **Check:** the conformance tests for sets pass.
4. **Runs:** submitting, the runner, progress, outputs and the bundle.
   * **Check:** the full conformance suite passes with `--runs`, against real ScotBen runs.
5. **Front end:** a copy of the basic income page using the new routes. This is work in the
   front-end repository, done once the server side is settled.

Each stage would be a separate commit on a branch, so you can read and question one piece at a
time.

## 7. Decisions needed

1. **The spec change in section 5**, for base sets. I recommend it. The alternative is a
   ScotBen-only convention, which other implementations would have to guess.
2. **Two scenarios only, to begin with.** I recommend this, because MicroVisualisations only
   builds outputs for pairs. Opening up to more scenarios is a separate piece of work.
3. **Which branch.** I suggest a new branch, `microapi`, taken from `claude-dev`, so this work
   stays separate from fixes to v1.
4. **The ScotBen version.** The package builds against ScotBen's `master` from GitHub, per
   `Project.toml`. Should it build against the development copy in `~/julia/dev` instead,
   e.g. with `Pkg.develop` in a local environment?
