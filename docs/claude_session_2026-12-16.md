# Claude Code session: picking up after a restart, and a new plan for the API's structure, 16–17 December 2026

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

The sketch and the transcript so far were committed together as `257edbd`.

### 4. Graham's notes, and a second sketch

> **User:** I've added some comments to your excellent spec as docs/spec-repo-notes.md

The notes (`spec-repo-notes.md`) said the sketch was too close to PolicyEngine's design, and that v1's design had good points worth keeping:

* the API should give a client enough to build its own interface (labels, help, editing information), with an old XML parameter file, `policy_parameters_for_inputs_lmem.xml`, as an illustration;
* parameter systems and run settings should be kept distinct;
* parameters needn't be numeric;
* not every model has a base system to compare against;
* descriptions of parameters should be kept apart from their values;
* v1's rich output information should be kept;
* the flat parameter catalogue is a PolicyEngine hangover;
* the standard output types are PolicyEngine's, and aren't needed.

The notes also asked what "no envelope" and "immutable" meant, and whether descriptions belong in the API or in an accompanying document.

**Claude** read the XML file, v1's routes and schema, `SimpleParams`' `@tags`, and the output list. It wrote `spec-repo-sketch-r2_2026-12-16.md`, built on v1's design:

* **Answers to the questions:**
  * **"No envelope":** the response body is the object itself, without PolicyEngine's `{status, message, result}` wrapper. The HTTP status code says whether it worked.
  * **"Immutable":** a stored set never changes. An edit becomes a new set with a new id, so the v1 parameter hash becomes the id.
  * **Descriptions** belong in the API, as data that can be static files.
* **The structure:**
  * editions, then subsystems with a role (`system` per scenario, `settings` per run);
  * for each subsystem, a description, the named sets on offer, and the values of one set, each from a separate call;
  * complete sets, with defaults optional;
  * runs with one or more scenarios, so a comparison isn't compulsory.
* **The description format** draws on `@tags` and the XML, field by field. Only `key` and `type` are required.
* **The output catalogue** keeps everything v1 has, and adds `needs`, how many scenarios an output covers, and thumbnail variants.
* **Removed from the core:** the flat catalogue, standard output types, and "dynamics", which are just run settings.
* **The PolicyEngine adapter** was changed to fit.

### 5. Disagreement welcome

> **User:** In future, you don't have to say I'm right if you've good reason to think otherwise. I won't be upset.

**Claude** saved this as a standing preference. It then said that the second sketch had given way on two points where it would still do things differently:

* **Complete sets against changes:** complete sets are heavy for big systems, and hide what a reform changed. Claude suggested also accepting "set X with these keys replaced".
* **Outputs:** dropping standard output types altogether weakens the ScotBen-against-PolicyEngine comparison. Claude suggested an optional `conforms_to` on output items, naming a definition published outside the core spec.

> **User:** those are two good points: we shoul do those things. I still think we should be sending complete sets of parameter values from the front-end back to the API; otherwise the front end has to construct a diff, which seems error-prone, and we wouldn't be able to use the nice utilities that convert from json to structs or objects. In practice the actual pages we'll be sending to and fro won't be that big: it would be (say) the Income Tax parameters, not the entire system. If it helps, there's an entire model at ../ScottishTaxBenefitModel ; the parameters are defined in src/STBParameters and there is code to create muliple possible default systems in parameters/

**Claude** agreed that complete page sets settle it.

* **Size:** page-sized subsystems keep complete sets small.
* **Seeing what changed:** the server can compare a page with the base system's version of it, so the client never needs to.

After reading `STBParameters.jl`, `RunSettings.jl` and `params/`, it revised the second sketch, adding section 1a:

* **Pages:** most pages can be `TaxBenefitSystem`'s own sub-structs (`it`, `ni`, `uc`, …), converted to and from JSON directly. `lmt` and `nmt_bens` need splitting. Curated pages like `SimpleParams` stay.
* **Base sets:** a scenario names a base set, from the `params/` loaders, and its pages replace the matching parts of it. Pages that clash are refused with 422.
* **Weekly amounts:** base sets are served without `weeklyise!`, with each amount's period in its description.
* **Run settings:** `Settings` is the settings subsystem, with the internal fields hidden.
* **New types:**
  * sets of enum values, for the income definitions;
  * maps keyed by an enum or a code, such as council tax band D by council;
  * data loaded from files (the BRMA tables), which is left out or shown read-only.
* **`conforms_to`** was added to the output catalogue.
* **Decided:** clients always send complete page sets.
* **New open decision:** which sub-structs become pages.

> **User:** Yes, please. Many thanks

Graham's notes and the revised second sketch were committed as `9af3c6d` and pushed.

> **User:** write this transcript into docs/ please

This file was extended to cover sections 4 and 5.
