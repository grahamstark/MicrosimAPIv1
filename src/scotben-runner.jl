# dear old Claude put me right about ReentrantLock vs SpinLock
qlock = ReentrantLock()
# .. or SpinLock()

"""

Create a queue of num_handlers tasks which listen for any jobs in 'Q' state and runs them.
See `bin/runner-listener.jl` and `etc/runner-listener.service` for invoking this.

FIXME This is a very basic version that assumes a single param set, either UBI or SimpleParams. We need a bigger version with
all parameters.,

"""
function grab_runs_from_queue(handler_number::Integer)
    # global qlock
    while true
        # fixme use a transaction??
        # @lock stops multiple workers grabbing the same job
        run = nothing
        lock(qlock) do
            run = next_runnable_run()
            @debug "run = " run
        end
        if ! isnothing( run )
            @info "run $(run.run_id) for user $(run.user_id) started in handler $(handler_number)"
            try
                execute_run( run )
            catch e
                # The job is the unit of failure: one bad run mustn't take the handler
                # (and every later user's run) down with it. Log it loudly and mark the
                # run as errored so the front end can stop waiting. If marking it fails
                # too (e.g. the database has gone), that escapes and kills the handler,
                # and `watch_handlers` then stops the whole process.
                @error "run failed in handler $(handler_number)" run.user_id run.model_name run.model_edition run.run_id exception=(e, catch_backtrace())
                mark_run_failed!( run )
            end
        else
            @debug "no runnable runs for handler $(handler_number)"
            sleep(1)
        end
    end
end

"""
Run one dequeued job (or pick up its cached output) and mark it displayed.
Errors propagate to the caller.
"""
function execute_run( run :: Run )
    h = make_param_hash( run.user_id, run.model_name, run.model_edition, run.run_id )
    if ! output_is_cached( run, h )
        change_run_qstate!( run; qstatus='X', output_is_cached=false )
        para1 = collect(values(run.params))[1] # FIXME 1st set pf parameters only
        @time allout = do_run(
            run.user_id,
            run.model_name,
            run.model_edition,
            run.run_id,
            para1;
            update_progress=update_progress,
            do_dumps=true  )
        cache_output( run, h, allout )
    end
    load_output!( run )
    set_run_to_displayed!( run )
    clearup_run_states( run, 0 )
end

"""
Mark a run as errored ('Z') and record an "error" progress phase for the monitor.
The details go to the log, not to the user.
"""
function mark_run_failed!( run :: Run )
    change_run_qstate!( run; qstatus='Z', output_is_cached=false )
    update_progress( run.user_id, run.model_name, run.model_edition, run.run_id,
        Progress( BASE_UUID, "error", -99, -99, -99, -99 ))
end

"""
Block on the handler tasks. Handlers never return, so if any of them stops, log
why and exit with a failure code so systemd (`Restart=on-failure`) restarts the
runner, rather than carrying on silently with fewer handlers.
"""
function watch_handlers( tasks :: Vector{Task}; poll_seconds = 5 )
    while true
        for (i, t) in enumerate( tasks )
            if istaskdone( t )
                try
                    fetch( t )
                    @error "runner handler $i returned unexpectedly; exiting"
                catch e
                    @error "runner handler $i failed; exiting" exception=(e, catch_backtrace())
                end
                exit( 1 )
            end
        end
        sleep( poll_seconds )
    end
end

"""
 create a vector of num_handlers job queue handlers
 see bin/run-listener.jl|sh for how to use the queue
"""
function create_scotben_queues(num_handlers=3)
    tasks = Task[]
    for handler_number in 1:num_handlers # start n tasks to process requests in parallel
        @info "starting handler $handler_number"
        # green threads version:
        # push!( tasks, @async grab_runs_from_queue(handler_number))
        # spawn (seperate tasks) causes Makie error unless there's a lock:  nested task error: ConcurrencyViolationError("Vector can not be resized concurrently")
        push!( tasks, Threads.@spawn grab_runs_from_queue(handler_number))
    end
    return tasks
end
