# # The viewer's thread
#
# A window has to answer the system all the time, also while Julia's main thread computes what the user typed in the REPL. A
# system lets only the thread that opened a window use it, so on Linux and Windows the viewer has a thread for all its windows:
#
#     Julia's main thread:   figure ──▶ describe! ──▶ core
#                              ▲                        │ last figure that the core knows
#            what the user did │                        ▼
#     viewer's thread:       window ◀── draw ◀────── commands
#
# The viewer's thread never reads a figure, because the user's code can change one at any time. It uses only what
# `DEVICE_LOCK` guards: the viewer cores, their hosts, and the graphics card. While Julia computes, the thread goes on drawing
# the figure as the core knows it, for example at a new size of the window.
#
# The thread stops while Julia collects garbage, as every thread of Julia does.
#
# macOS allows windows only on the main thread, so there `on_viewer_thread` means Julia's main thread, and a window stands
# still while that thread computes.

"Whether the viewer has a thread for its windows. If not, a task on Julia's main thread takes the input and draws."
const HAS_THREAD = !Sys.isapple()

# Print an error of the viewer's thread. Printing can wait for another thread, so a task does it.
report(text, failure) = (Threads.@spawn :default @error text exception = failure; nothing)

mutable struct Job
    const run::Any
    result::Any
    failed::Bool
    const done::Base.Event
end

function run!(job::Job)
    try
        job.result = Base.invokelatest(job.run)
    catch error
        job.result, job.failed = CapturedException(error, catch_backtrace()), true
    end
    notify(job.done)
    return
end

"""
    on_viewer_thread(f)

Return `f()`, computed on the thread that the windows belong to. `f` must not wait for another task of Julia.
"""
function on_viewer_thread(f)
    is_viewer_thread() && return f()
    job = Job(f, nothing, false, Base.Event())
    start!(job)
    wait(job.done)
    job.failed && throw(job.result)
    return job.result
end

"""
    start_on_main_thread(f)

Start `f` as a task on Julia's main thread, where the user's code runs. The task waits while that code computes.
"""
function start_on_main_thread(f)
    task = Task(f)
    task.sticky = true
    ccall(:jl_set_task_tid, Cint, (Any, Cint), task, 0) == 1 || error("Julia's main thread takes no task")
    return schedule(task)
end

@static if HAS_THREAD
    # The jobs that wait for the thread. It uses no lock that could let it run a task of Julia meanwhile.
    const JOBS = Job[]
    const JOBS_LOCK = Base.Threads.SpinLock()
    # The number of the thread, or 0 before it starts, and a semaphore of C, on which it sleeps while there are no windows.
    const VIEWER_THREAD = Base.Threads.Atomic{Int}(0)
    const STOPPING = Base.Threads.Atomic{Bool}(false)
    const SLEEP = zeros(UInt8, 256)
    # The compiler of Julia needs a larger stack than Windows gives to a thread.
    const STACK_SIZE = 8 * 1024^2

    is_viewer_thread() = Base.Threads.threadid() == VIEWER_THREAD[]

    # What the thread does as long as Julia runs.
    function live(_)::Cvoid
        VIEWER_THREAD[] = Base.Threads.threadid()
        while !STOPPING[]
            jobs = @lock JOBS_LOCK splice!(JOBS, eachindex(JOBS))
            foreach(run!, jobs)
            if isempty(WINDOWS)
                @ccall gc_safe = true uv_sem_wait(SLEEP::Ptr{UInt8})::Cvoid
            else
                ## Forget the calls of `wake` that `GLFW.WaitEvents` has answered.
                while @ccall(uv_sem_trywait(SLEEP::Ptr{UInt8})::Cint) == 0 end
                try
                    GLFW.WaitEvents()
                    draw_windows!()
                catch error
                    report("The windows of the viewer failed", CapturedException(error, catch_backtrace()))
                end
            end
        end
        return
    end

    struct ThreadOptions
        flags::Cuint
        stack_size::Csize_t
    end
    const HAS_STACK_SIZE = 1

    const START_THREAD = Base.OncePerProcess{Nothing}() do
        @ccall uv_sem_init(SLEEP::Ptr{UInt8}, 0::Cuint)::Cint
        thread = Ref{NTuple{2, UInt}}()
        started = @ccall uv_thread_create_ex(thread::Ptr{Cvoid}, ThreadOptions(HAS_STACK_SIZE, STACK_SIZE)::Ref{ThreadOptions},
            @cfunction(live, Cvoid, (Ptr{Cvoid},))::Ptr{Cvoid}, C_NULL::Ptr{Cvoid})::Cint
        started == 0 || error("The system starts no thread for the viewer")
        atexit() do
            STOPPING[] = true
            wake()
            @ccall gc_safe = true uv_thread_join(thread::Ptr{Cvoid})::Cint
        end
        return
    end

    function start!(job::Job)
        START_THREAD()
        @lock JOBS_LOCK push!(JOBS, job)
        wake()
        return
    end

    "Let the viewer's thread look for something to do."
    function wake()
        isempty(WINDOWS) || GLFW.PostEmptyEvent()
        @ccall uv_sem_post(SLEEP::Ptr{UInt8})::Cvoid
        return
    end
else
    is_viewer_thread() = Base.Threads.threadid() == 1
    start!(job::Job) = (start_on_main_thread(() -> run!(job)); nothing)
    wake() = nothing
end
