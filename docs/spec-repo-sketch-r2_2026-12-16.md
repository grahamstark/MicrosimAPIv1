# MicrosimAPI spec: second sketch, after Graham's notes

Claude (Opus 5.5), 16 December 2026, revised 17 and 18 December. **A sketch for discussion.**

This revises [`spec-repo-sketch_2026-12-16.md`](spec-repo-sketch_2026-12-16.md) after [`spec-repo-notes.md`](spec-repo-notes.md).

* **The design now starts from MicrosimAPI v1's**, which had a lot right:
  * model editions;
  * parameter subsystems;
  * run settings kept apart from policy parameters;
  * descriptions kept apart from values;
  * a rich output list;
  * clients able to build their forms from the descriptions.
* **What it keeps from PolicyEngine and general practice** is engineering:
  * error handling;
  * ids that come from content;
  * runs that record versions.
* **Nothing PolicyEngine-specific is left in the core.** It all moves to the adapter.

Unchanged from the first sketch:

* the repository layout (section 2 of the first sketch), except that `standard-outputs/` goes;
* the conformance tests;
* the adapter as a separate project, with PolicyEngine behind us.

## 0. Answers to the questions in the notes

### "No envelope"

PolicyEngine wraps every response in the same outer object, the "envelope":

```json
{ "status": "ok", "message": null, "result": { "id": "…", "label": "My policy" } }
```

Errors come in the same wrapper, as `{"status": "error", "message": "…"}`.

"No envelope" means the response body *is* the object:

```json
{ "id": "…", "label": "My policy" }
```

* **Success or failure is told by the HTTP status code** (200, 201, 404, 422 …), which every HTTP library already checks.
* **Errors have their own standard body** (RFC 9457), which can list every invalid field:

  ```json
  { "type": "https://…/errors/validation", "title": "Invalid parameters", "status": 422,
    "errors": [ { "key": "taxrates", "message": "must have one more entry than taxbands" } ] }
  ```

The envelope repeats what the status code already says, and every client has to unwrap it. It's a matter of taste rather than a big issue, but plain bodies are what most API tools expect.

### "Immutable"

Once a parameter set has been stored, it never changes. Editing means storing a new set, which gets a new id.

* **In v1 terms:** v1 updates `run_params` rows in place, then hashes them to look up the cache. Here the hash is the id. A stored set and its hash can't drift apart, because the set can't change.
* **What it gives:**
  * Caching is safe.
  * A link to a set or a run always shows the same thing, which helps with sharing and with mashups.
  * There's no per-user editing state on the server, so no uid in the query string.
* **Editing in progress lives in the client**, i.e. the web form, until the user validates or runs.

### Descriptions in the API, or in an accompanying document?

They belong in the API, but as data that can be **static**. A model's descriptions rarely change, so a server can serve a JSON file written by hand or generated once from annotated structs.

That's an "accompanying document" a program can read, so you get both. Long help text can be included as Markdown, or as a link to a page.

## 1. The main ideas

1. **A model has editions.** As in v1, an edition (`scotben/simple-2026a`, `scotben/basic-income-2026a`) is a packaging of the model. It says which parameter subsystems it uses and which outputs it can produce.
   * The model's code and data versions are separate. Every run records them.
2. **An edition has parameter subsystems, each with a role:**
   * **`system`:** one set per scenario, such as tax rates and benefit levels (v1's `SimpleParams` and `UBIParams`);
   * **`settings`:** one set per run, applied to every scenario in it, such as sample size, weighting and uprating (v1's `RunSettings`).

   A model can have any number of subsystems in each role, or none. A climate or transport model might have only `settings`.
3. **Three separate things for each subsystem, as in v1:**
   * its **description**: a tree of groups and parameters, with labels, help and editing information, and optionally defaults;
   * **named parameter sets**: the sets the server offers, such as "default", "2026-27 law", "Party X manifesto". A model may offer none;
   * **values**: one parameter set, complete.
4. **Parameter sets are complete, not diffs.** As in v1, a client sends and receives the whole subsystem.
   * The client never builds a diff, and both ends can use ordinary JSON-to-struct conversion.
   * Subsystems are page-sized (e.g. income tax, not the whole tax-benefit system), so complete sets stay small.
   * A scenario that needs more than its pages (ScotBen runs need a full `TaxBenefitSystem`) names a **base set**, and its page sets replace the matching parts of it. See section 1a.
   * **Seeing what changed is the server's job.** It can compare any page set with the base's version of the same page. The results pages and the PolicyEngine adapter use that comparison, and the client never has to compute it.
5. **A run takes one or more scenarios.** A scenario is a labelled `system` parameter set.
   * **A comparison isn't compulsory.** A run with one scenario is valid.
   * **Two scenarios give the usual before-and-after comparison.**
   * **More than two** might be several manifestos, compared with the first or with each other.
   * **The edition says how many scenarios it accepts** and which outputs need a comparison.
6. **Parameters have types beyond numbers.** The types are:
   * number, integer, boolean, string, date, enum;
   * arrays of any of those;
   * tables (rows of records, e.g. rate-and-threshold schedules).

   Enum types are declared once and referred to by name, as in the XML's `enumTypeRef`.
7. **Outputs** are described as in v1's `result_description` and MicroVisualisations' item registry, made richer (section 4).

## 1a. How this fits ScotBen

This is based on `ScottishTaxBenefitModel/src/STBParameters.jl`, `src/RunSettings.jl` and `params/`.

* **Most subsystems come straight from the model's structure.**
  * `TaxBenefitSystem` is made of sub-structs: `it` (`IncomeTaxSys`), `ni`, `uc`, `lmt`, `scottish_child_payment`, `nmt_bens`, `ubi`, `loctax`, and so on.
  * Each can be a `system` subsystem, i.e. a page, as it stands, and StructTypes converts it to and from JSON directly.
  * Some are big (`lmt`, `nmt_bens`), but they are themselves made of sub-structs, so a page can be any node in the tree, e.g. `lmt.premia` (section 2, "Subsystems form a tree").
* **Curated subsystems such as `SimpleParams` and `UBIParams` stay.**
  * They take fields from several sub-structs, and the server maps them across, as `map_simple_to_full!` does now.
  * A curated page and a direct page are equally complete sets. The difference is only in how the server applies them to the base.
* **Named base sets come from the `params/` loaders,** e.g.:
  * "Scotland 2026-27" is `get_default_system_for_fin_year(2026; scotland=true)`;
  * "rUK 2026-27" is the same with `scotland=false`;
  * a dated set, such as "Scotland, 6 July 2022", comes from `get_default_system_for_date`.

  These are made by layering one file over another, so their `dates` metadata comes naturally.
* **Base sets must be served without `weeklyise!`** (`autoweekly=false`, as v1 does), with each amount's `period` given in its description. The server converts amounts to weekly ones when a run starts.
* **`Settings` is the `settings` subsystem.**
  * Some fields aren't for users to change (`uuid`, `uid`, file paths, `dump_frames`). They should be `hidden` or left out of the description.
* **ScotBen needs three types that the first sketch lacked.** Section 3 now has them:
  * **sets of enum values:** the income definitions such as `non_savings_income`, a set of `Incomes` values, are shown as multiple-choice fields;
  * **maps keyed by an enum or a code:** e.g. `loctax.ct.band_d`, keyed by council code, and `company_car_charge_by_CO2_emissions`, keyed by fuel type;
  * **data loaded from files:** e.g. the BRMA tables from CSV. These are left out of descriptions, or shown `readonly` as a summary. Changing them is out of scope.

## 2. Routes

Everything is under `/models/{model}/editions/{edition}`, written `…/` below.

```
GET  /models                                   models on this server
GET  /models/{model}                           with its editions
GET  …/                                        edition: subsystems and roles, scenario limits, capabilities, versions

GET  …/subsystems                              the top of the subsystem tree
GET  …/subsystems/{path}                       one node: its own fields' descriptions, plus its child subsystems
GET  …/subsystems/{path}/description           the description tree from this node down (v1's params/info)
GET  …/subsystems/{path}/sets                  list of named parameter sets on offer (may be empty)
GET  …/subsystems/{path}/sets/{set}            one set's values, by name or id (v1's params/get)
POST …/subsystems/{path}/validate              check a set without storing it (v1's params/validate)
POST …/subsystems/{path}/sets                  store a set: 201 with its id, or 422 with every error (v1's params/set)

GET  …/outputs                                 the output catalogue (v1's output/info)

POST …/runs                                    submit a run; an identical earlier run is returned, not repeated
GET  …/runs/{run}                              status and progress (v1's run/monitor)
POST …/runs/{run}/cancel                       (v1's run/abort)
GET  …/runs/{run}/outputs                      outputs this run has produced
GET  …/runs/{run}/outputs/{item}?format=svg    one output (v1's output/fetch)
GET  …/runs/{run}/bundle.zip                   everything (v1's phunpack)
```

### Subsystems form a tree

Subsystems can nest, following the model's own structure. In ScotBen's case:

* `{path}` is a dotted path down the struct tree, e.g. `lmt`, `lmt.premia` or `nmt_bens.carers`.
* **Any node can be a page.** A set stored at a node is that whole struct, children included, converted to JSON as it stands. No new structs need writing or maintaining for the API.
* **Choosing a node replaces Graham's `set_page` instruction.**
  * In this API the node is part of the URL, so the server keeps no "current page" for each user.
  * A client that wants to work only on `lmt` subsystems simply uses paths under `lmt`.
* **Curated pages such as `SimpleParams` sit at the top level** beside the struct nodes, marked `origin: curated`.
* **Overlapping pages in one scenario are refused**: e.g. `lmt` and `lmt.premia`, or `SimpleParams` and `it` where both set `it.non_savings_rates`.
* **Other models may arrange their subsystems however they like.** A flat list is just a tree with one level.

A run request looks like this:

```json
{ "scenarios": [ { "label": "Current law", "base": "scotland-2026-27" },
                 { "label": "My reform",   "base": "scotland-2026-27",
                   "system": { "it": "set id", "SimpleParams": "set id" } } ],
  "settings":  { "RunSettings": "set id or name" },
  "compare":   "first",
  "outputs":   ["dec_gl", "lorenz_curve"] }
```

* **`compare` says which scenarios are compared:**
  * **`"first"`** (the default) compares every scenario with the first;
  * **`"previous"`** compares each scenario with the one before it, giving a cumulative decomposition. An example is IFS's "Ten years of Mrs Thatcher", where each stage of reform is set against the one before. The order of the scenarios then matters, and the client controls it;
  * **an explicit list of pairs**, e.g. `[[0, 2], [1, 2]]`, covers any other case.
  * With a single scenario, `compare` is ignored.

* **`base` names a complete named set.** It's optional for models whose pages make up a whole system on their own, or that have no base system at all.
* **Page sets in `system` replace the matching parts of the base, in the order given.** Two pages that set the same field are refused with 422, not resolved silently.
* **`outputs` is optional.** Leaving it out means all of them.
* **A run's id comes from its content**: the scenarios, the settings, the edition, and the model's code and data versions.
  * A new code or data version therefore gives a new run, which fixes v1's stale cache.
  * Asking for the same run twice returns the first one.

The rest of the conventions are as in the first sketch (3.1, 3.2 and 3.4):

* problem-details errors;
* 429 with `Retry-After`;
* content-derived ids with test vectors;
* no user accounts, but optional API keys.

## 3. The description format

This draws on `SimpleParams`'s `@tags` and on `policy_parameters_for_inputs_lmem.xml`. **Only `key` and `type` are required.** Everything else is optional, and clients fall back on simple defaults, e.g. a label made from the key (`uc_taper` → "Uc taper").

```json
{ "subsystem": "SimpleParams",
  "role": "system",
  "text": { "label": "Basic set of ScotBen parameters", "description": "…", "help": "Markdown, or a link" },
  "dates": [ { "kind": "in_force", "date": "2026-04-06" } ],
  "enums": {
    "UBIMTBenTreatment": [ { "value": "keep", "label": "Keep means-tested benefits" }, … ] },
  "items": [
    { "group": "scottish_income_tax",
      "text": { "label": "Scottish Income Tax" },
      "items": [
        { "key": "taxrates", "type": "array", "of": "number",
          "text": { "label": "Rates" },
          "edit": { "min": 0, "max": 100, "unit": "%", "precision": 2 } },
        { "key": "taxbands", "type": "array", "of": "number",
          "text": { "label": "Thresholds" },
          "edit": { "min": 0, "unit": "£", "period": "year", "precision": 0 } } ],
      "rules": [ { "kind": "length", "keys": ["taxbands", "taxrates"], "relation": "one_fewer" },
                 { "kind": "increasing", "keys": ["taxbands"] } ] },
    { "key": "mt_bens_treatment", "type": "enum", "enum": "UBIMTBenTreatment",
      "text": { "label": "How to treat means-tested benefits" } } ] }
```

### Fields

| Field | Meaning | From |
|---|---|---|
| `key`, `type`, `of`, `enum` | name and type; `of` gives the element type of arrays, `enum` names an enum type | struct fields, XML `type` and `enumTypeRef` |
| `columns` | for `type: table`: the columns, each described like a parameter | new: rate-and-band schedules |
| `type: set` | several values from an enum, shown as multiple choice, with `enum` naming the type | ScotBen's income definitions, e.g. `it.non_savings_income` |
| `type: map`, `keys` | values keyed by an enum or by a list of codes, with `of` giving the value type | `loctax.ct.band_d` (council codes); fuel-type dictionaries |
| `length` | fixed, or `{min, max}`, for arrays and tables | XML `numVariables` |
| `text.label`, `text.short`, `text.description`, `text.help` | display texts; each may be a string, or a map of languages, `{"en": …, "gd": …}` | `@tags` `label`; XML `label`, `journalese` and `description` with `lang` |
| `group` | nested groups, with their own `text`, any depth | XML nested `ParameterSystem`; `@tags` `agroup` |
| `edit.min`, `edit.max`, `edit.precision`, `edit.unit` | editing limits and display | `@tags`; XML `EditInfo` |
| `edit.period` | `week`, `month` or `year` for money amounts | ScotBen's mixed periods |
| `edit.as_percent` | stored as a fraction but shown as a percentage | XML `treatAsPercentage` |
| `edit.display` | `normal`, `readonly` or `hidden` | XML `display` |
| `edit.enabled` | the field exists but can't be changed now | XML `enabled` |
| `edit.change` | how a user may change it: `value`, `level` (add an amount) or `percent` (change by a percentage) | XML `levelChangePossible` and `percentChangePossible`, which macro shocks need |
| `edit.sums_to` | e.g. 100, for shares | XML `sumsTo100` |
| `default` | optional default value | `struct_to_labels`' `default` |
| `rules` | checks across several fields, in a small fixed vocabulary (`length`, `increasing`, `sums_to`, `requires`, `excludes`). The server always runs every check itself, whatever the client does | `copyArrays` and `tvalidate` |
| `dates` | at subsystem or set level, any number, each with a `kind` (`announced`, `in_force`, `abolished`, …). Optional | Graham's note on 3.3 |
| `x-…` | anything private to a model, e.g. `x-outputFileStartPos`, `x-isExogenous`. Clients ignore these | XML model-internal attributes |

The rules vocabulary needs care. It should be small enough that any client can enforce it in a form, but the server is the one that actually guarantees the checks.

### Generating descriptions from Julia structs

This is off topic for now, but the format above is the natural target for the struct annotations Graham wants to develop. `@tags`, via StructUtils, already carries `label`, `min`, `max`, `unit`, `prec` and `agroup`. `struct_to_labels` would then emit this JSON in place of its DataFrame.

## 4. The output catalogue

Each item in `GET …/outputs` has these fields:

| Field | Meaning | From |
|---|---|---|
| `item` | name | `result_description.item`, the ItemSpec key |
| `text.label`, `text.description`, `text.help` | as for parameters | `result_description.info`, `ItemSpec.description` |
| `formats` | `json`, `csv`, `html`, `svg`, `typ`, `zip`, … | `result_description.datatype` |
| `kind` | `table`, `chart`, `text`, `headline`, `dataset`, `bundle` | new |
| `needs` | what the run must have done, e.g. `metrs` or `sfc`. Clients can grey out what a run can't produce | `ItemSpec.needs` |
| `scenarios` | `one` (one output per scenario), `pair` (a comparison of two), or `all` | new: some outputs need a comparison |
| `variants` | related items, e.g. `deciles_thumb` as the thumbnail of `deciles` | the `_thumb` items |
| `schema` | optional JSON Schema of the `json` form | new |
| `group` | for menus, e.g. "Poverty", "Inequality", "Marginal rates" | new |
| `conforms_to` | optional: the name and version of a published output definition this item follows, e.g. a poverty measure with a stated income measure, equivalence scale and poverty line. Two engines' items that name the same definition can be compared side by side. The definitions are published outside the core spec, and a model that has none leaves the field out | new |

## 5. Run status and progress

Unchanged from the first sketch:

* the statuses are `pending`, `running`, `succeeded`, `failed` and `cancelled`, mapped from v1's codes;
* progress has a `phase`, an optional `fraction_done`, and optional per-thread entries (v1's `run_state`);
* failures carry a short, safe message.

## 6. What leaves the core

* **The flat parameter catalogue.** This came from PolicyEngine, and before that from OpenFisca, which PolicyEngine was forked from. Descriptions replace it.
  * Individual parameters can still be addressed by subsystem plus key path, e.g. `SimpleParams/taxrates`.
* **Parameter values with dates as the main mechanism.** Dates become optional metadata on subsystems and sets.
* **Policies as diffs from current law, and "no policy means current law".** Sets are complete, and defaults are optional.
* **Separate "dynamics" or "assumptions".** These are run settings.
* **Standard output types with schemas fixed in the spec.** In their place, items can say `conforms_to`, naming a definition published separately (section 4). This leaves room for the ScotBen-against-PolicyEngine comparison without putting PolicyEngine's definitions in the core.

## 7. The adapter: the tweaks needed

PolicyEngine becomes one model, `policyengine-uk`, with one edition per PolicyEngine model version.

| Ours | PolicyEngine | How |
|---|---|---|
| subsystems | their parameter tree | One `system` subsystem per top-level branch (`gov.hmrc`, `gov.dwp`, …), or one subsystem with nested groups. Descriptions are generated from their labels, units and the path tree. Brackets become `table` parameters. Curated subsystems (smaller, hand-written) can sit beside the generated ones |
| named sets | current law | A set called "current law", taken from their current values |
| storing a set | `POST /policies` | The adapter compares the complete set with current law and posts only the differences, as PolicyEngine needs. Our id is stored against theirs. This is the only place a diff is computed, and it's done on the server side |
| `settings` subsystem | dynamics, dataset, region, year | One settings subsystem holding these |
| run with 2 scenarios | economy report, baseline against reform | Direct |
| run with 1 scenario | report against current law | Only that scenario's side of the comparison is reported |
| run with more than 2 | several reports | One report against the first scenario for each of the others |
| output catalogue | their fixed result object | Each section (`budget`, `decile`, `intra_decile`, `poverty`, `inequality`, …) becomes an item with `formats: [json, csv, html]`, described from their documentation. This was Graham's original idea |
| status and progress | report status | `phase` only |

## 8. Decisions still open

1. **The name** of the spec project. "Microapi" was suggested. "Micro API" is already a common term for small web services, so the name will be hard to search for. Something more distinctive is under discussion.

### Decided

* **17 December:**
  * Clients always send complete page sets, never diffs. Any comparison with the base is done on the server.
* **18 December:**
  * **Adapter language:** Python, as a separate server.
  * **Licence:** MIT throughout, for the spec text as well as the code.
  * **Version numbering:** 0.x until a second engine implements the spec.
  * **Runs with several scenarios:** `compare` takes `first` (the default), `previous` (cumulative), or explicit pairs (section 2).
  * **Help text:** CommonMark Markdown in a JSON string. Clients must render it with raw HTML turned off, or sanitise the result, because Markdown can carry `<script>`.
  * **ScotBen's pages:** subsystems form a tree that follows the existing structs. Any node can be a page, and the node is chosen by path in the URL (section 2).
