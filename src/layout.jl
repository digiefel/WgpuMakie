# The layout of a figure, as the editor changes it. A change works on an `Arrangement`, which holds
# the cells, sizes and gaps of the figure's grids as plain values:
#
#     figure ── arrangement ──▶ Arrangement ── change_layout! ──▶ Arrangement
#                                                                      │
#                     a copy of the grids with stand-in blocks ◀───────┼───────▶ the grids of the figure
#                              (preview, `solve`)                                (drop, `apply_layout!`)
#
# `fill_grid!` fills both, so a block lands where its preview shows it.

const GridLayoutBase = Makie.GridLayoutBase

# The rows are dimension 1 of a grid, and its columns dimension 2.
const ROWS, COLS = 1, 2

# The place of a block or of a nested grid: `span[ROWS]` and `span[COLS]` count from 1. `settings` holds
# the attributes of the block that a move can change. A block that lies inside a plot, such as
# an inset or a legend in a corner, has that plot as `parent`. An empty cell has `nothing` as `content`.
mutable struct Cell
    content::Any
    span::Vector{UnitRange{Int}}
    side::GridLayoutBase.Side
    settings::Dict{Symbol, Any}
    parent::Any
end

# The content of one grid. A nested grid is the `content` of a cell, as its own `Arrangement`.
struct Arrangement
    grid::Makie.GridLayout
    cells::Vector{Cell}
    sizes::NTuple{2, Vector{Any}}
    gaps::NTuple{2, Vector{Any}}
end

const MOVED_SETTINGS = (:width, :height, :tellwidth, :tellheight, :halign, :valign, :orientation, :vertical)

_settings(::Makie.GridLayout) = Dict{Symbol, Any}()
_settings(blk) = Dict{Symbol, Any}(k => getproperty(blk, k)[] for k in MOVED_SETTINGS if hasproperty(blk, k))

# Whether the block sets the width of its columns (`:tellwidth`) or the height of its rows
# (`:tellheight`). By default, a legend sets only the size across its orientation.
function _tells(settings::Dict{Symbol, Any}, key::Symbol)::Bool
    value = get(settings, key, true)
    value isa Bool && return value
    return settings[:orientation] === (key === :tellwidth ? :vertical : :horizontal)
end

function arrangement(gl::Makie.GridLayout)
    cells = map(gl.content) do gc
        content = gc.content isa Makie.GridLayout ? arrangement(gc.content) : gc.content
        Cell(content, [gc.span.rows .- gl.offsets[ROWS], gc.span.cols .- gl.offsets[COLS]], gc.side, _settings(gc.content), nothing)
    end
    # The largest axis of a cell is its plot. A clearly smaller axis is an inset, and so is any
    # other block that does not set the size of the cell.
    for cell in cells
        axes = [c.content for c in cells if c.content isa Makie.AbstractAxis && c.span == cell.span && c.side == cell.side]
        (cell.content isa Arrangement || isempty(axes)) && continue
        area(blk) = prod(_block_bbox_px(blk)[3:4])
        plot = argmax(area, axes)
        plot === cell.content && continue
        floats = !_tells(cell.settings, :tellwidth) && !_tells(cell.settings, :tellheight)
        if floats || (cell.content isa Makie.AbstractAxis && area(cell.content) < 0.85f0 * area(plot))
            cell.parent = plot
        end
    end
    return Arrangement(gl, cells, (Any[gl.rowsizes...], Any[gl.colsizes...]), (Any[gl.addedrowgaps...], Any[gl.addedcolgaps...]))
end

# The grids of an arrangement, the outer ones first.
_grids(a::Arrangement) = mapreduce(c -> c.content isa Arrangement ? _grids(c.content) : Arrangement[], vcat, a.cells; init = Arrangement[a])

# The grid that holds `content`, and its cell.
function _find(root::Arrangement, content)
    for grid in _grids(root), cell in grid.cells
        cell.content === content && return grid, cell
    end
    error("The layout of the figure no longer holds this block.")
end

_has_plot(cell::Cell) = cell.content isa Arrangement ? any(_has_plot, cell.content.cells) :
                        cell.content isa Makie.AbstractAxis && isnothing(cell.parent)

_overlap(a, b) = all(d -> !isempty(intersect(a[d], b[d])), (ROWS, COLS))
_is_free(grid::Arrangement, span) = !any(c -> !isnothing(c.content) && _overlap(c.span, span), grid.cells)
_bounds(cells) = [minimum(c -> first(c.span[d]), cells):maximum(c -> last(c.span[d]), cells) for d in (ROWS, COLS)]

_dimension(side::Symbol) = side in (:left, :right) ? COLS : ROWS
_comes_first(side::Symbol) = side in (:left, :top)

# ── Changes ──

# The cells that move with `cell`: a plot takes everything in its cell along, such as its insets.
_unit(grid::Arrangement, cell::Cell) = _has_plot(cell) ? filter(c -> c.span == cell.span, grid.cells) : [cell]

# Take `cells` out of the grid, and leave an empty cell in their place, which follows the changes of
# the grid until `_close!`.
function _take!(grid::Arrangement, cells::Vector{Cell})
    empty_cell = Cell(nothing, copy(cells[1].span), GridLayoutBase.Inner(), Dict{Symbol, Any}(), nothing)
    filter!(c -> !any(x -> x === c, cells), grid.cells)
    push!(grid.cells, empty_cell)
    return empty_cell
end

# Put `cells` on the `side` of the rows and columns `region`. They take the next row or column when
# it is free there, and a new one otherwise.
function _put_beside!(grid::Arrangement, cells::Vector{Cell}, region, side::Symbol)
    dim, other = _dimension(side), 3 - _dimension(side)
    first_side = _comes_first(side)
    is_plot = any(_has_plot, cells)
    span = copy(region)
    at = first_side ? first(region[dim]) - 1 : last(region[dim]) + 1
    span[dim] = at:at
    holds_plot(at) = any(c -> _has_plot(c) && c.span[dim] == at:at, grid.cells)

    # A plot only fits a row or column that holds plots: one of legends has the size of a legend.
    if !(1 <= at <= length(grid.sizes[dim]) && _is_free(grid, span) && (!is_plot || holds_plot(at)))
        first_side && (at += 1)
        span[dim] = at:at
        next_to = grid.sizes[dim][first_side ? first(region[dim]) : last(region[dim])]
        keeps_size = is_plot && length(region[dim]) == 1 && next_to isa Makie.Auto
        insert!(grid.sizes[dim], at, keeps_size ? next_to : Makie.Auto())
        insert!(grid.gaps[dim], first_side ? at : at - 1, dim == ROWS ? grid.grid.default_rowgap : grid.grid.default_colgap)
        for c in grid.cells
            lo, hi = first(c.span[dim]), last(c.span[dim])
            # The blocks above and below a new column of plots grow into it.
            grows = is_plot && !isnothing(c.content) && isempty(intersect(c.span[other], region[other]))
            if lo >= at
                c.span[dim] = (grows && first_side && lo == at ? at : lo + 1):(hi + 1)
            elseif hi >= at || (grows && !first_side && hi == at - 1)
                c.span[dim] = lo:(hi + 1)
            end
        end
    end
    for c in cells
        c.span = copy(span)
        is_plot || _stand_beside!(c, dim, holds_plot(at))
    end
    append!(grid.cells, cells)
    return nothing
end

# Turn a legend, colorbar or label to stand in a column (`dim == COLS`) or lie in a row. It sets
# the size of that column or row, unless plots share it.
function _stand_beside!(cell::Cell, dim::Int, shared::Bool)
    s = cell.settings
    cell.side = GridLayoutBase.Inner()
    cell.content isa Makie.Legend && (s[:orientation] = dim == COLS ? :vertical : :horizontal)
    if cell.content isa Makie.Colorbar && s[:vertical] != (dim == COLS)
        s[:vertical] = dim == COLS
        s[:width], s[:height] = s[:height], s[:width]
    end
    s[:tellwidth] = dim == COLS && !shared
    s[:tellheight] = dim == ROWS && !shared
    isnothing(cell.parent) || (s[:halign] = s[:valign] = :center)
    cell.parent = nothing
    return nothing
end

# Put a block in the cell of the plot `target`.
function _put_inside!(root::Arrangement, cell::Cell, target)
    grid, target_cell = _find(root, target)
    cell.content isa Makie.Legend && isnothing(cell.parent) && (cell.settings[:orientation] = :vertical)
    cell.span, cell.side, cell.parent = copy(target_cell.span), target_cell.side, target
    cell.settings[:tellwidth] = cell.settings[:tellheight] = false
    push!(grid.cells, cell)
    return nothing
end

# Align a block inside its plot, with its center at the center of `bbox` where it fits. An inset also
# takes the size of `bbox`. The plot can grow when a legend moves into it, so this follows the
# other changes of a move, and uses the layout that they give.
function _align_inside!(root::Arrangement, cell::Cell, bbox)
    s = cell.settings
    area = solve(root)[cell.content].layoutobservables.suggestedbbox[]
    if cell.content isa Makie.AbstractAxis
        s[:width], s[:height] = (Makie.Relative(round(clamp(bbox[2 + d] / widths(area)[d], 0.05, 1.0); digits = 4)) for d in 1:2)
    end
    size = widths(solve(root)[cell.content].layoutobservables.computedbbox[])
    for (d, key) in enumerate((:halign, :valign))
        room = max(widths(area)[d] - size[d], 1.0f0)
        offset = bbox[d] + bbox[2 + d] / 2 - size[d] / 2 - minimum(area)[d]
        if cell.content isa Makie.Legend
            # A legend snaps to the edges of the plot.
            offset < 12 && (offset = 0.0f0)
            room - offset < 12 && (offset = room)
        end
        s[key] = round(Float64(clamp(offset / room, 0, 1)); digits = 4)
    end
    return nothing
end

# Remove an empty cell, with the rows and columns that nothing needs any more. A plot leaves the rest
# of its place to the plots next to it. A nested grid that is now empty goes too.
function _close!(root::Arrangement, grid::Arrangement, empty_cell::Cell, was_plot::Bool)
    filter!(c -> c !== empty_cell, grid.cells)
    if isempty(grid.cells) && grid !== root
        outer, cell = _find(root, grid)
        return _close!(root, outer, _take!(outer, [cell]), was_plot)
    end
    region = copy(empty_cell.span)
    for dim in (COLS, ROWS), at in reverse(empty_cell.span[dim])
        # A block that took several rows or columns leaves the ones that other blocks still use.
        took_one = length(empty_cell.span[dim]) == 1
        is_used(c) = took_one ? (c.span[dim] == at:at) : (at in c.span[dim])
        (length(grid.sizes[dim]) == 1 || any(is_used, grid.cells)) && continue
        deleteat!(grid.sizes[dim], at)
        deleteat!(grid.gaps[dim], max(at - 1, 1))
        for c in grid.cells
            lo, hi = first(c.span[dim]), last(c.span[dim])
            c.span[dim] = (lo > at ? lo - 1 : lo):(hi >= at ? hi - 1 : hi)
        end
        region[dim] = first(region[dim]):(last(region[dim]) - 1)
    end
    was_plot && !any(isempty, region) && _grow_into!(grid, region)
    return nothing
end

# Grow the plots next to the cells of `region` into them, one row or column at a time.
function _grow_into!(grid::Arrangement, region)
    for dim in (COLS, ROWS), cell in filter(_has_plot, grid.cells), step in (1, -1)
        while true
            strip = copy(cell.span)
            at = step == 1 ? last(cell.span[dim]) + 1 : first(cell.span[dim]) - 1
            strip[dim] = at:at
            (all(d -> issubset(strip[d], region[d]), (ROWS, COLS)) && _is_free(grid, strip)) || break
            grown = min(at, first(cell.span[dim])):max(at, last(cell.span[dim]))
            for c in _unit(grid, cell)
                c.span[dim] = grown
            end
        end
    end
    return nothing
end

function _swap!(root::Arrangement, a, b)
    (grid_a, cell_a), (grid_b, cell_b) = _find(root, a), _find(root, b)
    span_a, span_b = copy(cell_a.span), copy(cell_b.span)
    unit_a, unit_b = _unit(grid_a, cell_a), _unit(grid_b, cell_b)
    for (unit, from, to, span) in ((unit_a, grid_a, grid_b, span_b), (unit_b, grid_b, grid_a, span_a))
        filter!(c -> !any(x -> x === c, unit), from.cells)
        foreach(c -> c.span = copy(span), unit)
        append!(to.cells, unit)
    end
    return nothing
end

# Move a block of the arrangement to `place`, one of:
#   beside      on one side of the block `target`
#   beside_all  on one side of all the plots
#   edge        at one edge of the figure
#   inside      inside the plot `target`
#   swap        in the place of the plot `target`, which takes the place of the block
function _move_block!(root::Arrangement, blk, place, target)
    at = Symbol(place["at"])
    at === :swap && return _swap!(root, blk, target)
    from, cell = _find(root, blk)
    was_plot = _has_plot(cell)
    unit = _unit(from, cell)
    empty_cell = _take!(from, unit)
    if at === :inside
        _put_inside!(root, cell, target)
    else
        grid, region = root, UnitRange{Int}[]
        if at === :beside
            grid, beside = _find(root, target)
            region = copy(beside.span)
        elseif at === :edge
            region = _bounds(filter(c -> !isnothing(c.content), root.cells))
        else
            cells = filter(_has_plot, grid.cells)
            while length(cells) == 1 && cells[1].content isa Arrangement
                grid = cells[1].content
                cells = filter(_has_plot, grid.cells)
            end
            region = _bounds(cells)
        end
        _put_beside!(grid, unit, region, Symbol(place["side"]))
    end
    _close!(root, from, empty_cell, was_plot)
    at === :inside && _align_inside!(root, cell, place["bbox_px"])
    return nothing
end

# Move a legend, a colorbar or an inset of a plot made by `@plot`. Grafico decides where they can
# stand: a legend beside the first row or column of the plots, and the colorbars beside the
# whole grid of plots. A legend or an inset inside a plot lies in the first one.
function _move_grafico_block!(root::Arrangement, blk, place, layout_grid)
    grid, cell = _find(root, blk)
    if Symbol(place["at"]) === :inside && !(blk isa Makie.Colorbar)
        first_plot = something(cell.parent, argmin(c -> (first(c.span[ROWS]), first(c.span[COLS])), filter(_has_plot, grid.cells)).content)
        before = _grafico_side(root, blk)
        _move_block!(root, blk, place, first_plot)
        return _reset_sizes!(root, layout_grid, before, :inside)
    end
    side, before = Symbol(place["side"]), _grafico_side(root, blk)
    side === before && return nothing
    dim, other = _dimension(side), 3 - _dimension(side)
    if blk isa Makie.Colorbar
        for c in grid.cells
            c.settings[:vertical] == (dim == COLS) || reverse!(c.span)
            _stand_beside!(c, dim, false)
        end
        if dim != _dimension(before)
            for lines in (grid.sizes, grid.gaps)
                rows = copy(lines[ROWS])
                append!(empty!(lines[ROWS]), lines[COLS])
                append!(empty!(lines[COLS]), rows)
            end
        end
        grid, cell = _find(root, grid)
    end
    empty_cell = _take!(grid, [cell])
    region = _bounds(filter(c -> !isnothing(c.content), grid.cells))
    region[other] = first(region[other]):first(region[other])
    _put_beside!(grid, [cell], region, side)
    _close!(root, grid, empty_cell, false)
    return _reset_sizes!(root, layout_grid, before, side)
end

# The side of the plots on which Grafico put a legend or a colorbar, or `:inside`.
function _grafico_side(root::Arrangement, blk)
    grid, cell = _find(root, blk)
    isnothing(cell.parent) || return :inside
    blk isa Makie.Colorbar && ((grid, cell) = _find(root, grid))
    plots = _bounds(filter(c -> _has_plot(c), grid.cells))
    last(cell.span[COLS]) < first(plots[COLS]) && return :left
    first(cell.span[COLS]) > last(plots[COLS]) && return :right
    return last(cell.span[ROWS]) < first(plots[ROWS]) ? :top : :bottom
end

# Grafico drops the `colsizes` of a plot when a legend enters or leaves a column, and the same
# for rows.
function _reset_sizes!(root::Arrangement, layout_grid, before::Symbol, after::Symbol)
    before === after && return nothing
    sizes = _find_grid(root, layout_grid).sizes
    for side in (before, after)
        side === :inside || fill!(sizes[_dimension(side)], Makie.Auto())
    end
    return nothing
end

_find_grid(root::Arrangement, gl) = only(filter(g -> g.grid === gl, _grids(root)))

# The start and the end in pixels of each column of the grid, or of each row. Rows count from the
# top, so each one starts at its top edge.
function _line_edges(gl::Makie.GridLayout, dim::Int)
    _, boxes = GridLayoutBase.compute_rowcols(gl, gl.layoutobservables.computedbbox[])
    return dim == COLS ? (boxes.lefts, boxes.rights) : (boxes.tops, boxes.bottoms)
end

# Whether the blocks of the row or column `i` set its size, so a divider cannot change it.
_size_from_blocks(gl::Makie.GridLayout, dim::Int, i::Int) =
    (dim == COLS ? gl.colsizes : gl.rowsizes)[i] isa Makie.Auto &&
    !isnothing(GridLayoutBase.determinedirsize(i + gl.offsets[dim], gl, dim == COLS ? GridLayoutBase.Col() : GridLayoutBase.Row()))

# Give the row or column `i` the share `share` of the pixels that it and the next one take together.
# Both become `Auto` sizes; the others keep their size.
function _resize_split!(grid::Arrangement, dim::Int, i::Int, share::Real)
    sizes = grid.sizes[dim]
    starts, stops = _line_edges(grid.grid, dim)
    lengths = abs.(stops .- starts)
    total = lengths[i] + lengths[i + 1]
    # The pixels of one unit of `Auto`, from any row or column that shares the free space.
    auto = findfirst(j -> sizes[j] isa Makie.Auto && !_size_from_blocks(grid.grid, dim, j), eachindex(sizes))
    unit = isnothing(auto) ? total / 2 : lengths[auto] / sizes[auto].ratio
    share = clamp(share, 0.05, 0.95)
    sizes[i] = Makie.Auto(round(Float64(total * share / unit); sigdigits = 3))
    sizes[i + 1] = Makie.Auto(round(Float64(total * (1 - share) / unit); sigdigits = 3))
    return nothing
end

# Make the change sent by the viewer, such as `{"kind": "move_block", "block_id": 12, "place":
# {"at": "edge", "side": "right"}}`, in the arrangement `root`.
function change_layout!(root::Arrangement, screen, change)
    if change["kind"] == "resize_split"
        grid = only(filter(g -> UInt64(objectid(g.grid)) == change["grid_id"], _grids(root)))
        return _resize_split!(grid, Bool(change["is_vertical"]) ? COLS : ROWS, Int(change["index"]), change["share"])
    end
    block(id) = screen.id_to_block[UInt64(id)]
    blk, place = block(change["block_id"]), change["place"]
    isnothing(_editable_graphic(screen)) || return _move_grafico_block!(root, blk, place, _active_gridlayout(screen.figure))
    return _move_block!(root, blk, place, haskey(place, "target_id") ? block(place["target_id"]) : nothing)
end

# ── Layout of the grids ──

# Make the grid `gl` hold what the arrangement says. `content(cell)` gives the block or grid of a cell.
function fill_grid!(content, gl::Makie.GridLayout, a::Arrangement)
    gl.block_updates = true
    foreach(GridLayoutBase.remove_from_gridlayout!, copy(gl.content))
    gl.size = length.(a.sizes)
    for (lines, values) in ((gl.rowsizes, a.sizes[ROWS]), (gl.colsizes, a.sizes[COLS]), (gl.addedrowgaps, a.gaps[ROWS]), (gl.addedcolgaps, a.gaps[COLS]))
        append!(empty!(lines), values)
    end
    for cell in a.cells
        gl[cell.span[ROWS] .+ gl.offsets[ROWS], cell.span[COLS] .+ gl.offsets[COLS], cell.side] = content(cell)
    end
    gl.block_updates = false
    GridLayoutBase.update!(gl)
    return gl
end

# Lay out the figure's own grids as the arrangement says.
function apply_layout!(a::Arrangement)
    return fill_grid!(a.grid, a) do cell
        cell.content isa Arrangement && return apply_layout!(cell.content)
        for (key, value) in cell.settings
            isequal(getproperty(cell.content, key)[], value) || setproperty!(cell.content, key, value)
        end
        return cell.content
    end
end

# A block of the preview, with the size of a block of the figure and nothing to draw.
struct StandIn
    layoutobservables::GridLayoutBase.LayoutObservables{Makie.GridLayout}
end

function StandIn(cell::Cell)
    blk, s = cell.content, cell.settings
    autosize, protrusions = _size_when_turned(blk, s)
    observables = GridLayoutBase.LayoutObservables(
        Observable{Any}(get(s, :width, Makie.Auto())),
        Observable{Any}(get(s, :height, Makie.Auto())),
        Observable(_tells(s, :tellwidth)),
        Observable(_tells(s, :tellheight)),
        Observable{Any}(get(s, :halign, :center)),
        Observable{Any}(get(s, :valign, :center)),
        Observable{Any}(hasproperty(blk, :alignmode) ? blk.alignmode[] : Makie.Inside());
        protrusions = Observable{GridLayoutBase.RectSides{Float32}}(protrusions),
    )
    observables.autosize[] = autosize
    return StandIn(observables)
end

# Lay out copies of the grids as the arrangement says. Return the stand-in of each block.
function solve(root::Arrangement)
    stand_ins = IdDict{Any, StandIn}()
    function copy_grid(a::Arrangement; kwargs...)
        gl = a.grid
        new = Makie.GridLayout(
            length(a.sizes[ROWS]), length(a.sizes[COLS]);
            alignmode = gl.alignmode[], equalprotrusiongaps = gl.equalprotrusiongaps,
            width = gl.width[], height = gl.height[], tellwidth = gl.tellwidth[], tellheight = gl.tellheight[],
            halign = gl.halign[], valign = gl.valign[],
            default_rowgap = gl.default_rowgap, default_colgap = gl.default_colgap, kwargs...,
        )
        return fill_grid!(new, a) do cell
            cell.content isa Arrangement ? copy_grid(cell.content) : (stand_ins[cell.content] = StandIn(cell))
        end
    end
    copy_grid(root; bbox = root.grid.layoutobservables.suggestedbbox[])
    return stand_ins
end

# The size and the protrusions of a block with the given settings. Only a legend or a colorbar that
# changes its orientation differs from the block in the figure.
_size_when_turned(blk, settings) = (blk.layoutobservables.autosize[], blk.layoutobservables.protrusions[])

function _size_when_turned(cb::Makie.Colorbar, settings)
    autosize, p = cb.layoutobservables.autosize[], cb.layoutobservables.protrusions[]
    vertical = settings[:vertical]
    vertical == cb.vertical[] && return autosize, p
    thickness, ticks = Float32(cb.size[]), max(p.left, p.right, p.bottom, p.top)
    # The tick labels take their width beside a vertical colorbar, and their height beside a
    # horizontal one.
    label_space = cb.axis.attributes.actual_ticklabelspace[]
    if label_space > 0
        boxes = Makie.fast_string_boundingboxes(cb.axis.elements[:ticklabels])
        ticks += maximum(box -> widths(box)[vertical ? 1 : 2], boxes) - label_space
    end
    # `flipaxis` puts the tick labels at the right of a vertical colorbar and above a horizontal one.
    sides = vertical ? (cb.flipaxis[] ? (0, ticks, 0, 0) : (ticks, 0, 0, 0)) : (cb.flipaxis[] ? (0, 0, 0, ticks) : (0, 0, ticks, 0))
    return (vertical ? (thickness, nothing) : (nothing, thickness)), GridLayoutBase.RectSides{Float32}(sides...)
end

# Makie puts the groups of a legend one after the other along its orientation: each one has a title and
# a grid of entries.
# TODO: a few pixels off when a group has no title, because Makie then gives the groups other gaps.
function _size_when_turned(leg::Makie.Legend, settings)
    autosize, protrusions = leg.layoutobservables.autosize[], leg.layoutobservables.protrusions[]
    horizontal = settings[:orientation] === :horizontal
    horizontal == (leg.orientation[] === :horizontal) && return autosize, protrusions

    size_of(label) = map(side -> something(side, 0.0f0), label.layoutobservables.autosize[])
    gap(value) = Float32(value isa Makie.Fixed ? value.x : value)
    patch_width, patch_height = leg.patchsize[]
    function entries_size(labels)
        column_widths, row_heights = Dict{Int, Float32}(), Dict{Int, Float32}()
        for (n, label) in enumerate(labels)
            # The entries fill a vertical legend row by row, and a horizontal one column by column.
            bank, line = mod1(n, leg.nbanks[]), cld(n, leg.nbanks[])
            row, col = horizontal ? (bank, line) : (line, bank)
            width, height = size_of(label)
            column_widths[col] = max(get(column_widths, col, 0.0f0), patch_width + gap(leg.patchlabelgap[]) + width)
            row_heights[row] = max(get(row_heights, row, 0.0f0), patch_height, height)
        end
        return (
            sum(values(column_widths)) + (length(column_widths) - 1) * gap(leg.colgap[]),
            sum(values(row_heights)) + (length(row_heights) - 1) * gap(leg.rowgap[]),
        )
    end

    titles, entries = Any[], Any[]
    title = (0.0f0, 0.0f0)
    for gc in leg.grid.content
        if gc.content isa Makie.Label
            title = size_of(gc.content)
        else
            push!(titles, title)
            push!(entries, entries_size([c.content for c in gc.content.content if c.content isa Makie.Label]))
            title = (0.0f0, 0.0f0)
        end
    end
    isempty(entries) && return autosize, protrusions

    # A title stands above its entries, or at their left.
    title_dim = leg.titleposition[] === :top ? 2 : 1
    with_title(d, t, e) = d == title_dim ? t + (t > 0 ? gap(leg.titlegap[]) : 0.0f0) + e : max(t, e)
    pad, margin = leg.padding[], leg.margin[]
    size = ntuple(2) do d
        content = if d == (horizontal ? 1 : 2)
            sum(with_title(d, t[d], e[d]) for (t, e) in zip(titles, entries)) + (length(entries) - 1) * gap(leg.groupgap[])
        else
            with_title(d, maximum(t -> t[d], titles), maximum(e -> e[d], entries))
        end
        Float32(content + sum(pad[(2d - 1):2d]) + sum(margin[(2d - 1):2d]))
    end
    return size, protrusions
end

# ── Messages to the viewer ──

# The grid of the figure that `layout` settings of a plot made by `@plot` change: the first one that
# holds more than another grid.
function _active_gridlayout(figure::Makie.Figure)
    gl = figure.layout
    while length(gl.content) == 1 && gl.content[1].content isa Makie.GridLayout
        gl = gl.content[1].content
    end
    return gl
end

_bbox_px(bb)::Vector{Float32} = Float32[minimum(bb)..., widths(bb)...]
_block_bbox_px(blk) = _bbox_px(blk.layoutobservables.computedbbox[])

# The boxes of the blocks after a change, which the viewer shows during a drag: `[block_id, bbox]`.
function _preview_boxes(screen, change)
    root = arrangement(screen.figure.layout)
    change_layout!(root, screen, change)
    return [Any[UInt64(objectid(blk)), _block_bbox_px(stand_in)] for (blk, stand_in) in solve(root)]
end

_block_kind(::Makie.Axis3, cell) = "axis3"
_block_kind(::Makie.AbstractAxis, cell) = isnothing(cell) || isnothing(cell.parent) ? "axis" : "inset"
_block_kind(::Makie.Legend, cell) = "legend"
_block_kind(::Makie.Colorbar, cell) = "colorbar"
_block_kind(::Makie.Label, cell) = "label"
_block_kind(blk, cell) = nothing

function _extract_layout_meta(screen, figure::Makie.Figure)
    root = arrangement(figure.layout)
    grids = _grids(root)
    cells = IdDict{Any, Cell}(c.content => c for g in grids for c in g.cells)
    # A block can move when the figure has another place for it.
    places = unique([(objectid(g), c.span) for g in grids for c in g.cells if !(c.content isa Arrangement) && isnothing(c.parent)])
    graphic = _editable_graphic(screen)

    blocks = Dict{String, Any}[]
    for blk in figure.content
        cell = get(cells, blk, nothing)
        kind = _block_kind(blk, cell)
        isnothing(kind) && continue
        id = UInt64(objectid(blk))
        screen.id_to_block[id] = blk
        # The code of a plot made by `@plot` has no place for its axes and labels.
        movable = !isnothing(cell) && (!isnothing(cell.parent) || length(places) > 1) &&
            (isnothing(graphic) || kind in ("legend", "colorbar", "inset"))
        push!(blocks, Dict{String, Any}(
            "block_id" => id,
            "kind" => kind,
            "bbox_px" => _block_bbox_px(blk),
            "parent_id" => isnothing(cell) || isnothing(cell.parent) ? nothing : UInt64(objectid(cell.parent)),
            "scene_id" => blk isa Makie.AbstractAxis ? UInt64(objectid(blk.scene)) : nothing,
            "is_vertical" => blk isa Makie.Legend ? blk.orientation[] === :vertical :
                             blk isa Makie.Colorbar ? blk.vertical[] :
                             blk isa Makie.Label ? !iszero(blk.rotation[]) : false,
            "movable" => movable,
        ))
    end

    splits = Dict{String, Any}[]
    for grid in grids, dim in (ROWS, COLS)
        isnothing(graphic) || grid.grid === _active_gridlayout(figure) || continue
        length(grid.sizes[dim]) > 1 || continue
        starts, stops = _line_edges(grid.grid, dim)
        across = _line_edges(grid.grid, 3 - dim)
        for i in 1:(length(starts) - 1)
            plots = filter(_has_plot, grid.cells)
            (any(c -> c.span[dim] == i:i, plots) && any(c -> c.span[dim] == (i + 1):(i + 1), plots)) || continue
            (_size_from_blocks(grid.grid, dim, i) || _size_from_blocks(grid.grid, dim, i + 1)) && continue
            beside = filter(c -> last(c.span[dim]) == i || first(c.span[dim]) == i + 1, plots)
            range = _bounds(beside)[3 - dim]
            ends = extrema((across[1][first(range)], across[2][last(range)]))
            push!(splits, Dict{String, Any}(
                "grid_id" => UInt64(objectid(grid.grid)),
                "is_vertical" => dim == COLS,
                "index" => UInt32(i),
                "start_px" => starts[i],
                "pos_px" => (stops[i] + starts[i + 1]) / 2,
                "stop_px" => stops[i + 1],
                "gap_px" => abs(starts[i + 1] - stops[i]),
                "span_min_px" => ends[1],
                "span_max_px" => ends[2],
            ))
        end
    end

    return Dict{String, Any}(
        "figure_size" => Float32[max.(1, Base.size(figure.scene))...],
        "blocks" => blocks,
        "splits" => splits,
    )
end
