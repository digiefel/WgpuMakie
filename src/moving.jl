# # Moving the parts of a figure
#
# Of a figure with an editor of Grafico, the user can drag a legend, a color bar, an inset or a whole plot to another place, and the
# border between two plots:
#
#     the user drags the legend            Grafico lays the figure out        the user lets go
#     over the left plot                   for that place
#     ┌──────┐ ┌──────┐ ┌───┐              ┌───┬────────┐ ┌─────────┐          change_layout, an edit that undo takes back
#     │ ┌┄┄┄┐│ │      │ │ A │   preview    │ A │        │ │         │
#     │ ┆ A ┆│ │      │ │ B │ ───────────▶ │ B │        │ │         │ ───────▶ and the plot, or its code, keeps the new place
#     │ └┄┄┄┘│ │      │ └───┘              ├───┘        │ │         │
#     └──────┘ └──────┘                    └────────────┘ └─────────┘
#
# This file reads from the pointer what the user drags and where to. Grafico's editor does the rest: `layout_handles` says what
# can move, `preview_layout` where all blocks would be after a change, and `change_layout` makes the change.

"A block of the figure, such as a plot or a legend: `box` is where it is, and `parent` is the plot around an inset or a legend."
struct BlockBox
    id::UInt64
    kind::Symbol
    box::Rect2f
    parent::Union{Nothing, UInt64}
    is_vertical::Bool
    movable::Bool
end
is_plot(block::BlockBox) = block.kind in (:axis, :axis3)

"The border between two columns or two rows of plots, `at` in the direction in which it moves, and `span` along itself."
struct Divider
    grid::UInt64
    is_vertical::Bool
    index::Int
    start::Float32
    at::Float32
    stop::Float32
    gap::Float32
    span::NTuple{2, Float32}
end
"The direction in which the divider moves: 1 for x and 2 for y."
direction(divider::Divider) = divider.is_vertical ? 1 : 2

"What the user can move in a figure, whose size is `size`."
struct Layout
    size::Vec2f
    blocks::Vector{BlockBox}
    dividers::Vector{Divider}
end

function read_layout(screen)
    (isnothing(_editor(screen)) || isnothing(screen.figure)) && return Layout(Vec2f(1), BlockBox[], Divider[])
    known = Base.invokelatest(_extract_layout_meta, screen, screen.figure)
    blocks = [BlockBox(b["block_id"], Symbol(b["kind"]), Rect2f(b["bbox_px"]...), b["parent_id"], b["is_vertical"], b["movable"]) for b in known["blocks"]]
    dividers = [Divider(s["grid_id"], s["is_vertical"], s["index"], s["start_px"], s["pos_px"], s["stop_px"], s["gap_px"], (s["span_min_px"], s["span_max_px"])) for s in known["splits"]]
    return Layout(Vec2f(known["figure_size"]...), blocks, dividers)
end

# ## What the user drags

# Each kind of drag has `grab_box`, the box under the pointer; `command_of`, the edit that a drop makes, or nothing; and
# `boxes_after`, the new boxes of the blocks that this edit moves. `from` is where the user pressed the button, and `to` where the
# pointer is. The text and shapes that the user added move too: see `marks.jl`.
abstract type Grab end
struct MoveBlock <: Grab
    block::BlockBox
end
"A drag of the corner of an inset. `ends` says for x and for y whether the corner is at the end of the box."
struct ResizeInset <: Grab
    block::BlockBox
    parent::BlockBox
    ends::NTuple{2, Bool}
end
struct MoveDivider <: Grab
    divider::Divider
end

const CORNER_REACH = 10
const DIVIDER_REACH = 7
const GRIP_SIZE = Vec2f(30, 10)

corners(box) = [(ends, Point2f(ntuple(i -> ends[i] ? maximum(box)[i] : minimum(box)[i], 2))) for ends in ((false, false), (true, false), (true, true), (false, true))]
# A plot moves by a grip on its upper edge, because a drag inside it zooms.
function grip_box(layout::Layout, block)
    box = block.box
    return Rect2f(minimum(box)[1] + (widths(box)[1] - GRIP_SIZE[1]) / 2, min(maximum(box)[2] - GRIP_SIZE[2] / 2, layout.size[2] - GRIP_SIZE[2]), GRIP_SIZE...)
end

# What a press at `place` drags, or nothing. The smallest things come first.
function grab_at(layout::Layout, place)
    movable = filter(block -> block.movable, layout.blocks)
    insets = filter(block -> block.kind === :inset, movable)
    for block in insets, (ends, corner) in corners(block.box)
        parent = findfirst(other -> other.id == block.parent, layout.blocks)
        !isnothing(parent) && norm(corner - place) <= CORNER_REACH && return ResizeInset(block, layout.blocks[parent], ends)
    end
    others = filter(block -> !is_plot(block) && block.kind !== :inset, movable)
    for block in [insets; others]
        place in block.box && return MoveBlock(block)
    end
    for block in movable
        is_plot(block) && place in grip_box(layout, block) && return MoveBlock(block)
    end
    for divider in layout.dividers
        i = direction(divider)
        abs(place[i] - divider.at) <= DIVIDER_REACH && divider.span[1] <= place[3 - i] <= divider.span[2] && return MoveDivider(divider)
    end
    return nothing
end

grab_box(grab::MoveBlock, from, to) = grab.block.box + Vec2f(to - from)
# The other corner stays, and the inset stays inside its plot.
function grab_box(grab::ResizeInset, from, to)
    box, around = grab.block.box, grab.parent.box
    low, high = collect(minimum(box)), collect(maximum(box))
    for i in 1:2
        smallest = 0.1f0 * widths(around)[i]
        moved = to[i] - from[i]
        if grab.ends[i]
            high[i] = max(min(high[i] + moved, maximum(around)[i]), low[i] + smallest)
        else
            low[i] = min(max(low[i] + moved, minimum(around)[i]), high[i] - smallest)
        end
    end
    return Rect2f(low..., (high .- low)...)
end
function grab_box(grab::MoveDivider, from, to)
    divider, (_, at) = grab.divider, share_at(grab.divider, to)
    across, along = (at - 1, 2), (divider.span[1], divider.span[2] - divider.span[1])
    return divider.is_vertical ? Rect2f(across[1], along[1], across[2], along[2]) : Rect2f(along[1], across[1], along[2], across[2])
end

function command_of(grab::MoveBlock, layout::Layout, from, to)
    place = place_of_drop(layout, grab.block, to, grab_box(grab, from, to))
    return isnothing(place) ? nothing : move_block(grab.block, place)
end
command_of(grab::ResizeInset, layout::Layout, from, to) = move_block(grab.block, inside(grab.parent, grab_box(grab, from, to)))
command_of(grab::MoveDivider, layout::Layout, from, to) = change_layout("kind" => "resize_split", "grid_id" => grab.divider.grid,
    "is_vertical" => grab.divider.is_vertical, "index" => grab.divider.index, "share" => share_at(grab.divider, to)[1])
change_layout(change...) = Dict{String, Any}("cmd" => "change_layout", "change" => Dict{String, Any}(change...))
move_block(block, place) = change_layout("kind" => "move_block", "block_id" => block.id, "place" => place)

# The part of the two columns or rows that the first one has when the divider is at `place`, and where the divider then is.
function share_at(divider::Divider, place)
    ## Rows count from the top, so their places get smaller.
    way = sign(divider.stop - divider.start)
    total = max(abs(divider.stop - divider.start) - divider.gap, 1)
    share = clamp(((place[direction(divider)] - divider.start) * way - divider.gap / 2) / total, 0.05f0, 0.95f0)
    return share, divider.start + way * (share * total + divider.gap / 2)
end

# ## Where a block goes

# The places that Grafico knows, for a legend L in a figure with the plots 1 and 2:
#
#     ┌──────────────────────────────┐
#     │ edge: along the whole figure │      A plot can also `swap` with another, when the pointer is in the middle of that one.
#     │   ┌───────┐ │ ┌───────┐ │    │      `beside_all` is along all the plots: the pointer is outside of them, near the place
#     │   │   1   │ │ │   2   │ ◀─ beside      where two of them meet.
#     │   │       │ │ │       │ │    │
#     │   │inside │ │ │       │ │    │
#     │   └───────┘ │ └───────┘ │    │
#     └──────────────────────────────┘
inside(plot, box) = Dict{String, Any}("at" => "inside", "target_id" => plot.id, "bbox_px" => Float32[minimum(box)..., widths(box)...])

# How near the pointer has to be to an edge of the figure to mean that edge.
const EDGE_REACH = 24
# The part of a plot at each of its sides that means that side.
const SIDE_PART = 0.25

distance(box, place) = norm(max.(minimum(box) .- place, place .- maximum(box), 0))
nearest(blocks, place) = isempty(blocks) ? nothing : argmin(block -> distance(block.box, place), blocks)
# The nearest side of a box, and how deep `place` is in the box from there, as a part of its size, or less than 0 outside.
function nearest_side(box, place)
    depth(offset, size) = offset < 0 ? offset : offset / max(size, 1)
    (left, bottom), (right, top), (width, height) = place .- minimum(box), maximum(box) .- place, widths(box)
    return argmin(last, ("left" => depth(left, width), "right" => depth(right, width), "bottom" => depth(bottom, height), "top" => depth(top, height)))
end

# Where `block` goes when the user drops it with the pointer at `place` and its box at `box`, or nothing if it stays.
function place_of_drop(layout::Layout, block::BlockBox, place, box)
    ## A plot with the same box as the block, such as a second y axis, moves along with it.
    plots = filter(other -> is_plot(other) && other.id != block.id && other.box != block.box, layout.blocks)
    plot = nearest(plots, place)
    block.kind === :inset && return isnothing(plot) ? nothing : inside(plot, box)
    if (block.kind === :legend || !isnothing(block.parent)) && !isnothing(plot) && place in plot.box
        return inside(plot, box)
    end
    side, reach = argmin(last, ("left" => place[1], "right" => layout.size[1] - place[1], "bottom" => place[2], "top" => layout.size[2] - place[2]))
    reach < EDGE_REACH && return Dict{String, Any}("at" => "edge", "side" => side)
    isnothing(block.parent) && place in block.box && return nothing

    ## A plot goes beside plots. Another block also goes beside the blocks that are outside of the plots.
    is_beside(other) = !is_plot(other) && other.movable && isnothing(other.parent) && other.id != block.id
    target = nearest(is_plot(block) ? plots : [plots; filter(is_beside, layout.blocks)], place)
    isnothing(target) && return nothing
    if is_plot(target)
        side, depth = nearest_side(target.box, place)
        is_plot(block) && depth > SIDE_PART && return Dict{String, Any}("at" => "swap", "target_id" => target.id)
        is_along_all(plots, target.box, side, place) && return Dict{String, Any}("at" => "beside_all", "side" => side)
    else
        ## A block goes to the left or right of a vertical one, and above or below a horizontal one.
        is_before = place .< minimum(target.box) .+ widths(target.box) ./ 2
        side = target.is_vertical ? (is_before[1] ? "left" : "right") : (is_before[2] ? "bottom" : "top")
    end
    return Dict{String, Any}("at" => "beside", "target_id" => target.id, "side" => side)
end

# Whether a block at a side of a plot goes along all the plots: that side is one of all the plots together, and the pointer is near
# the next plot.
function is_along_all(plots, box, side, place)
    across = side in ("left", "right") ? 1 : 2
    along = 3 - across
    low(i) = minimum(plot -> minimum(plot.box)[i], plots)
    high(i) = maximum(plot -> maximum(plot.box)[i], plots)
    is_outer = side in ("left", "bottom") ? minimum(box)[across] < low(across) + 2 : maximum(box)[across] > high(across) - 2
    part = (place[along] - minimum(box)[along]) / max(widths(box)[along], 1)
    return is_outer && ((minimum(box)[along] > low(along) + 2 && part < SIDE_PART) || (maximum(box)[along] < high(along) - 2 && part > 1 - SIDE_PART))
end

# ## The drag

"A drag of a part of the figure. `boxes` are those of the blocks that a drop now would move, after the drop."
mutable struct Move
    const grab::Grab
    const from::Point2f
    const layout::Layout
    has_moved::Bool
    command::Union{Nothing, Dict{String, Any}}
    boxes::Vector{Rect2f}
end
Move(grab, from, layout) = Move(grab, from, layout, false, nothing, Rect2f[])

function move!(move::Move, screen, to)
    move.has_moved |= norm(to - move.from) >= 4
    move.has_moved || return
    command = command_of(move.grab, move.layout, move.from, to)
    command == move.command && return
    move.command = command
    move.boxes = isnothing(command) ? Rect2f[] : boxes_after(move.grab, screen, move.layout, command)
    return
end

function boxes_after(grab::Grab, screen, layout::Layout, command)
    before, boxes = Dict(block.id => block.box for block in layout.blocks), Rect2f[]
    for (id, box) in only(Base.invokelatest(_editor(screen), Dict{String, Any}("cmd" => "preview_layout", "changes" => [command["change"]])))
        after = Rect2f(box...)
        old = get(before, id, after)
        is_same = maximum(abs, [minimum(after) .- minimum(old); maximum(after) .- maximum(old)]) <= 2
        is_same || push!(boxes, after)
    end
    return boxes
end

# A drop where every block stays makes no edit.
changes_figure(move::Move) = !isnothing(move.command) && !(isempty(move.boxes) && move.command["cmd"] == "change_layout")
drop!(move::Move, screen) = changes_figure(move) && Base.invokelatest(_editor(screen), move.command)

# The outlines and handles to draw for what is under the pointer: the outlines, the handles, and the box of a drag.
function marks_of(layout::Layout, place)
    outlines, handles = Rect2f[], Rect2f[]
    grab = grab_at(layout, place)
    mark!(outlines, handles, layout, grab)
    ## The grip of a plot shows before the pointer is on it.
    plot = findfirst(block -> is_plot(block) && block.movable && place in block.box, layout.blocks)
    isnothing(grab) && !isnothing(plot) && push!(handles, grip_box(layout, layout.blocks[plot]))
    return outlines, handles
end
mark!(outlines, handles, layout, ::Nothing) = nothing
mark!(outlines, handles, layout, grab::MoveDivider) = push!(handles, grab_box(grab, Point2f(0), Point2f(grab.divider.at)))
function mark!(outlines, handles, layout, grab::Union{MoveBlock, ResizeInset})
    push!(outlines, grab.block.box)
    is_plot(grab.block) && push!(handles, grip_box(layout, grab.block))
    grab.block.kind === :inset && append!(handles, [Rect2f(corner .- 3.5f0, Vec2f(7)) for (_, corner) in corners(grab.block.box)])
    return
end
