# Claude Code session: picking up after a restart, and a new plan for the API's structure, 16 December 2026

This is a record of a Claude Code session between Graham Stark and Claude (Opus 5.5). It follows on from `claude_session_2026-12-08_to_09.md` and from the v2 draft of 15 December (`v2-draft/`).

The user's messages are quoted exactly. Claude's replies are condensed, and tool output is left out.

Repository: MicrosimAPIv1, branch `claude-dev`: `~/julia/vw/MicrosimAPIv1`

---

### 1. Where things stood

> **User:** good morning. We were working on a rough version of an API for microsimulation models. I had to shut down this laptop because of a technical issue, so I hope you haven't lost too much work. There are working notes in docs/ and source code in src/ and db/

**Claude** checked git, `docs/` and the notes, and found nothing lost.

* **Committed and pushed:**
  * `7af783d`: the runner fix (a failing run is marked `Z`; the runner exits if a handler dies);
  * `41a1230`: the PolicyEngine mapping and the 8–9 December transcript;
  * `57cafc0` ("claude spotted bugs"), with these changes:
    * the queue pickup is now atomic (`for update skip locked`);
    * `retrieve_latest_run` sorts `desc`;
    * `get_queue_counts` uses `execonn`;
    * the `User(...)` arguments were swapped and are now fixed;
    * ScotBen is pinned to `master`.
* **On disk but never committed:**
  * `docs/v2-draft/`, holding the draft PolicyEngine-compatible OpenAPI spec and its README;
  * `docs/claude-outline.md`;
  * an `.odt` copy of the mapping, with a stale LibreOffice lock file left by the shutdown;
  * scratch files in the project root.
* **Still outstanding:** the uncommitted `progress-bar.js` change in the front-end repo.

> **User:** yes, commit and push the v2 draft

Committed as `00c5313` and pushed to `claude-dev`.

### 2. Two changes of direction

> **User:** I've been thinking about this and have 2 suggestions - please tell me if they're misguided. 1) we seperate the api itself into a seperate language-neutral project, with the current code as the start of an implementation. 2) instead of building a superset of the Policy Engine API, we build something that can translate between their API and ours (but we keep their ideas where obviously better). For example, they seem to have fixed outputs built in to their api, so we make something that returns a description of those outputs if you're interacting with Policy Engine. I think our parameters in pages is better, too, so we take their parameters and organise them into pages and e.g. list objects for arrays of tax rates. But please say if you disagree.

**Claude** agreed with both, with two caveats.

* **The separate spec project.** It should hold:
  * the OpenAPI spec and JSON Schemas;
  * **a conformance test suite**, so that "language-neutral" can be checked rather than just claimed;
  * prose docs;
  * its own version number.

  MicrosimAPIv1 becomes the reference implementation. The risk is the spec and the code drifting apart, which early conformance tests prevent.
* **A translator instead of a superset.** Owning the design is cleaner than chasing PolicyEngine's new and still-changing `/v2`. Their fixed result object also suits tax-benefit models and doesn't fit macro models, which matter for mashups.
  * **Caveat 1:** decide which direction the adapter goes. PolicyEngine behind our API is the valuable direction, and it needs nothing from them. Our engines behind their API was the only real advantage of the superset idea, and can wait.
  * **Caveat 2:** pages should be a curated view over a full, flat, addressable **parameter catalogue**, not a replacement for it.
    * Scripts and mashups need to name any parameter by path.
    * Pages generated from PolicyEngine's tree will be dull, so allow hand-curated pages over generated ones.
    * PolicyEngine's brackets map neatly onto list objects for rate schedules.
* **Worth keeping from PolicyEngine:**
  * immutable, content-addressed policies;
  * reports with re-runnable runs that record versions;
  * dated parameter values;
  * behavioural assumptions kept separate from policy;
  * proper HTTP errors.
* **A middle course on outputs:**
  * a self-describing output catalogue as the core;
  * optional **standard output types** (e.g. budget summary, decile impacts) with fixed schemas, which a model declares it supports.

  This allows comparisons between engines without forcing deciles on a macro model.

### 3. The sketch

> **User:** yes, sketch the new repo layout and spec outline. It would be policy engine behind us - I know the developers & won't be able to change their mind easily. I agree with what's worth keeping. Go for it.

**Claude** wrote `docs/spec-repo-sketch_2026-12-16.md`. In outline:

* **Three repositories:**
  * the spec, called `microsim-api` for now: spec, docs, conformance tests and id test vectors;
  * MicrosimAPIv1, the Julia reference implementation;
  * `microsim-api-policyengine`, the adapter, suggested in Python.
* **Conventions:**
  * plain JSON responses, with RFC 9457 problem-details errors;
  * routes under `/models/{model}/…`, so one server can host several models;
  * content-addressed UUIDv5 ids over RFC 8785 canonical JSON, with test vectors;
  * each parameter states its own period and unit, and values aren't converted;
  * no user accounts, but optional API keys.
* **The spec has a core and declared capabilities.**
  * The core covers models and versions, the parameter catalogue, policies, reports and runs, and the output catalogue.
  * The capabilities are pages, assumptions, progress and the bundle.
* **A `schedule` type** for banded parameters. It replaces ScotBen's paired rate and band arrays and PolicyEngine's `brackets[n]` leaves.
* **Standard output types** taken from PolicyEngine's result: `budget-summary`, `decile-impacts`, `poverty-rates` (BHC and AHC) and `inequality`. Each states its definitions.
* **The adapter:**
  * a mapping table between PolicyEngine's concepts and ours;
  * each section of their result becomes a catalogue item tagged with a standard type;
  * a small id-mapping store;
  * contract tests and a nightly live check;
  * a note to raise terms of use and rate limits with PolicyEngine early.
* **Decisions for Graham:**
  * the project's name;
  * the response envelope;
  * licences;
  * the adapter's language;
  * "assumptions" or "dynamics";
  * whether to number versions 0.x or 1.0.
* **Order of work:**
  1. Create the spec repo with the core.
  2. Add the ScotBen core slice under a new prefix, alongside v1.
  3. Add pages, and move the basic income site over.
  4. Build a read-only adapter.
  5. Complete the adapter and the standard outputs.
  6. Build a side-by-side comparison page as the demonstration for PolicyEngine.
* **Linking models in mashups** is left for later, once two engines speak the spec.

> **User:** thank you. Could you commit that and write this transcript into docs/ please? I'll read this now.

The sketch and this transcript were committed together.
