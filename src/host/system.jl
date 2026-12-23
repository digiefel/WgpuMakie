# # What the viewer needs from the system
#
# Locks, a thread, and functions of other libraries, by the C functions that each system has for them.

# ## Locks
#
# Julia's main thread and the viewer's thread share the graphics card and the figures. A lock lets only one of them in. The locks here
# are those of the system: if Julia waits for one, the thread that holds it is the viewer's, which Julia's garbage collector never stops.

"A lock. The thread that holds it must not ask for it again."
struct Lock <: Record
    # Room for the lock of any system.
    state::NTuple{8, UInt64}
end
"Threads wait for a signal here, after they have given back a lock."
struct Signal <: Record
    state::NTuple{8, UInt64}
end
Lock() = Lock(ntuple(_ -> UInt64(0), Val(8)))
Signal() = Signal(ntuple(_ -> UInt64(0), Val(8)))
place(at::At) = Ptr{Cvoid}(address(at))

@static if Sys.iswindows()
    ## These are ready when all their bytes are 0.
    set_up!(::Union{At{Lock}, At{Signal}}) = nothing
    lock!(lock::At{Lock}) = @ccall kernel32.AcquireSRWLockExclusive(place(lock)::Ptr{Cvoid})::Cvoid
    unlock!(lock::At{Lock}) = @ccall kernel32.ReleaseSRWLockExclusive(place(lock)::Ptr{Cvoid})::Cvoid
    wait!(signal::At{Signal}, lock::At{Lock}) =
        (@ccall kernel32.SleepConditionVariableSRW(place(signal)::Ptr{Cvoid}, place(lock)::Ptr{Cvoid}, 0xffffffff::UInt32, 0x00000000::UInt32)::Cint; nothing)
    signal!(signal::At{Signal}) = @ccall kernel32.WakeAllConditionVariable(place(signal)::Ptr{Cvoid})::Cvoid
    pause() = @ccall kernel32.Sleep(0x00000001::UInt32)::Cvoid
else
    set_up!(lock::At{Lock}) = (@ccall libc.pthread_mutex_init(place(lock)::Ptr{Cvoid}, C_NULL::Ptr{Cvoid})::Cint; nothing)
    set_up!(signal::At{Signal}) = (@ccall libc.pthread_cond_init(place(signal)::Ptr{Cvoid}, C_NULL::Ptr{Cvoid})::Cint; nothing)
    lock!(lock::At{Lock}) = (@ccall libc.pthread_mutex_lock(place(lock)::Ptr{Cvoid})::Cint; nothing)
    unlock!(lock::At{Lock}) = (@ccall libc.pthread_mutex_unlock(place(lock)::Ptr{Cvoid})::Cint; nothing)
    "Give `lock` back, wait for the signal, and take the lock again. It can return without a signal."
    wait!(signal::At{Signal}, lock::At{Lock}) = (@ccall libc.pthread_cond_wait(place(signal)::Ptr{Cvoid}, place(lock)::Ptr{Cvoid})::Cint; nothing)
    signal!(signal::At{Signal}) = (@ccall libc.pthread_cond_broadcast(place(signal)::Ptr{Cvoid})::Cint; nothing)
    "Let other threads run for a millisecond."
    pause() = (@ccall libc.usleep(0x000003e8::Cuint)::Cint; nothing)
end

# ## A thread

# wgpu compiles shaders on the thread that asks, which takes more of the stack than some systems give a thread.
const STACK_SIZE = 8 * 1024^2

"""
Start a thread that calls the C function `run(argument)`. Returns the thread, for `join_thread`, or 0 if the system starts none.
"""
function start_thread(region::At{Region}, run::Ptr{Cvoid}, argument::Ptr{Cvoid})
    @static if Sys.iswindows()
        return Address(@ccall kernel32.CreateThread(C_NULL::Ptr{Cvoid}, Csize_t(STACK_SIZE)::Csize_t, run::Ptr{Cvoid}, argument::Ptr{Cvoid}, 0x00010000::UInt32, C_NULL::Ptr{Cvoid})::Ptr{Cvoid})
    else
        thread, options = given!(region, UInt64(0)), given!(region, ntuple(_ -> UInt64(0), Val(16)))
        @ccall libc.pthread_attr_init(options::Ptr{Cvoid})::Cint
        @ccall libc.pthread_attr_setstacksize(options::Ptr{Cvoid}, Csize_t(STACK_SIZE)::Csize_t)::Cint
        failed = @ccall libc.pthread_create(thread::Ptr{Cvoid}, options::Ptr{Cvoid}, run::Ptr{Cvoid}, argument::Ptr{Cvoid})::Cint
        @ccall libc.pthread_attr_destroy(options::Ptr{Cvoid})::Cint
        return failed == 0 ? unsafe_load(thread) : UInt64(0)
    end
end
"Wait until the thread has ended."
function join_thread(thread::Address)
    @static if Sys.iswindows()
        @ccall kernel32.WaitForSingleObject(Ptr{Cvoid}(thread)::Ptr{Cvoid}, 0xffffffff::UInt32)::UInt32
        @ccall kernel32.CloseHandle(Ptr{Cvoid}(thread)::Ptr{Cvoid})::Cint
    else
        @ccall libc.pthread_join(thread::UInt64, C_NULL::Ptr{Cvoid})::Cint
    end
    return nothing
end

"Whether this code runs on `thread`."
function is_this_thread(thread::Address)
    @static if Sys.iswindows()
        return (@ccall kernel32.GetThreadId(Ptr{Cvoid}(thread)::Ptr{Cvoid})::UInt32) == (@ccall kernel32.GetCurrentThreadId()::UInt32)
    else
        return (@ccall libc.pthread_self()::UInt64) == thread
    end
end
"End the thread that this code runs on."
function end_this_thread()
    @static if Sys.iswindows()
        @ccall kernel32.ExitThread(0x00000000::UInt32)::Cvoid
    else
        @ccall libc.pthread_exit(C_NULL::Ptr{Cvoid})::Cvoid
    end
    return nothing
end

# ## Functions of other libraries

"The address of the function `name` of a library that the program has loaded, or null if it has none. `name` ends with a 0."
function find_function(region::At{Region}, library::Ptr{Cvoid}, name::Letters)
    text = given!(region, name)
    @static if Sys.iswindows()
        return @ccall kernel32.GetProcAddress(library::Ptr{Cvoid}, text::Ptr{Cvoid})::Ptr{Cvoid}
    else
        return @ccall libdl.dlsym(library::Ptr{Cvoid}, text::Ptr{Cvoid})::Ptr{Cvoid}
    end
end

"Make a record with a field for each function of a library, and `load_functions!`, which finds them. A field of a function has its name."
macro functions(record, names...)
    lines = [:(functions.$name = find_function(region, library, $(Letters(Tuple([codeunits(string(name)); 0x00]))))) for name in names]
    return esc(quote
        struct $record <: Record
            $((:($name::Ptr{Cvoid}) for name in names)...)
        end
        $record() = $record($((C_NULL for _ in names)...))
        function load_functions!(functions::At{$record}, region::At{Region}, library::Ptr{Cvoid})
            $(lines...)
            return nothing
        end
    end)
end
# A function that the library lacks is null, and calling it would end the program anyway.
@inline there(f::Ptr{Cvoid}) = (f == C_NULL && fault(); f)
