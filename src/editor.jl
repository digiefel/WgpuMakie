# The editor of a figure. Grafico makes it, and its docstring of `FigureEditor` says what it does. The tools over a figure call it with what
# the user does: see `tools.jl`, `moving.jl` and `marks.jl`.
#
# A figure made by `Figure(plot)` has an editor, and any other figure has one after
# `Grafico.editor(figure)`. WgpuMakie finds it in the attributes of the figure, so it needs no Grafico.

function _editor(screen)
    (; figure) = screen
    (figure === nothing || !haskey(figure.attributes, :figure_editor)) && return nothing
    return figure.attributes[:figure_editor][]
end

# ── The blocks of the figure ──

_block_bbox_px(block) = (box = block.layoutobservables.computedbbox[]; Float32[minimum(box)..., widths(box)...])

_block_kind(::Makie.Axis3) = "axis3"
_block_kind(::Makie.AbstractAxis) = "axis"
_block_kind(::Makie.Legend) = "legend"
_block_kind(::Makie.Colorbar) = "colorbar"
_block_kind(::Makie.Label) = "label"
_block_kind(block) = nothing

_is_vertical(legend::Makie.Legend) = legend.orientation[] === :vertical
_is_vertical(colorbar::Makie.Colorbar) = colorbar.vertical[]
_is_vertical(label::Makie.Label) = !iszero(label.rotation[])
_is_vertical(block) = false

# The blocks of the figure, and which of them the user can move, as the editor says.
function _extract_layout_meta(screen, figure::Makie.Figure)
    editor = _editor(screen)
    handles = editor === nothing ? Dict("movable" => (), "parents" => Dict(), "splits" => Any[]) :
        editor(Dict{String, Any}("cmd" => "layout_handles"))
    blocks = Dict{String, Any}[]
    for block in figure.content
        kind = _block_kind(block)
        isnothing(kind) && continue
        id = UInt64(objectid(block))
        parent = get(handles["parents"], id, nothing)
        push!(blocks, Dict{String, Any}(
            "block_id" => id,
            "kind" => kind == "axis" && !isnothing(parent) ? "inset" : kind,
            "bbox_px" => _block_bbox_px(block),
            "parent_id" => parent,
            "scene_id" => block isa Makie.AbstractAxis ? UInt64(objectid(block.scene)) : nothing,
            "is_vertical" => _is_vertical(block),
            "movable" => id in handles["movable"],
        ))
    end
    return Dict{String, Any}(
        "figure_size" => Float32[max.(1, Base.size(figure.scene))...],
        "blocks" => blocks,
        "splits" => handles["splits"],
    )
end

# ── The panel ──

# Makie's `events(fig).scroll` gives only the steps of a scroll. While its listeners run, this holds what
# the viewer tells about two fingers on a touchpad: how far down they moved the contents, in points, and
# whether they `:started`, `:moved` or `:ended`. In a browser, which doesn't tell, the phase is `:unknown`.
const FINGERS = Base.ScopedValues.ScopedValue{Union{Nothing, @NamedTuple{phase::Symbol, points::Float64}}}(nothing)

# What Grafico's panel of the plot editor asks of a window. Its file `window.jl` says what each one does. A `Screen` looks for changes only
# while no other task has the lock.
window_services(updated::Observable) = (;
    lock = FIGURE_LOCK, start = Desktop.start_on_main_thread, update_once = change! -> @lock(FIGURE_LOCK, change!()), updated,
    fingers = () -> FINGERS[], moves_scenes = true,
    open = title -> Screen(; title, visible = true, toolbar = false),
)
