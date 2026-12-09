# Claude Code session: MicroVisualisations restructure, METR charts, and a MicrosimAPIv1 review, 8–9 December 2026

This is a record of a Claude Code session between Graham Stark and Claude (Opus 5.5). It follows on from `MicroVisualisations.jl/docs/claude_session_2026-12-08.md`, which ends with the first round of MicroVisualisations fixes (committed to `main` as `74f095e`).

The user's messages are quoted exactly. Claude's replies are condensed, and tool output is left out except where it matters. Messages that were only automatic background-task notifications are left out.

Repositories:

* MicroVisualisations.jl (MV), branch `claude-dev`: `~/julia/vw/MicroVisualisations.jl`
* MicrosimAPIv1, branch `claude-dev`: `~/julia/vw/MicrosimAPIv1`
* Front end (Jekyll): `~/VirtualWorlds/vwebsites/models`; built site in `/var/www/models/`; live at `https://sims.virtual-worlds.scot:8444/`
* ScottishTaxBenefitModel (ScotBen), read only: `~/julia/dev/ScottishTaxBenefitModel`

Standing rule from earlier sessions, which shaped several decisions: "I definitely don't want any failure to be dealt with by a return code: it's just too easy to ignore problms that way. The whole user's program must die!"

---

## Part 1: MicroVisualisations

### 1. Missing inputs, and less dependence on ScotBen

> **User:** Thank you for working on MicroVisualisations. I know you mentioned this, but I see what you mean now about the table output routine failing if some of the tables in the function's inputs don't exist. Maybe we should have another iteration at this, adding in this and also your suggestions for minimising the dependencies on ScotBen?

**Claude** restructured the package into two layers.

* **A generic layer, `MicroVisualisations.Generic`, with no ScotBen imports.** A test checks this.
  * **Tables:** typed table data (`ComparisonTable`, `GainLoseTable`, `TransitionTable`, `LabelledTable`, `BudgetConstraintTable`, …), each with `render(t, MV_HTML())` and `render(t, MV_TYPST())`.
  * **Charts:** typed chart data (`HistogramChart`, `DensityChart`, `BarChart`, `LorenzChart`, `BudgetConstraintChart`, …), drawn with `render(ChartGrid)`, which returns a Makie figure.
  * **Reports:** `write_report` dumps the tables and charts, compiles the Typst report and zips the lot.
* **A ScotBen adapter, which wraps a run as `RunOutput(settings, results, summary, systems)`.**
  * Each table and graph is registered as an `ItemSpec(description, needs, build)`. `needs` lists what the item requires: `:results`, `:metrs`, `:sfc` or `:systems`.
  * The requirements are checked against the data, not the settings.
  * With no list of items requested, everything available is produced, and items whose inputs are missing are left out.
  * Asking explicitly for an item that can't be made throws an `ArgumentError` saying what's missing, in line with the no-return-codes rule.
* **The Typst template** reads a generated `available.typ` and wraps each section in `#if has(...)`, so missing items drop out of the PDF.
* **The API's entry points kept their signatures:** `construct_tables`, `construct_images`, `phunpackify`, `format_headline_numbers` and `fig_to_svg_string`.

A side effect: `drop_zero_rows` now keeps the "up is good" flags lined up with the rows, which fixes the old misaligned colours in the costs table.

> **User:** Thank you. We seem to be having network errors on this laptop, sorry

The full test suite passed after one fix to a test comparison (a `setdiff` result needed `collect`).

### 2. Notes, branch, push

> **User:** could you write these notes into the package docs/ directory, please?

**Claude** wrote `docs/structure.md` (an architecture guide) and `docs/claude_restructure_2026-12-08.md` (session notes).

> **User:** Thanks. On committing, could we make a new branch claude-dev and commit to that, please? This is quite a big change and it would be useful to do some compares with the original before going all-in.

> **User:** push the claude-dev branch please

Done.

### 3. The mean METR, as an exercise

> **User:** Looks excellent, except the mean marginal rate is 100x too big. Can you talk me through where that might be? Let me change it as an exercise

**Claude** explained where to look without changing anything.

* ScotBen stores METRs as percentages.
* Near cliff edges some METRs are close to infinite, and ScotBen leaves out |METR| ≥ 200 from its own means.
* The new chart code's reference line took a plain weighted mean that included those values.

> **User:** I just used the mean and median MR from ScotBen. Looks fine. Thanks: changing something in the new version is a good exercise from me.

> **User:** for me, even

**Claude** noticed that the median line was also set from `.mean`.

> **User:** Oops fixed that, By all means add a test.

> **User:** commit and push the test when it passes

**Claude** added a test that the chart reference lines match ScotBen's summary figures, then committed and pushed it once it passed.

### 4. A better METR presentation

> **User:** The metrs table was largely replaced by the complicated metrs transitions table.

> **User:** The transitions table is hard to read even for me, and I wrote it. I'm open for suggestions for a better approach or a better presentation.

**Claude** suggested two charts:

1. A histogram of each person's *change* in METR, centred on zero and coloured by direction, with "higher", "about the same" and "lower" counts.
2. Mean METRs before and after by income decile, as grouped bars.

It also noted a ScotBen bug: `METR_TABLE_BREAKS` is in descending order, which breaks `fit(Histogram)`, so the METR table's bands are all zero. Graham's code wasn't changed.

> **User:** Could you mock up the charts please?

**Claude** made the mock-ups from a fresh dummy run. The first version hid the "about the same" people inside a red bar, so the bins were re-centred on zero (−51:2:51) and given labelled ticks.

> **User:** I like both of those graphs. Could you add them please?

**Claude** added:

* in the generic layer:
  * a `GroupedBarChart` type and its Makie drawing;
  * an optional `xticks` setting on `HistogramChart`;
* in the ScotBen adapter:
  * `paired_metrs`, which pairs each person's METRs before and after, leaving out cliff-edge values as ScotBen does;
  * `metrs_change_chart` and `metrs_by_decile_chart`, registered as the `metrs_change` and `metrs_by_decile` graphs;
* the template entries and tests.

All 177 checks passed, and the two charts appear in the PDF as figures 3 and 4.

> **User:** please push

Committed and pushed as `0be6516`.

> **User:** Now we have the graphs I'm ok with my big metrs table, thanks. Delete the old test files please. With that, I think we're done here for now.

**Claude** removed `test/generation-functions.jl`, `test/output-tests-2.jl` and `test/typst-tests.jl`, after checking that nothing loaded them.

> **User:** commit and push please

Pushed as `46b8bd9`.

---

## Part 2: MicrosimAPIv1

### 5. The review request

> **User:** The next thing I'd like you to critically review is `vw/MicrosimAPIv1/`.
>
> It's an attempt at building a general-purpose API for microsimulation models.
>
> The basic idea is that, instead of the api specifying every single field that can be changed or read, it returns bundles of information on sets of things, for example pages of parameters
> or the list of outputs from MicroVisualisations, as well as methods to run and monitor models.
>
> The current implementation is built in Julia and tied to ScottishTaxBenefit model, but the intention is for the API eventually to be usable by many different models and languages. I'm particularly interested i building 'mashup' sites with e.g. micro- and macro- economic models talking to each other. This implementation uses Postgres as a back-end; the schema is in `db`.
>
> `docs/microsimapi-v1.typ` is as far as I've got with documenting.
>
> There are three file locations and one website to look at:
>
>     MicrosimAPIv1/ - this is the API implementation
>
>     ~/VirtualWorlds/vwebsites/models - front end code built with Jekyll that uses the API to build two simple oneline simulations
>
>     /var/www/models/ - the frontend files built with Jekyll
>
>     https://sims.virtual-worlds.scot:8444/ - is the live versions of the online sims.
>
> Questions for you include:
>
> 1. where are mistakes in the code?
> 2. how bad is the design?
> 3. is there prior art?
> 4. is the site as implemented reasonably secure from hackers?
> 5. what's the best approach do documenting (the typst thing was an abortive attempt at a paper).

> **User:** sorry, I didn't intend an interruption

**Claude** read the API source, the schema, the systemd and Apache configs, and the front-end JavaScript. On the live site it made only read-only requests, to look at headers and see which endpoints answer. The full review is in `docs/claude_review_2026-12-09.md`; in brief:

* **Bugs:**
  * the UC single allowance was scaled twice (new² ÷ old);
  * the UBI tax and NI rates were never validated (`group=` instead of `agroup=`);
  * `get_user` passes fields in the wrong order;
  * `retrieve_latest_run` returns the oldest run;
  * `get_queue_counts` can't run;
  * a failing run killed its runner thread for good;
  * state changes aren't atomic;
  * the cache key has no model version;
  * there were also some front-end bugs.
* **Design:**
  * The core idea is sound: self-describing parameter pages, a catalogue of outputs, a shared cache keyed by parameter hash, and a runner separated from the web server by a Postgres queue.
  * What blocks the generic, mashup goal:
    * runs are implicit, tied to the user's session;
    * outputs are rendered HTML and SVG rather than data;
    * ScotBen is built into the API;
    * GETs have side effects, and errors aren't consistent.
* **Prior art:** PolicyEngine's API (the closest match), OpenFisca's web API, Compute Studio and ParamTools, CSDMS's Basic Model Interface, and OGC API – Processes.
* **Security:**
  * SQL is parameterised throughout.
  * The main risk is anyone using up the server's resources: anonymous users and runs are created freely, and the queue has no limits.
  * The uid in the query string is the only credential.
  * The front end trusts the API's HTML, and the CSP allows unsafe inline scripts.
* **Documentation:** an OpenAPI reference, a concepts guide, tutorials, and a paper later, once a second model implements the API.

### 6. UC and UBI fixes

> **User:** fix the UC and UBI bugs on a claude-dev branch

**Claude** fixed, in `src/scotben-functions.jl`:

* the UC double scaling;
* `minimum_income_floor_hours`, which is hours not money, being scaled with the money amounts;
* the UBI validation tags.

It also changed the default UBI run to be computed from the saved simplified parameters, believing the cached no-UBI default was a bug. Checks against the loaded package passed.

> **User:** **Default basic income run cached under the wrong settings** is not an error (though not intuitive either). I want the front-end to show the *actual* state of affairs initially, and then switch to a default basic income when the user presses run. This shows how expensive a bare-bones UBI would be. It could be better explained in the front-end though.

**Claude** reverted the default-run change and corrected the review. It flagged a likely snag, not yet confirmed:

* The no-UBI output is cached under the hash of the default UBI page.
* So pressing Run without changing anything may find the cache and show the current system again, instead of the default UBI.

### 7. Oxygen's docs pages

> **User:** exposing https://microapi.virtual-worlds.scot:8444/docs/ is deliberate - it's just the docstrings from the API exported into Open API - Oxygen does this automatically. Likewise docs/schema

**Claude** corrected the review. It noted that `/docs/metrics` is different: it's Oxygen's monitoring dashboard, which shows request history that may include uids.

> **User:** Good point: I'll work out how to block 'metrics'

**Claude** suggested an Apache rule placed before the proxy rule: `RewriteRule ^/docs/metrics - [F,L]`.

> **User:** commit and push please

Committed the fixes and the review as `75116b4`, and pushed the new `claude-dev` branch. Graham's own uncommitted changes (`Project.toml` and others) were left out.

### 8. The runner crash

> **User:** fix the runner crash: catch errors per job and mark Z

**Claude** changed `src/scotben-runner.jl`.

* **Each job is now handled separately:**
  * it runs in `execute_run`;
  * an error is logged with its stack trace and the run's details, and the run is marked `Z` with an `error` progress phase;
  * the handler then carries on with the next job.
* **To keep to the "the whole program must die" rule:**
  * if marking the run `Z` fails too, the handler dies;
  * a new `watch_handlers`, which replaced `wait.(tasks)` in the three runner launch scripts, then exits with code 1 so that systemd restarts the runner.
  * Before, a dead handler other than the first went unnoticed.
* **In the front end (`progress-bar.js`):**
  * a `Z` status now stops the polling and shows a short apology, without the error details;
  * `L` is now treated as in progress.
  * This change is not committed, because that repo has other uncommitted work.

The first test attempt went wrong because of the test, not the fix: emptying the parameters only in memory left the database hash unchanged, so the run hit the cache. A corrected test against the local database passed all 5 checks. The watchdog exited with code 1 when a handler failed.

### 9. PolicyEngine

> **User:** I've been reading up on the prior art you found. The UK policy engine one is interesting because they're generally quite on-the-ball and I know the lead people quite well. The API links are sometimes broken, though. I'm wondering if we could make this thing a superset of their thing: that might encourage use.

**Claude** agreed, with a different framing:

* be compatible with how their API works, not with their vocabulary;
* aim for a jointly owned spec rather than chasing a moving target.

> **User:** commit and push please, then write up the PolicyEngine mapping

The runner fix was committed as `7af783d` and pushed.

**Claude** then read PolicyEngine's public repositories (`policyengine-api`, `policyengine-household-api` and `policyengine-sim-api`, at their 8 December commits).

* Besides the familiar v1 routes, there's a newer `/v2` resource API, with:
  * tax-benefit models and versions;
  * a catalog of parameters with dated values;
  * immutable policies, and "dynamics" for behavioural assumptions;
  * regions and datasets;
  * simulations;
  * reports with re-runnable runs that record package versions;
  * strict validation and proper HTTP error codes.
* The mapping, a draft MicrosimAPI v2 that would be a superset, and questions to put to PolicyEngine are in `docs/policyengine_mapping_2026-12-09.md`.
* It suggests a pitch: PolicyEngine UK already models Scotland, so both engines serving the same report format would allow side-by-side comparisons.

> **User:** could you also please dump this transcript into docs/ in markdown?

This file.
