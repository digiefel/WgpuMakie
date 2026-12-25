# # Ordinary Julia functions for a web page
#
# `compile_for_page(path, functions)` writes a WebAssembly file with functions that make vectors and texts, as most Julia code does.
# StaticCompiler leaves out Julia's runtime, and such code calls it. The steps below give it a small runtime of its own:
#
#     Julia function
#       │  StaticCompiler, with `AllocateObjects` for the memory
#       ▼
#     program that calls Julia's runtime, and has addresses of objects in the running Julia
#       │  runtime.jl:   the functions of the runtime that it calls
#       │  objects.jl:   a copy of each object that it refers to
#       │  pointers.jl:  addresses of 4 bytes, as in a page
#       ▼
#     WebAssembly file
using StaticCompiler, LLVM, LLVM.IR, LLVM.Build, LLVM.Passes
using StaticCompiler: GPUCompiler
using StaticCompiler: @override, StaticTarget, LLDToolchain
using Logging: with_logger, ConsoleLogger, Error
using Libdl
import Clang_jll, LLD_jll, StaticTools
include("runtime.jl")
include("objects.jl")
include("pointers.jl")

# StaticCompiler lets some errors print a message and leave the program.
@override Base.println(message::StaticTools.StaticString) = nothing
@override StaticTools.exit(code::Int32) = Runtime.end_calculation()

# Julia checks the names of keyword arguments with a vector, and only when the function runs. A wrong name has already failed in Julia.
@override Base.diff_names(given::Tuple{Vararg{Symbol}}, known::Tuple{Vararg{Symbol}}) = ()

# A page shows no messages of `@warn` and `@info`. Without this, the file gets all of Julia's code for logging.
@override Base.CoreLogging.current_logger_for_env(level::Base.CoreLogging.LogLevel, group, _module) = nothing

struct PageParams <: GPUCompiler.AbstractCompilerParams end

# ## Memory
#
# Julia's compiler asks for memory with `julia.gc_alloc_obj(task, bytes, type)`. The type goes along, because code that gets a value
# of unknown type reads it.
struct AllocateObjects end
function GPUCompiler.GPULowerGCFramePass(::GPUCompiler.CompilerJob{<:StaticCompiler.StaticCompilerTarget, PageParams}, relocations::GPUCompiler.Relocations)
    push!(RELOCATIONS, relocations)
    return LLVM.FunctionPass("GPULowerGCFrame", AllocateObjects(); required = true)
end
const RELOCATIONS = GPUCompiler.Relocations[]

function (::AllocateObjects)(f::LLVM.Function)
    program, changed = f.parent, false
    for block in f.blocks, call in collect(block.instructions)
        name = called_name(call)
        if name == "julia.gc_alloc_obj"
            _, bytes, type = call.arguments
            @dispose builder = IRBuilder() begin
                position!(builder, LLVM.before(call))
                signature = LLVM.FunctionType(call.value_type, [LLVM.IntType(64), type.value_type])
                allocate = get!(() -> LLVM.Function(program, "new_object", signature), program.functions, "new_object")
                replace_uses!(call, call!(builder, signature, allocate, [bytes, type]))
            end
        elseif !occursin("write_barrier", name)
            continue
        end
        erase!(call)
        changed = true
    end
    return changed
end
called_name(inst) = ""
called_name(call::LLVM.CallInst) = (f = call.called_operand; f isa LLVM.Function ? f.name : "")

# ## What only Julia's own runtime needs

# Notes for the garbage collector, and the places where a `try` begins and ends.
const NOTHING_TO_DO = ["julia.push_gc_frame", "julia.pop_gc_frame", "julia.safepoint", "ijl_gc_queue_root",
                       "ijl_enter_handler", "ijl_pop_handler", "ijl_pop_handler_noexcept"]

function remove_collection!(program)
    calls(name) = [inst for f in program.functions for block in f.blocks for inst in block.instructions if called_name(inst) == name]
    for name in NOTHING_TO_DO
        foreach(erase!, calls(name))
    end
    for name in ["__sigsetjmp", "ijl_excstack_state"], call in calls(name)
        replace_uses!(call, LLVM.null(call.value_type)); erase!(call)
    end
    ## The list of objects that a function uses. Code after a `try` reads it, and otherwise the optimizer removes it.
    @dispose builder = IRBuilder() begin
        for (name, make) in ["julia.new_gc_frame" => (count,) -> alloca!(builder, LLVM.ArrayType(LLVM.PointerType(), convert(Int, count))),
                             "julia.get_gc_frame_slot" => (frame, i) -> gep!(builder, LLVM.PointerType(), frame, [i])], call in calls(name)
            position!(builder, LLVM.before(call))
            replace_uses!(call, make(call.arguments...)); erase!(call)
        end
    end
    for call in calls("julia.get_pgcstack")
        replace_uses!(call, task_variable!(program)); erase!(call)
    end
    ## Julia looks up the functions of C by name when the code runs. Here the linker does it.
    for call in calls("ijl_load_and_lookup")
        name = String(chopsuffix(String(call.arguments[2].initializer), "\0"))
        f = haskey(program.functions, name) ? program.functions[name] : LLVM.Function(program, name, LLVM.FunctionType(LLVM.VoidType()))
        for use in collect(call.uses)
            use.user isa LLVM.StoreInst || continue
            variable = use.user.pointer_operand
            erase!(use.user)
            replace_loads!(variable, f)
        end
        replace_uses!(call, f); erase!(call)
    end
    for variable in program.globals
        startswith(variable.name, "jlplt_") && replace_loads!(variable, variable.initializer)
    end
    return
end
function replace_loads!(variable, f)
    for use in collect(variable.uses)
        use.user isa LLVM.LoadInst || continue
        replace_uses!(use.user, f); erase!(use.user)
    end
end
function task_variable!(program)
    haskey(program.globals, "no_task") && return program.globals["no_task"]
    task = LLVM.GlobalVariable(program, LLVM.ArrayType(LLVM.IntType(64), 32), "no_task")
    task.initializer = LLVM.null(task.global_value_type)
    task.linkage = LLVM.Linkage.Internal
    return task
end

function simplify!(program)
    @dispose passes = PassBuilder() begin
        ## An argument that a function never reads goes. So an object that Julia passes along but that nobody reads, such as the plot in
        ## one of Makie's functions, stays out of the file. Calls stay calls: LLVM would misread the runtime's code within Julia's, because
        ## both describe the same memory in different ways.
        add!(passes, IPSCCPPass())
        add!(passes, CGSCCPassManager()) do group
            add!(group, ArgumentPromotionPass())
        end
        add!(passes, DeadArgumentEliminationPass())
        add!(passes, FunctionPassManager()) do each
            for pass in [SimplifyCFGPass(), SROAPass(), InstCombinePass(), GVNPass(), DSEPass(), SimplifyCFGPass(), InstCombinePass()]
                add!(each, pass)
            end
        end
        add!(passes, GlobalDCEPass())
        run!(passes, program)
    end
end

# ## Code that can only end in an error
#
# An error ends the calculation, so nobody sees what the code before it did, such as writing the message:
#
#     block 1 ──▶ block 2 ──▶ returns
#        └──────▶ block 3 (writes a message) ──▶ throws        block 3 becomes: end the calculation
#
# Most objects and most of Julia's library in a program serve such messages. `ends` has the names of the functions that end the
# calculation, and gets those of the program that always call one of them. Returns whether anything changed.
function drop_errors!(program, ends)
    bodies = [f for f in program.functions if !LLVM.isdeclaration(f)]
    ends_here(block) = any(inst -> called_name(inst) in ends, block.instructions)
    dropped, changed = Dict{LLVM.Function, Vector{BasicBlock}}(), true
    while changed # A function that never returns ends the functions that call it.
        changed = false
        for f in bodies
            f.name in ends && continue
            returning = Set(block for block in f.blocks if last(block.instructions) isa LLVM.RetInst && !ends_here(block))
            grown = true
            while grown
                more = [block for block in f.blocks if !(block in returning) && !ends_here(block) && any(in(returning), last(block.instructions).successors)]
                union!(returning, more)
                grown = !isempty(more)
            end
            dropped[f] = [block for block in f.blocks if !(block in returning)]
            f.entry in returning || (push!(ends, f.name); changed = true)
        end
    end
    trap = LLVM.Function(program, LLVM.Intrinsic("llvm.trap"))
    found = false
    @dispose builder = IRBuilder() begin
        for (f, blocks) in dropped, block in blocks
            any(inst -> called_name(inst) == "llvm.trap", block.instructions) && continue
            first(block.instructions) isa LLVM.UnreachableInst && continue
            start = first(inst for inst in block.instructions if !(inst isa LLVM.PHIInst))
            ## `simplify!` removes what follows.
            position!(builder, LLVM.before(start))
            call!(builder, trap.function_type, trap, LLVM.Value[])
            found = true
        end
    end
    return found
end

# Julia calls functions of C through a type with any number of arguments. WebAssembly checks the type, so each call gets its own.
function fix_calls!(program)
    @dispose builder = IRBuilder() begin
        for f in program.functions, block in f.blocks, call in collect(block.instructions)
            call isa LLVM.CallInst && !(call.called_operand isa LLVM.InlineAsm) || continue
            startswith(called_name(call), "llvm.") && continue
            call.tailcall = false
            arguments = collect(call.arguments)
            signature = LLVM.FunctionType(call.value_type, LLVM.LLVMType[argument.value_type for argument in arguments])
            called = call.called_operand
            isvararg(call.called_type) || (called isa LLVM.Function && called.function_type != signature) || continue
            position!(builder, LLVM.before(call))
            new = call!(builder, signature, called, arguments)
            replace_uses!(call, new)
            erase!(call)
        end
    end
    return
end

# ## What is missing
#
# A function that the runtime lacks ends the calculation. Most of them only make the message of an error.
const ERRORS = ["ijl_throw", "ijl_rethrow", "jl_argument_error", "ijl_bounds_error_int", "ijl_bounds_error_unboxed_int", "ijl_type_error",
                "ijl_undefined_var_error", "jl_f_throw_methoderror", "exit"]

"The missing functions that the functions with these names may call, also through others."
function missing_names(program, names)
    reached = collect(names)
    for name in reached, block in program.functions[name].blocks, inst in block.instructions
        called = called_name(inst)
        called == "" || called in reached || push!(reached, called)
    end
    return filter(name -> LLVM.isdeclaration(program.functions[name]) && !startswith(name, "llvm.") && !(name in PROVIDED), reached)
end
# The linker gives a function of `choices` another name, such as `ijl_apply_generic.12`, if the program already calls it.
function use_choice!(program, name)
    for f in collect(program.functions)
        occursin(Regex("^$name\\.\\d+\$"), f.name) && haskey(program.functions, name) || continue
        called = program.functions[name]
        called.name = ""
        f.name = name
        replace_uses!(called, f)
        erase!(called)
    end
    return
end
function end_missing!(program)
    missing_functions = [f for f in program.functions if LLVM.isdeclaration(f) && !startswith(f.name, "llvm.")]
    for old in collect(missing_functions)
        ## The type of the first call is the type of the function.
        uses = [use.user for use in old.uses if use.user isa LLVM.CallInst && use.user.called_operand == old]
        name = old.name
        f = isempty(uses) || uses[1].called_type == old.function_type ? old : (old.name = ""; LLVM.Function(program, name, uses[1].called_type))
        f == old || (replace_uses!(old, f); erase!(old))
        @dispose builder = IRBuilder() begin
            position!(builder, LLVM.at_end(BasicBlock(f, "entry")))
            trap = LLVM.Function(program, LLVM.Intrinsic("llvm.trap"))
            call!(builder, trap.function_type, trap, LLVM.Value[])
            unreachable!(builder)
        end
        f.linkage = LLVM.Linkage.Internal
    end
    return
end

# ## Compiling

const VARIABLES = """
    target triple = "wasm32-unknown-unknown"
    @next_free = hidden global <{ ptr, i32 }> <{ ptr @__heap_base, i32 0 }>, align 8
    @__heap_base = external hidden global i8
    declare i32 @llvm.wasm.memory.grow.i32(i32, i32)
    declare i32 @llvm.wasm.memory.size.i32(i32)
    define hidden i32 @grow_memory(i32 %pages) {
      %page = call i32 @llvm.wasm.memory.grow.i32(i32 0, i32 %pages)
      ret i32 %page
    }
    define hidden i32 @memory_pages() {
      %pages = call i32 @llvm.wasm.memory.size.i32(i32 0)
      ret i32 %pages
    }
    define hidden ptr @heap_start() { ret ptr @__heap_base }"""

# Numbers of 128 bits, with which Julia prints numbers. WebAssembly has none, so the compiler calls functions for them. StaticCompiler
# has those for division and shifts, and this one multiplies, in halves of 32 bits.
const MULTIPLY = """
    define hidden i128 @__multi3(i128 %a, i128 %b) {
      %a.low = trunc i128 %a to i64
      %b.low = trunc i128 %b to i64
      %a.shifted = lshr i128 %a, 64
      %b.shifted = lshr i128 %b, 64
      %a.high = trunc i128 %a.shifted to i64
      %b.high = trunc i128 %b.shifted to i64
      %a0 = and i64 %a.low, 4294967295
      %a1 = lshr i64 %a.low, 32
      %b0 = and i64 %b.low, 4294967295
      %b1 = lshr i64 %b.low, 32
      %p00 = mul i64 %a0, %b0
      %p01 = mul i64 %a0, %b1
      %p10 = mul i64 %a1, %b0
      %p11 = mul i64 %a1, %b1
      %c0 = lshr i64 %p00, 32
      %p10.low = and i64 %p10, 4294967295
      %m0 = add i64 %p01, %c0
      %m1 = add i64 %m0, %p10.low
      %m1.high = lshr i64 %m1, 32
      %p10.high = lshr i64 %p10, 32
      %h0 = add i64 %p11, %m1.high
      %h1 = add i64 %h0, %p10.high
      %x0 = mul i64 %a.high, %b.low
      %x1 = mul i64 %a.low, %b.high
      %h2 = add i64 %h1, %x0
      %high = add i64 %h2, %x1
      %low = mul i64 %a.low, %b.low
      %wide.low = zext i64 %low to i128
      %wide.high = zext i64 %high to i128
      %high.shifted = shl i128 %wide.high, 64
      %product = or i128 %high.shifted, %wide.low
      ret i128 %product
    }"""

const LIBRARIES = [StaticCompiler.LINUX_INT128_BUILTINS, StaticCompiler.LINUX_INT128_SHIFT_BUILTINS, StaticCompiler.LINUX_INT128_FLOAT_BUILTINS, MULTIPLY]
"The functions that `compile_for_page` adds at the end."
const PROVIDED = Set(String(name[1]) for code in [VARIABLES; LIBRARIES] for name in eachmatch(r"define [^@]*@([\w.]+)", code))

"""
    compile_for_page(path, [(f, Tuple{…}), …])

Write the functions to the WebAssembly file `path`. Returns the names of the functions of Julia's runtime that the code may call and
that are missing: a call of one of them ends the calculation.

A page calls `free_all()`, then `take_memory(bytes)` for each list of arguments or results, and then the function. When a function
ends the calculation, the page gets a `WebAssembly.RuntimeError`, and can go on with the next call.

- Julia has to find the types of all values in the function while it compiles. Code that makes a type or chooses a method when it
  runs ends the calculation. One example is Makie's automatic labels with raised exponents. If the function always gets there, this
  function throws an error.
- `choices` are functions that stand in for the choice of a method at run time (see choices.jl).
- An error always ends the calculation, also within a `try`.
- A function can't keep a vector or a text for its next call, because `free_all` gives back all memory.
"""
function compile_for_page(path, functions; debug = false, choices = [])
    left_out = String[]
    function finish!(program)
        values = Dict{UInt, Any}(UInt(pointer_from_objref(Memory{UInt8})) => Memory{UInt8})
        for x in (true, false, nothing)
            values[UInt(ccall(:jl_value_ptr, Ptr{Cvoid}, (Any,), x))] = x
        end
        foreach(relocations -> merge!(values, relocations.resolved), RELOCATIONS)
        foreach(((f, _),) -> use_choice!(program, string(nameof(f))), choices)
        remove_collection!(program)
        simplify!(program)
        ends = Set(ERRORS)
        while drop_errors!(program, ends) | read_types!(program, values)
            simplify!(program)
        end
        ## What is left are the missing functions that do more than write the message of an error.
        append!(left_out, setdiff(missing_names(program, [string(nameof(f)) for (f, _) in functions]), ERRORS))
        union!(ends, left_out)
        while drop_errors!(program, ends)
            simplify!(program)
        end
        for (f, _) in functions
            string(nameof(f)) in ends && error("`$(nameof(f))` always ends with an error in a page. It calls ", join(left_out, ", "), ".")
        end
        fix_calls!(program)
        objects = move_objects!(program, values)
        widen_pointers!(program)
        move_variables!(objects)
        write_lists!(objects)
        isempty(UNKNOWN) || @error "The code has addresses that belong to no known object" UNKNOWN
        LLVM.link!(program, parse(LLVM.Module, VARIABLES))
        for code in LIBRARIES
            library = parse(LLVM.Module, code)
            library.triple = program.triple
            foreach(f -> LLVM.isdeclaration(f) || (f.linkage = LLVM.Linkage.WeakODR), library.functions)
            LLVM.link!(program, library)
        end
        end_missing!(program)
        debug && write("program.ll", string(program))
        run!(GlobalDCEPass(), program)
        LLVM.verify(program)
    end
    empty!(RELOCATIONS)
    ## The first 65536 bytes stay free of variables: `free_all` writes the names of types there.
    exports = ["--export=$(nameof(f))" for (f, _) in [functions; (Runtime.take_memory, 0); (Runtime.free_all, 0)]]
    debug || push!(exports, "--strip-all")
    target = StaticTarget("wasm32-unknown-unknown"; toolchain = LLDToolchain(:wasm; flags = `$exports --global-base=65536 --unresolved-symbols=report-all`), retarget = true)
    params = PageParams()
    ## StaticCompiler warns about each address of an object, which `move_objects!` replaces.
    built = with_logger(ConsoleLogger(stderr, Error)) do
        compile_executable([Runtime.LIBRARY; choices; functions], mktempdir(), "page"; target, params, llvm_finalize = finish!)
    end
    cp(built, path; force = true)
    return left_out
end
