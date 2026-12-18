-- Tables for the microapi (spec 0.2) routes, beside v1's tables in the same database.
-- Load with:  psql -h /var/run/postgresql -U postgres -d microapi -f db/microapi-v2.sql
-- v1's tables are not touched.

-- Stored parameter sets. Immutable: the id is the content id of (model, edition, subsystem,
-- values), so a row is never updated. Named sets (current law etc.) are built in memory when
-- the server starts and aren't stored here.
create table if not exists v2_param_sets(
    id          uuid primary key,
    model       text not null,
    edition     text not null,
    subsystem   text not null,
    values_json text not null,
    text_json   text,
    dates_json  text,
    created     timestamptz not null default now() );
create index if not exists v2_param_sets_by_subsystem on v2_param_sets( model, edition, subsystem );

-- Runs. The id is the content id of the resolved request plus the model versions.
create table if not exists v2_runs(
    id            uuid primary key,
    model         text not null,
    edition       text not null,
    status        text not null default 'pending'
                  check ( status in ( 'pending', 'running', 'succeeded', 'failed', 'cancelled' )),
    request_json  text not null,
    versions_json text not null,
    created       timestamptz not null default now(),
    started       timestamptz,
    finished      timestamptz,
    error         text );
create index if not exists v2_runs_queue on v2_runs( status, created );

-- Progress, one row per worker thread, as v1's run_state.
create table if not exists v2_run_progress(
    run_id  uuid not null references v2_runs on delete cascade,
    thread  integer not null,
    phase   text not null,
    done    integer,
    todo    integer,
    updated timestamptz not null default now(),
    primary key( run_id, thread ));

-- Outputs, by run. For a zip bundle, `data` is the file's path, as in v1.
create table if not exists v2_outputs(
    run_id uuid not null references v2_runs on delete cascade,
    item   text not null,
    format text not null,
    data   text not null,
    primary key( run_id, item, format ));
