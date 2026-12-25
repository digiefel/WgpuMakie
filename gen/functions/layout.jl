# # The layout of a figure
#
# Makie's package GridLayoutBase calculates where each axis, colorbar and legend of a figure goes. Its code notifies one object after
# another: the size of the figure changes, so the grid gives each block a new rectangle, and an axis fits its drawing area into its own.
# `layout_function` makes one function of all that, for one finished figure:
#
#     size of the figure ─────────────▶ ┌────────────────┐ ──▶ rectangle of each block
#     space for the labels ───────────▶ │ GridLayoutBase │
#     of each block                     └────────────────┘ ──▶ drawing area of each `Axis`
#
# The space for the labels depends on the ticks and on the sizes of the letters. Nothing here calculates it.
const GridLayoutBase = Makie.GridLayoutBase
const Observables = Makie.Observables

"""
    layout_function(figure, name)

Returns three values: the layout of `figure` as a function called `name`, the types of its arguments, and the functions for the argument
`choices` of `compile_for_page`. The figure can't be used any more afterwards. The function has two arguments:

- the address of the input, in `Float32`: the width and height of the figure, then the space for labels at the left, right, bottom
  and top of each block
- the address for the result: a `Rect2f` for each block, and then a `Rect2i` with the drawing area of each `Axis`

It returns the number of bytes of the result. The blocks have the order of `blocks_of(figure.layout)`.
"""
function layout_function(figure, name)
    layout = figure.layout
    blocks = [cut_off!(cell) for cell in cells_of(layout)]
    cut_off!(layout)
    areas = [listener.f.area_obs for block in blocks for (_, listener) in block.layoutobservables.computedbbox.listeners]
    give_types!(layout)
    compile_for_each_type!()
    n = length(blocks)
    f = @eval function $name(input::Ptr{Float32}, out::Ptr{UInt8})
        $([:($(block.layoutobservables.protrusions)[] = unsafe_load(Ptr{GridLayoutBase.RectSides{Float32}}(input + 8), $i)) for (i, block) in enumerate(blocks)]...)
        GridLayoutBase.suggestedbboxobservable($layout)[] = GridLayoutBase.BBox(0.0f0, unsafe_load(input, 1), 0.0f0, unsafe_load(input, 2))
        $([:(unsafe_store!(Ptr{Rect2f}(out), $(block.layoutobservables.computedbbox)[], $i)) for (i, block) in enumerate(blocks)]...)
        $([:(unsafe_store!(Ptr{Rect2i}(out + $(16n)), $area[], $i)) for (i, area) in enumerate(areas)]...)
        return Int32($(16n + 32length(areas)))
    end
    types = Tuple{Ptr{Float32}, Ptr{UInt8}}
    return f, types, Base.invokelatest(choices, [Tuple{typeof(f), types.parameters...}], [layout, areas])
end

"The cells with a block in a layout and in the layouts inside it."
cells_of(layout) = reduce(vcat, [cell.content isa GridLayout ? cells_of(cell.content) : [cell] for cell in layout.content]; init = [])
blocks_of(layout) = [cell.content for cell in cells_of(layout)]

# ## Cut the layout off from the figure
#
# All objects of a figure lead to each other. The layout needs only a few of them, and the page gets a copy of each object that the function
# can reach.
function cut_off!(layout::GridLayout)
    layout.parent isa GridLayout || (layout.parent = nothing)
    drop_inputs!(layout.layoutobservables)
    foreach(name -> drop_inputs!(getfield(layout, name)), fieldnames(GridLayout))
    for cell in layout.content
        cell.content isa GridLayout && cut_off!(cell.content)
    end
    return
end
"Put a block with nothing but its `layoutobservables` in the place of a block."
function cut_off!(cell::GridLayoutBase.GridContent)
    block = cell.content
    bare = ccall(:jl_new_struct_uninit, Any, (Any,), typeof(block))
    setfield!(bare, :layoutobservables, block.layoutobservables)
    drop_inputs!(block.layoutobservables)
    for name in fieldnames(typeof(block.layoutobservables))
        observable = getfield(block.layoutobservables, name)
        observable isa Observable && filter!(((_, listener),) -> belongs_to_layout(listener), observable.listeners)
    end
    for (_, listener) in block.layoutobservables.computedbbox.listeners, observable in [listener.f.area_obs; listener.args...]
        observable === block.layoutobservables.computedbbox && continue
        empty!(observable.listeners)
        empty!(observable.inputs)
    end
    GridLayoutBase.disconnect_layoutobservables!(cell)
    cell.content = bare
    GridLayoutBase.connect_layoutobservables!(cell)
    return bare
end
drop_inputs!(x) = nothing
drop_inputs!(observable::Observable) = empty!(observable.inputs)
drop_inputs!(x::GridLayoutBase.LayoutObservables) = foreach(name -> drop_inputs!(getfield(x, name)), fieldnames(typeof(x)))

called_by(listener) = listener
called_by(listener::Union{Observables.OnAny, Observables.MapCallback}) = listener.f
"A listener of GridLayoutBase, or the one that calculates the drawing area of an `Axis` (`sceneareanode!` in Makie)."
belongs_to_layout(listener) = (f = called_by(listener); parentmodule(typeof(f)) === GridLayoutBase || fieldnames(typeof(f)) == (:area_obs,))

# ## Types for the callbacks
#
# Observables keeps a callback in fields without types, so that Julia compiles one method for all callbacks. In a page the types have to
# be known, so the copy of the figure gets callbacks with types.
struct TypedCallback{F, R, A} <: Function
    f::F
    result::R
    arguments::A
end
(callback::TypedCallback)(_) = (callback.result[] = callback.f(map(to_value, callback.arguments)...); nothing)
"Put types on all callbacks that `root` leads to."
function give_types!(root)
    seen, todo = Base.IdSet{Any}(), Any[root]
    while !isempty(todo)
        x = pop!(todo)
        (x isa Union{Type, Module, Symbol, String, Task} || isbits(x) || x in seen) && continue
        push!(seen, x)
        if x isa Array
            for i in eachindex(x)
                isassigned(x, i) || continue
                entry = x[i]
                if entry isa Pair && entry[2] isa Observables.MapCallback
                    x[i] = entry[1] => TypedCallback(entry[2].f, entry[2].result, entry[2].args)
                end
                push!(todo, x[i])
            end
        else
            foreach(i -> isdefined(x, i) && push!(todo, getfield(x, i)), 1:nfields(x))
        end
    end
    return
end

"Let Julia compile the methods marked with `@nospecialize` in GridLayoutBase and Observables for each type. This lasts until Julia ends."
function compile_for_each_type!()
    modules = (GridLayoutBase, Observables)
    functions = Any[getglobal(m, name) for m in modules for name in names(m; all = true) if isdefined(m, name)]
    append!(functions, [setindex!, notify, Observables.OnAny(nothing, nothing), Observables.MapCallback(nothing, Observable(1), nothing)])
    for f in functions, method in methods(f)
        parentmodule(method) in modules && setfield!(method, :nospecialize, Int32(0))
    end
    return
end
