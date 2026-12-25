# # Methods that Julia chooses while the code runs
#
# Where Julia doesn't know the type of a value, compiled code calls `ijl_apply_generic`, a function of Julia's runtime that looks for
# the method. A page has no such runtime. But the objects of a finished figure have only a few types. So this file lists the types in the
# figure, follows them through the compiled code, and writes an `ijl_apply_generic` that compares the types and calls the method:
#
#                                                            ┌ content isa Axis     ─▶ determinedirsize(content::Axis, Col(), Inner())
#     determinedirsize(content::Any, Col(), Inner())  ─▶  if ┼ content isa Colorbar ─▶ determinedirsize(content::Colorbar, Col(), Inner())
#                                                            └ any other type       ─▶ end the calculation
#
# The same goes for `getfield`, `tuple` and a few more functions that Julia implements in its runtime.
const CC = Core.Compiler

# ## What is known about a value
#
# Its type, or one of these:
"The value itself: a function, a type, or an object without contents such as `nothing`."
struct Known{x} end
"A list of arguments that Julia passes on, whose entries have the types `T`."
struct Listed{T} end

known(x) = x isa Union{Type, Core.Builtin} || Base.issingletontype(typeof(x)) ? Known{x}() : typeof(x)
known_type(T) = Base.issingletontype(T) ? Known{T.instance}() : T
known_value(::Known{x}) where {x} = x
type_of(::Known{x}) where {x} = Core.Typeof(x)
type_of(T::Type) = T
type_of(::Listed) = Core.SimpleVector
entries(::Listed{T}) where {T} = Any[E <: Known ? E() : E for E in T.parameters]

# ## The types in the figure
"""
The types of the values that `roots` lead to, for each place that can hold more than one type. A place is `(type, field)`, or the
declared type of the entries of a vector or of a union.
"""
function field_types(roots)
    types, seen, todo = Dict{Any, Set{Any}}(), Base.IdSet{Any}(), Any[roots...]
    note(place, x) = push!(get!(Set{Any}, types, place), known(x))
    function note_union(D, x)
        if D isa Union
            note(D, x)
            foreach(P -> x isa P && P isa DataType && note_union(P, x), Base.uniontypes(D))
        elseif D isa DataType && D <: Tuple && !Base.isvatuple(D)
            foreach(i -> note_union(fieldtype(D, i), getfield(x, i)), 1:nfields(x))
        end
    end
    while !isempty(todo)
        x = pop!(todo)
        (x isa Union{Type, Module, Symbol, String, Core.TypeName, Method, Core.MethodInstance, Task} || isbits(x) || x in seen) && continue
        push!(seen, x)
        T = typeof(x)
        if x isa GenericMemory
            for i in eachindex(x)
                isassigned(x, i) || continue
                isconcretetype(eltype(T)) || note(eltype(T), x[i])
                push!(todo, x[i])
            end
        else
            for i in 1:nfields(x)
                isdefined(x, i) || continue
                value, declared = getfield(x, i), fieldtype(T, i)
                note_union(declared, value)
                isconcretetype(declared) || note((T, fieldname(T, i)), value)
                push!(todo, value)
            end
        end
    end
    return types
end

# ## The calls
"The functions of Julia's runtime that do the work of these functions if a type is unknown."
const RUNTIME_NAMES = Dict{Any, String}(
    getfield => "jl_f_getfield", setfield! => "jl_f_setfield", tuple => "jl_f_tuple", fieldtype => "jl_f_fieldtype",
    invokelatest => "jl_f_invokelatest", Core._apply_iterate => "jl_f__apply_iterate",
)
const MOST_COMBINATIONS = 400 # A call with more combinations of types ends the calculation.
const MOST_CASES = 3000

"A case is a vector: what is known about the function and about each argument of a call."
struct Choices
    fields::Dict{Any, Set{Any}}
    cases::Dict{Vector{Any}, Any} # The value is the type of the result.
    results::Dict{Any, Any}       # What is known about the result of each method that was read.
    seen::Set{Any}
end

"All cases for these lists of possible types, or `nothing` if one is unknown or there are too many."
function combinations(lists)
    any(isnothing, lists) && return nothing
    prod(length, lists; init = 1) > MOST_COMBINATIONS && return nothing
    return [collect(Any, case) for case in vec(collect(Iterators.product(lists...)))]
end

"The types that a value of the type `T` can have. For a large union, those that occur in the figure."
function expand(c::Choices, T)
    if T isa Union
        parts = Base.uniontypes(T)
        return length(parts) > 2 && haskey(c.fields, T) ? Any[type_of(k) for k in c.fields[T]] : reduce(vcat, [expand(c, P) for P in parts])
    end
    if T isa DataType && T <: Tuple && T !== Tuple && !isconcretetype(T) && !Base.isvatuple(T)
        cases = combinations([expand(c, P) for P in T.parameters])
        isnothing(cases) || return Any[Tuple{case...} for case in cases]
    end
    return Any[T]
end

"The code of a method as the compiler for the page sees it, with the replacements of `@override`."
function typed_code(signature)
    target = StaticTarget("wasm32-unknown-unknown"; toolchain = LLDToolchain(:wasm), retarget = true)
    config = StaticCompiler.static_job(identity, Tuple{Int64}, "page"; target, params = PageParams()).config
    world = Base.get_world_counter()
    job = GPUCompiler.CompilerJob(GPUCompiler.methodinstance(typeof(identity), Tuple{Int64}, world), config, world)
    return Base.code_typed_by_type(signature; optimize = true, world, interp = GPUCompiler.get_interpreter(job))
end

"Which statements can still lead to a result. The others only write the message of an error."
function leads_to_result(code)
    n = length(code.code)
    useful, changed = falses(n + 1), true
    while changed
        changed = false
        for i in n:-1:1
            s = code.code[i]
            now = s isa Core.ReturnNode ? isdefined(s, :val) :
                s isa Core.GotoNode ? useful[s.label] :
                s isa Core.GotoIfNot ? useful[s.dest] || useful[i + 1] :
                code.ssavaluetypes[i] !== Union{} && useful[i + 1]
            now && !useful[i] && (useful[i] = changed = true)
        end
    end
    return useful
end

# ### What is known about a value in the code
struct Reader
    choices::Choices
    code::Core.CodeInfo
end
const DEEPEST = 12 # how many statements back to look

declared_type(r::Reader, x::Core.SSAValue) = CC.widenconst(r.code.ssavaluetypes[x.id])
declared_type(r::Reader, x::Core.Argument) = CC.widenconst(r.code.slottypes[x.n])
declared_type(::Reader, x::QuoteNode) = Core.Typeof(x.value)
declared_type(::Reader, x) = Core.Typeof(x)

"What can be known about the value of `x`: a list of possibilities, or `nothing`."
possible(::Reader, x, depth = 0) = Any[known(x)]
possible(::Reader, x::Core.SlotNumber, depth = 0) = nothing
possible(::Reader, x::QuoteNode, depth = 0) = Any[x.value isa Symbol ? Known{x.value}() : known(x.value)]
possible(::Reader, x::GlobalRef, depth = 0) = isdefined(x.mod, x.name) ? Any[known(getglobal(x.mod, x.name))] : nothing
possible(r::Reader, x::Core.Argument, depth = 0) = possible_for_type(r.choices, declared_type(r, x))
function possible(r::Reader, x::Core.SSAValue, depth = 0)
    T = declared_type(r, x)
    T !== Core.SimpleVector && T isa DataType && isconcretetype(T) && return Any[known_type(T)]
    depth > DEEPEST && return nothing
    s = r.code.code[x.id]
    found = s isa Core.PiNode ? possible(r, s.val, depth + 1) :
        s isa Core.PhiNode ? together([possible(r, s.values[i], depth + 1) for i in eachindex(s.values) if isassigned(s.values, i)]) :
        s isa Expr && s.head === :call ? possible_results(r, s, depth + 1) :
        s isa Expr && s.head === :invoke ? get(r.choices.results, invoked(s), nothing) : nothing
    isnothing(found) && return possible_for_type(r.choices, T)
    return filter(k -> k isa Known || type_of(k) <: T, found)
end
together(lists) = any(isnothing, lists) ? nothing : unique(reduce(vcat, lists; init = Any[]))

function possible_for_type(c::Choices, T)
    isconcretetype(T) && return Any[known_type(T)]
    T isa DataType && T.name === Type.body.name && !(T.parameters[1] isa TypeVar) && return Any[Known{T.parameters[1]}()]
    parts = expand(c, T)
    all(isconcretetype, parts) && return Any[known_type(P) for P in parts]
    T !== Any && haskey(c.fields, T) && return collect(c.fields[T])
    T isa Union && return nothing
    ## All types in the figure that fit. For `Any`, these are all of them.
    inside = unique(k for (_, types) in c.fields for k in types if k isa Type && k <: T)
    return isempty(inside) ? nothing : inside
end

"What can be known about the result of the call `s`."
function possible_results(r::Reader, s::Expr, depth)
    f = possible(r, s.args[1], depth)
    f == [Known{getfield}()] && s.args[3] isa Union{QuoteNode, Int} && return possible_contents(r, s.args[2], s.args[3], depth)
    cases = combinations([possible(r, x, depth) for x in s.args])
    isnothing(cases) && return nothing
    if f == [Known{Core.svec}()]
        return Any[Listed{Tuple{[k isa Known ? typeof(k) : k for k in case[2:end]]...}}() for case in cases]
    elseif f == [Known{tuple}()]
        return unique(Any[known_type(Tuple{type_of.(case[2:end])...}) for case in cases])
    end
    found = unique(reduce(vcat, [results_of(r.choices, case) for case in cases if haskey(r.choices.cases, case)]; init = Any[]))
    return isempty(found) ? nothing : found
end
function possible_contents(r::Reader, owner, field, depth)
    owners = possible(r, owner, depth)
    isnothing(owners) && return nothing
    found = Any[]
    for T in type_of.(owners)
        name = field isa QuoteNode ? field.value : field
        (name isa Int ? name <= fieldcount(T) : hasfield(T, name)) || continue
        parts = expand(r.choices, fieldtype(T, name))
        name isa Int && !(T <: Tuple) && (name = fieldname(T, name))
        append!(found, all(isconcretetype, parts) ? known_type.(parts) : get(r.choices.fields, (T, name), ()))
    end
    return isempty(found) ? nothing : unique(found)
end

# ### Follow the calls
invoked(s::Expr) = (target = s.args[1]; (target isa Core.CodeInstance ? target.def : target).specTypes)

"Read the method for `signature` and all that it calls, and add the cases."
function read_method!(c::Choices, signature)
    signature in c.seen && return
    push!(c.seen, signature)
    for (code, _) in typed_code(signature)
        code isa Core.CodeInfo || continue
        r = Reader(c, code)
        results = together([possible(r, s.val) for s in code.code if s isa Core.ReturnNode && isdefined(s, :val)])
        isnothing(results) || (c.results[signature] = results)
        useful = leads_to_result(code)
        for (i, s) in enumerate(code.code)
            s isa Expr && useful[i] || continue
            s.head === :invoke && read_method!(c, invoked(s))
            s.head === :call && needs_choice(r, s) || continue
            cases = combinations([possible(r, x) for x in s.args])
            isnothing(cases) || foreach(case -> add_case!(c, case), cases)
        end
    end
    return
end
"Whether Julia's runtime does the work of the call `s`."
function needs_choice(r::Reader, s::Expr)
    f = possible(r, s.args[1])
    !isnothing(f) && length(f) == 1 && f[1] isa Known && known_value(f[1]) isa Core.Builtin || return true
    f = known_value(f[1])
    haskey(RUNTIME_NAMES, f) || return false
    f in (getfield, setfield!, fieldtype) && return !isconcretetype(declared_type(r, s.args[2]))
    f === tuple && return !all(x -> isconcretetype(declared_type(r, x)), s.args[2:end])
    return true
end
function add_case!(c::Choices, case)
    haskey(c.cases, case) && return
    f, T = caller(case)
    signature = Tuple{typeof(f), T.parameters...}
    code = typed_code(signature)
    c.cases[case] = isempty(code) ? Union{} : code[1][2]
    ends(c, case) || Base.invokelatest(read_method!, c, signature)
    return
end
"No method takes these types."
ends(c::Choices, case) = c.cases[case] === Union{}
function results_of(c::Choices, case)
    ends(c, case) && return Any[]
    f, T = caller(case)
    return get(() -> Any[known_type(P) for P in expand(c, c.cases[case])], c.results, Tuple{typeof(f), T.parameters...})
end

"A function that makes the call of this case, with the known values in place, and the types of its arguments."
caller(case) = get!(() -> make_caller(case), CALLERS, case)
const CALLERS = Dict{Vector{Any}, Any}()
function make_caller(case)
    names, types = Symbol[], Any[]
    given(x::Known) = QuoteNode(known_value(x))
    given(x::Listed) = Expr(:tuple, given.(entries(x))...)
    given(T::Type) = (push!(names, Symbol(:x, length(names) + 1)); push!(types, T); names[end])
    f, arguments = case[1] isa Known ? known_value(case[1]) : nothing, given.(case)
    if f === invokelatest
        call = :($(arguments[2])($(arguments[3:end]...)))
    elseif f === Core._apply_iterate && case[3] === Known{invokelatest}()
        call = :(call_first($(arguments[4]), $(arguments[5])))
    elseif f === Core._apply_iterate
        call = :($(arguments[3])($([:($list...) for list in arguments[4:end]]...)))
    else
        call = :($(arguments[1])($(arguments[2:end]...)))
    end
    return @eval(($(names...),) -> $call), Tuple{types...}
end
@inline call_first(first, rest) = first[1](Base.tail(first)..., rest...)

# ## The functions that choose
"""
    choices(signatures, roots)

The functions that choose between methods in the code of `signatures`, for the argument `choices` of `compile_for_page`. `roots` are the
objects that the code can reach.
"""
function choices(signatures, roots)
    c = Choices(field_types(roots), Dict(), Dict(), Set())
    count = -1
    while length(c.cases) > count # A new case can make more known about the calls that were read before.
        count = length(c.cases)
        count > MOST_CASES && error("The types in the figure lead to more than $MOST_CASES calls.")
        empty!(c.seen)
        foreach(signature -> read_method!(c, signature), signatures)
        for case in collect(keys(c.cases))
            ends(c, case) && continue
            f, T = caller(case)
            Base.invokelatest(read_method!, c, Tuple{typeof(f), T.parameters...})
        end
    end
    groups = Dict{String, Vector{Any}}("ijl_apply_generic" => [])
    for case in keys(c.cases)
        ends(c, case) && continue
        name = case[1] isa Known ? get(RUNTIME_NAMES, known_value(case[1]), "ijl_apply_generic") : "ijl_apply_generic"
        push!(get!(Vector{Any}, groups, name), case)
        ## Julia compiles `invokelatest(f, x)` as an ordinary call of `f`.
        name == "jl_f_invokelatest" && !haskey(c.cases, case[2:end]) && push!(groups["ijl_apply_generic"], case[2:end])
    end
    return [chooser(name, cases) for (name, cases) in groups]
end

is(value, x::Known) = :($value === $(QuoteNode(known_value(x))))
is(value, T::Type) = :($value isa $T)
is(value, x::Listed) = :(list_length($value) == $(length(entries(x))) && $([is(:(list_entry($value, $i)), E) for (i, E) in enumerate(entries(x))]...))
arguments_for(value, ::Known) = []
arguments_for(value, T::Type) = [:($value::$T)]
arguments_for(value, x::Listed) = reduce(vcat, [arguments_for(:(list_entry($value, $i)), E) for (i, E) in enumerate(entries(x))]; init = [])
@inline list_length(@nospecialize(list)) = unsafe_load(Ptr{Int}(ccall(:jl_value_ptr, Ptr{Cvoid}, (Any,), list)))
@inline list_entry(@nospecialize(list), i) = unsafe_load(Ptr{Any}(ccall(:jl_value_ptr, Ptr{Cvoid}, (Any,), list)), i + 1)

"The function `name` of Julia's runtime for these cases, and the types of its arguments."
function chooser(name, cases)
    ## The runtime gets the function apart from its arguments. For a builtin it is already known.
    first_value = name == "ijl_apply_generic" ? 1 : 2
    tests = map(cases) do case
        values = [i == 1 ? :called : :(unsafe_load(arguments, $(i - 1))) for i in eachindex(case)]
        checks = [is(values[i], case[i]) for i in first_value:length(case)]
        given = reduce(vcat, arguments_for.(values, case))
        test = foldr((a, b) -> :($a && $b), [:(count == $(length(case) - 1)); checks])
        ## Without the barrier, Julia could put the result on the stack, where the caller can't use it.
        :($test && return Base.compilerbarrier(:type, @noinline $(caller(case)[1])($(given...))))
    end
    f = @eval function $(Symbol(name))(f::Ptr{Cvoid}, arguments::Ptr{Any}, count::UInt32)
        $(first_value == 1 ? :(called = unsafe_pointer_to_objref(f)) : nothing)
        $(tests...)
        Runtime.end_calculation()
    end
    return f, Tuple{Ptr{Cvoid}, Ptr{Any}, UInt32}
end
