# # Between two figures
#
# The core can hold several figures, the *states* of one that changes. `draw_between!` draws any moment between two of them.
# For this it makes a third figure from the parts of both, whose values are mixed anew for each moment:
#
#     first figure           between them                          second figure
#
#     axis 1/plots/1 ──────▶ one plot, its values mixed ◀───────── axis 1/plots/1       the same name
#     axis 1/plots/2 ──────▶ disappears                                                 only in the first
#                            appears ◀──────────────────────────── axis 1/plots/3       only in the second
#
# A shader mixes the arrays (`mix.wgsl`), so a transition of a million points costs the core no more than one of ten.
#
# Two plots with the same name mix if both are of one kind and have the same letters or markers. Lines may have different
# numbers of points, all else has to have the same number. Two that don't mix pass over into each other: one disappears
# while the other appears. The `change` of the second one says how: they fade, shrink, melt (`melting.wgsl`), or are written,
# and what disappears does the same backwards.
#
# If one plot fades in where another one fades out, they take turns, so that neither shows through the other. A plot that has its place for itself takes the
# whole time:
#
#     moment                0       0.4  0.6       1
#     first figure's plot   ████████▓▓▒▒░░                fades out in 0.6 of the time
#     second figure's plot          ░░▒▒▓▓████████        waits, then fades in
#
#     a plot that is added  ░░░░▒▒▒▒▒▒▓▓▓▓▓▓██████        nothing disappears there
#
# Mixed points move on straight lines. For any other way, the plot can bring a *step*: a function that computes the arrays of the plot from
# those of both figures and the moment, for each point on its own. `transitions.jl` in WgpuMakie explains how to write one in Julia. For a plot that
# appears or disappears, the arrays of both figures are those of the figure that has it, and its presence is 0 in the other one.
#
#     mixed        first ●───────●───────● second        the shader `mix.wgsl`
#
#     with a step  first ●──╮        ╭───● second        the shader that comes with the plot
#                           ╰───●────╯
#
# All of this is for one moment. While several transitions play at once, each plot and each scene has the moment of its own one: see `play.jl`.

"""
Write the commands that draw the moment `moment` between the figures `first` and `second`, from 0 to 1, and return them. The
other arguments are those of [`draw!`](@ref).
"""
function draw_between!(core::At{Core}, first::Int, second::Int, moment::Float32, width::Int, height::Int, px::Float32)
    moment <= 0 && return draw!(core, width, height, px, first)
    moment >= 1 && return draw!(core, width, height, px, second)
    open_list!(core)
    find_moment!(core, first, second, moment)
    return draw_figure!(core, core.between.figure, width, height, px)
end
# Give the figure between the two states its values at the moment.
@noinline function find_moment!(core::At{Core}, first::Int, second::Int, moment::Float32)
    between = core.between
    versions = (state_of(core, first).version, state_of(core, second).version)
    if (between.first, between.second) != (first, second) || between.versions != versions
        between.first, between.second, between.versions = first, second, versions
        pair_parts!(core, between)
    end
    between.moment = moment
    mix_scenes!(core, between)
    mix_plots!(core, between)
    mix_arrays!(core, between)
    return nothing
end

# While transitions play, each part has the moment of its own one: see `play.jl`.
has_clocks(between::At{Between}) = between.first == KEPT
moment_of(core::At{Core}, between::At{Between}, part::Union{At{Scene}, At{Plot}}) = has_clocks(between) ? moment_of(core.play, part.clock) : between.moment
# Whether no transition changes the part. Then it shows as it is in the second figure.
rests(between::At{Between}, part::Union{At{Scene}, At{Plot}}) = has_clocks(between) && part.clock == 0

# A scene of the figure between as it is in the first or in the second figure. If one lacks the scene, it is that of the other.
function scene_at(core::At{Core}, between::At{Between}, number::Int, state::Int)
    i, k = between.scenes[number]
    takes_first = k == 0 || state == 1 && i != 0 && !rests(between, between.figure.scenes[number])
    return takes_first ? state_of(core, between.first).scenes[i] : state_of(core, between.second).scenes[k]
end
# The scene through which one sees the points of `plot` in one of the two figures. If another transition moves the scene, or none, both are the scene as it is now.
function scene_around(core::At{Core}, between::At{Between}, plot::At{Plot}, state::Int)
    scene = between.figure.scenes[plot.scene]
    return has_clocks(between) && plot.clock != scene.clock ? scene : scene_at(core, between, plot.scene, state)
end

mix(a, b, moment) = a + (b - a) * moment
mix(a::NTuple{N, T}, b::NTuple{N, T}, moment) where {N, T} = ntuple(i -> mix(a[i], b[i], moment), Val(N))

# ## Pairs

# Make the figure between the two states, for all moments.
function pair_parts!(core::At{Core}, between::At{Between})
    figure = empty_between!(core, between)
    a, b = state_of(core, between.first), state_of(core, between.second)
    figure.size = b.size
    pair_scenes!(core, between, a, b)
    pair_plots!(core, between, a, b)
    for plot in figure.plots
        push!(between.buffers, plot.uniform)
        push!(between.buffers, plot.paint)
        push!(between.buffers, plot.lengths.buffer)
        push!(between.groups, plot.group)
        push!(between.groups, plot.numbers_group)
        foreach(group -> push!(between.groups, group), plot.lengths.groups)
        selection = plot.selection
        foreach(id -> push!(between.buffers, id), (selection.bits, selection.blocks, selection.lists..., selection.draws))
        foreach(id -> push!(between.groups, id), (selection.test, selection.block_group, selection.list_group, selection.sort_group, selection.drop_group, selection.rest))
    end
    foreach(scene -> push!(between.buffers, scene.uniform), figure.scenes)
    return nothing
end

# Give back all that the figure between two states has, and begin a new one.
function empty_between!(core::At{Core}, between::At{Between})
    foreach(id -> drop_buffer!(core.commands, id), between.arrays)
    foreach(id -> drop_buffer!(core.commands, id), between.buffers)
    foreach(id -> drop_group!(core.commands, id), between.groups)
    region = empty!(between.region)
    figure = new!(region, Figure(region))
    store!(address(between), Between(load(Region, address(region)), region, figure, between.first, between.second, between.versions))
    return figure
end

# The next moment between two figures begins with a new one.
function forget_between!(core::At{Core})
    empty_between!(core, core.between)
    core.between.first = core.between.second = 0
    return nothing
end

# Pair the scenes, in the order in which they are drawn. A scene that only the first figure has still covers all that it covered there, and comes
# before the rest of the second figure, so that what appears covers what disappears:
#
#     first figure     picture   axis   legend
#     second figure    picture   axis            axis 2
#     between them     picture   axis   legend   axis 2
#
function pair_scenes!(core::At{Core}, between::At{Between}, a::At{Figure}, b::At{Figure})
    figure, named, partners = between.figure, new!(between.region, Index(between.region)), new!(between.region, Index(between.region))
    for i in a.order
        scene = a.scenes[i]
        has_clocks(between) && is_partner(b, scene) ? put!(partners, UInt64(scene.partner), i) : put!(named, scene.name, i)
    end
    foreach(scene -> (scene.place_between = 0), a.scenes)
    foreach(scene -> (scene.place_between = 0), b.scenes)
    function add!(i, k)
        push!(between.scenes, (i, k))
        push!(figure.scenes, new_scene!(core, figure.region))
        place = length(figure.scenes)
        push!(figure.order, place)
        i == 0 || (a.scenes[i].place_between = place)
        k == 0 || (b.scenes[k].place_between = place)
        return nothing
    end
    partner(k) = (i = find(partners, UInt64(k)); i == 0 ? find(named, b.scenes[k].name) : i)
    ## Where each scene of the first figure is in the order of the second one, or 0, and where the picture is.
    places, reach = new_list!(Int, between.region), 0
    set_all!(places, 0, length(a.scenes))
    for (n, k) in enumerate(b.order)
        i = partner(k)
        i == 0 || (places[i] = n)
        b.scenes[k].parent == 0 && (reach = n)
    end
    ## After how many scenes of the second figure each one that disappears comes. This number only grows along `a.order`.
    after_scenes = new_list!(Int, between.region)
    set_all!(after_scenes, 0, length(a.scenes))
    for i in a.order
        reach = max(reach, places[i])
        after_scenes[i] = reach
    end
    for n in 0:length(b.order)
        n == 0 || add!(partner(b.order[n]), b.order[n])
        for i in a.order
            places[i] == 0 && after_scenes[i] == n && add!(i, 0)
        end
    end
    for (n, (i, k)) in enumerate(between.scenes)
        scene, from = figure.scenes[n], k == 0 ? a.scenes[i] : b.scenes[k]
        copy_start!(scene, from)
        scene.parent = from.parent == 0 ? 0 : (k == 0 ? a : b).scenes[from.parent].place_between
        ## A scene that has left its transition and is gone has nothing to show.
        scene.visible = rests(between, scene) ? k != 0 && from.visible : from.visible || i != 0 && a.scenes[i].visible
    end
    return nothing
end

# Whether the figure still has a kept scene or plot, in the same transition.
is_partner(b::At{Figure}, scene::At{Scene}) = scene.partner != 0 && b.scenes[scene.partner].exists && b.scenes[scene.partner].clock == scene.clock
is_partner(b::At{Figure}, plot::At{Plot}) = 0 < plot.partner <= length(b.plots) && (other = b.plots[plot.partner]; is_visible(b, other) && other.clock == plot.clock)
is_visible(figure::At{Figure}, plot::At{Plot}) = plot.exists && plot.visible && figure.scenes[plot.scene].visible

function pair_plots!(core::At{Core}, between::At{Between}, a::At{Figure}, b::At{Figure})
    named, paired = new!(between.region, Index(between.region)), new_list!(Bool, between.region)
    set_all!(paired, false, length(a.plots))
    ## If a new transition stopped the one before, the first figure can have two plots with one name: one came and the other left.
    leaving = new!(between.region, Index(between.region))
    partners = new!(between.region, Index(between.region))
    for (i, plot) in enumerate(a.plots)
        is_visible(a, plot) || continue
        if has_clocks(between) && is_partner(b, plot)
            put!(partners, UInt64(plot.partner), i)
            continue
        end
        plot.name != 0 && put!(plot.leaves ? leaving : named, plot.name, i)
    end
    for (k, plot) in enumerate(b.plots)
        is_visible(b, plot) || continue
        if rests(between, plot)
            add_plot!(core, between, 0, k)
            continue
        end
        i, other = find(partners, UInt64(k)), 0
        if i == 0
            ## Names say which parts of two versions belong together. So only what changed in one transition is paired by them.
            fitting(n) = n != 0 && has_clocks(between) && a.plots[n].clock != plot.clock ? 0 : n
            i, other = fitting(find(named, plot.name)), fitting(find(leaving, plot.name))
        end
        other != 0 && (i == 0 || !can_mix(core, a, a.plots[i], b, plot) && can_mix(core, a, a.plots[other], b, plot)) && (i = other)
        if i != 0 && can_mix(core, a, a.plots[i], b, plot)
            paired[i] = true
            add_plot!(core, between, i, k)
        elseif i != 0 && plot.change == MELTS && can_melt(a.plots[i], plot)
            paired[i] = true
            add_melting!(core, between, i, k)
        else
            if i != 0
                paired[i] = true
                add_plot!(core, between, i, 0, plot.change)
            end
            add_plot!(core, between, 0, k, plot.change)
        end
    end
    for (i, plot) in enumerate(a.plots)
        is_visible(a, plot) && !paired[i] && add_plot!(core, between, i, 0, plot.change)
    end
    for n in 1:(has_clocks(between) ? length(core.play.clocks) : 1)
        find_turns!(core, between, a, b, has_clocks(between) ? core.play.clocks[n].number : 0)
    end
    ## Each plot of ticks needs the same one in the other figure, or those with the same name.
    for (n, (i, k)) in enumerate(between.plots)
        i == 0 && has_ticks(b.plots[k]) && !rests(between, between.figure.plots[n]) || continue
        own, same = b.plots[k], find(partners, UInt64(k))
        ## The names in the first figure are those from before the last messages.
        name = same == 0 ? own.name : a.plots[same].name
        pair = (0, 0)
        for (j, l) in between.plots
            l == 0 || continue
            other = a.plots[j]
            has_ticks(other) && !(has_clocks(between) && other.clock != own.clock) && have_one_axis(other.ticks, own.ticks) || continue
            if j != same
                other.name == name && !(has_clocks(between) && is_partner(b, other)) && (other.leaves || same == 0) || continue
            end
            pair = j != same && other.leaves ? (pair[1], j) : (j, pair[2])
        end
        pair == (0, 0) && continue
        for (m, (j, l)) in enumerate(between.plots)
            l == 0 && (j == pair[1] || j == pair[2]) && move_ticks!(core, between, m, a.plots[j], (own, At{Plot}(0)), true)
        end
        first, second = pair[1] == 0 ? (pair[2], 0) : pair
        move_ticks!(core, between, n, own, (a.plots[first], second == 0 ? At{Plot}(0) : a.plots[second]), false)
    end
    ## The ticks of an axis that only one figure has stay in their places.
    for (n, (i, k)) in enumerate(between.plots)
        own = i == 0 ? b.plots[k] : a.plots[i]
        (i == 0 || k == 0) && has_ticks(own) && !rests(between, between.figure.plots[n]) && !is_moving(core, between, n) && move_ticks!(core, between, n, own, (own, At{Plot}(0)), k == 0, true)
    end
    return nothing
end

# ## Turns

# Find the plots that fade in turns, by blocks of the figure: the parts of a block, such as the frame and the title of an axis, go with its data. Two
# blocks are in each other's way if their data areas overlap and one has data that fades out while the other has data that fades in. They
# can be one and the same block. Only plots with the same `clock` take turns. Whether one does stays so until its transition ends, although another
# transition may take the other plots away.
function find_turns!(core::At{Core}, between::At{Between}, a::At{Figure}, b::At{Figure}, clock::Int)
    figure = between.figure
    blocks, places = new_list!(Int, between.region), new_list!(NTuple{4, Float32}, between.region)
    ## What each block does, as bits: `LEAVES`, `COMES` and `TURNS_TAKEN`.
    acts = new_list!(Int, between.region)
    set_all!(acts, 0, length(figure.scenes))
    set_all!(places, NOWHERE, length(figure.scenes))
    for (n, (i, k)) in enumerate(between.scenes)
        block = block_of(figure, n)
        push!(blocks, block)
        block == n || (places[block] = around(places[block], (k == 0 ? a.scenes[i] : b.scenes[k]).shown))
    end
    for (n, (i, k)) in enumerate(between.plots)
        plot = figure.plots[n]
        block = blocks[plot.scene]
        ## A block with a scene for its data has only its own parts, such as a frame, outside of that.
        plot.clock == clock && fades_by_default(plot, i, k) && !has_ticks(i == 0 ? b.plots[k] : a.plots[i]) && (block != plot.scene || places[block] == NOWHERE) || continue
        acts[block] |= k == 0 ? LEAVES : COMES
    end
    for (n, (i, k)) in enumerate(between.scenes)
        places[n] == NOWHERE && (places[n] = (k == 0 ? a.scenes[i] : b.scenes[k]).shown)
    end
    for i in 1:length(blocks), k in 1:length(blocks)
        acts[i] & LEAVES != 0 && acts[k] & COMES != 0 && are_overlapping(places[i], places[k]) || continue
        acts[i] |= TURNS_TAKEN
        acts[k] |= TURNS_TAKEN
    end
    for (n, (i, k)) in enumerate(between.plots)
        plot = figure.plots[n]
        plot.clock == clock || continue
        own = k == 0 ? a.plots[i] : b.plots[k]
        is_known = has_clocks(between) && own.turns != 0
        plot.takes_turns = is_known ? own.turns == 2 : acts[blocks[plot.scene]] & TURNS_TAKEN != 0 && fades_by_default(plot, i, k)
        own.turns = plot.takes_turns ? 2 : 1
    end
    return nothing
end
# What a block does in a transition: data of it fades out, data of it fades in, and it takes turns with another block or with itself.
const LEAVES, COMES, TURNS_TAKEN = 1, 2, 4
const NOWHERE = (0.0f0, 0.0f0, 0.0f0, 0.0f0)

# Whether only one figure has the plot, and no function of the user moves or colors it on the way.
fades_by_default(plot::At{Plot}, i::Int, k::Int) = (i == 0 || k == 0) && plot.change == FADES && plot.step.pipeline == 0 && plot.moment < 0

# The scene of the block that scene `i` belongs to: the one right below the scene of the whole figure.
function block_of(figure::At{Figure}, i::Int)
    ## In a damaged message, scenes can be each other's parents.
    for _ in figure.scenes
        parent = figure.scenes[i].parent
        (parent == 0 || figure.scenes[parent].parent == 0) && return i
        i = parent
    end
    return fault()
end

# The smallest rectangle around two. Each has its left and bottom edge, its width and its height.
function around(a::NTuple{4, Float32}, b::NTuple{4, Float32})
    a == NOWHERE && return b
    x, y = min(a[1], b[1]), min(a[2], b[2])
    return (x, y, max(a[1] + a[3], b[1] + b[3]) - x, max(a[2] + a[4], b[2] + b[4]) - y)
end
# Whether two rectangles share more than an edge.
are_overlapping(a::NTuple{4, Float32}, b::NTuple{4, Float32}) =
    min(a[1] + a[3], b[1] + b[3]) - max(a[1], b[1]) > 1 && min(a[2] + a[4], b[2] + b[4]) - max(a[2], b[2]) > 1

# How much of its opacity a plot has that `share` of the time has brought here, or has left of its way out.
function opacity(share::Float32, takes_turns::Bool)
    takes_turns || return share
    seen = clamp((share - 0.4f0) / 0.6f0, 0.0f0, 1.0f0)
    return seen^2 * (3 - 2seen)
end

is_moving(core::At{Core}, between::At{Between}, n::Int) = has_array(between.figure.plots[n], KINDS[between.figure.plots[n].kind].roles.presence)

has_ticks(plot::At{Plot}) = !isempty(plot.ticks.values)
# Ticks can't move with an axis that turns around: halfway, all of its values would be at one place.
have_one_axis(a::At{Ticks}, b::At{Ticks}) = a.scale == b.scale && a.vertical == b.vertical && is_rising(a) == is_rising(b)
is_rising(ticks::At{Ticks}) = (ticks.limits[2] > ticks.limits[1]) == (ticks.place[2] > ticks.place[1])

function can_mix(core::At{Core}, a::At{Figure}, p::At{Plot}, b::At{Figure}, q::At{Plot})
    p.kind == q.kind && p.letters == q.letters && has_ticks(p) == has_ticks(q) == false || return false
    kind = KINDS[p.kind]
    roles = kind.roles
    length_of(figure, plot, i) = has_array(plot, i) ? length(figure.arrays[plot.arrays[i]]) : 1
    points = (length_of(a, p, roles.position), length_of(b, q, roles.position))
    joined = kind.pieces == EACH_SEGMENT && value_of(p, kind, roles.segments) == value_of(q, kind, roles.segments) == 0
    points[1] == points[2] || joined && min(points[1], points[2]) > 1 || return false
    for i in 1:length(kind.attributes)
        kind.attributes[i].steps && i != roles.space && !have_one_value(p, q, kind, i) && return false
        (has_array(p, i) || has_array(q, i)) || continue
        ## Another marker has other triangles, and its outline too.
        i == roles.triangles && continue
        if i in (roles.faces, roles.pattern, roles.outlines, roles.clip_planes)
            has_array(p, i) == has_array(q, i) || return false
            i == roles.outlines || length_of(a, p, i) == length_of(b, q, i) || return false
            continue
        end
        has_array(p, i) && has_array(q, i) || continue
        one, other = a.arrays[p.arrays[i]], b.arrays[q.arrays[i]]
        one.source.element == other.source.element || return false
        i == roles.color && (one.dims, one.source.width) != (other.dims, other.source.width) && return false
        i == roles.color && one.dims == 2 && one.size != other.size && return false
        ## An array has one value for each point, or as many as there are colors in a colormap.
        length(one) == length(other) || joined || i == roles.colormap || return false
    end
    ## Values and colors don't mix.
    if roles.color != 0 && has_array(p, roles.color) != has_array(q, roles.color)
        array = has_array(p, roles.color) ? a.arrays[p.arrays[roles.color]] : b.arrays[q.arrays[roles.color]]
        (array.source.element == BYTES && array.dims == 1) || return false
    end
    return have_one_place(core, core.between, a, p, b, q) || value_of(p, kind, roles.space) == value_of(q, kind, roles.space)
end

# Whether an attribute that can't be mixed is the same in both plots.
# TODO: Voxels always fade into the new ones, also if their array has the same numbers in both figures.
function have_one_value(p::At{Plot}, q::At{Plot}, kind::At{<:Kind}, i::Int)
    (has_array(p, i) || has_array(q, i)) && return false
    first = 4 * place(kind, i)
    for c in 1:4
        p.values[first + c] == q.values[first + c] || return false
    end
    return true
end

# Whether the places of the plot's points in the picture can be computed before they are mixed. That keeps each point on a
# straight path, also when both figures measure in different units. A camera with perspective, a clip plane, a marker that
# follows the plot's own transformation, and light need the places in the units of the plot.
function has_one_place(scene::At{Scene}, plot::At{Plot})
    kind = KINDS[plot.kind]
    (kind.pieces in (EACH_PLACE, ONE_BOX) || value_of(plot, kind, kind.roles.shading) > 0) && return false
    m = camera(scene, unsafe_trunc(Int, value_of(plot, kind, kind.roles.space)))
    return !has_perspective(m) && !has_array(plot, kind.roles.clip_planes) && value_of(plot, kind, kind.roles.transform_marker) == 0
end
have_one_place(core::At{Core}, between::At{Between}, a::At{Figure}, p::At{Plot}, b::At{Figure}, q::At{Plot}) =
    has_one_place(scene_at(core, between, a.scenes[p.scene].place_between, 1), p) && has_one_place(scene_at(core, between, b.scenes[q.scene].place_between, 2), q)

# Add the plot between plot `i` of the first figure and plot `k` of the second one. One of them is 0 if the plot appears or
# disappears, by `change`.
function add_plot!(core::At{Core}, between::At{Between}, i::Int, k::Int, change::Change = FADES)
    a, b, figure = state_of(core, between.first), state_of(core, between.second), between.figure
    from = k == 0 ? a.plots[i] : b.plots[k]
    plot = new_plot!(core, figure.region, from.kind)
    push!(figure.plots, plot)
    push!(between.plots, (i, k))
    copy_start!(plot, from)
    plot.scene = (k == 0 ? a : b).scenes[from.scene].place_between
    ## At the same height, what disappears lies below what appears.
    plot.order = 2from.order - (k == 0)
    plot.opaque = rests(between, plot) ? from.opaque : i != 0 && k != 0 && from.opaque && a.plots[i].opaque
    (i == 0 || k == 0) && (plot.change = change)
    plot.is_flat = from.is_flat && (i == 0 || k == 0 || are_level(a, a.plots[i], b, from))
    for n in 1:length(plot.values)
        plot.values[n] = from.values[n]
    end
    kind = KINDS[plot.kind]
    if rests(between, plot)
        copy_painter!(plot.painter, from.painter)
        for n in 1:length(plot.arrays)
            from.arrays[n] == 0 || (plot.arrays[n] = share!(figure, b.arrays[from.arrays[n]]))
        end
        return nothing
    end
    take_painter!(plot, from)
    if i == 0 || k == 0
        for n in 1:length(plot.arrays)
            from.arrays[n] == 0 || (plot.arrays[n] = share!(figure, (k == 0 ? a : b).arrays[from.arrays[n]]))
        end
        ## The labels of ticks come and go one by one, so the pen can't write them.
        change in (MELTS, WRITES) && kind.roles.written != 0 && from.strings > 0 && !has_ticks(from) && (plot.values[4 * place(kind, kind.roles.written) + 1] = 1)
        own = k == 0 ? a : b
        from.step.pipeline == 0 || has_ticks(from) || add_step!(core, between, own, from, own, from, i != 0, k != 0)
        return nothing
    end
    first, roles = a.plots[i], kind.roles
    in_picture = have_one_place(core, between, a, first, b, from)
    for n in 1:length(plot.arrays)
        first.arrays[n] == from.arrays[n] == 0 && continue
        if n in (roles.faces, roles.pattern, roles.outline, roles.outlines, roles.triangles, roles.clip_planes)
            from.arrays[n] == 0 || (plot.arrays[n] = share!(figure, b.arrays[from.arrays[n]]))
        elseif !(from.step.pipeline != 0 && writes(from.step, n))
            one = array_or_value!(core, between, a, first, n, b, from)
            other = array_or_value!(core, between, b, from, n, a, first)
            number = n == roles.position && in_picture ? length(figure.plots) : 0
            plot.arrays[n] = mix_array!(core, between, one, other, number)
        end
    end
    from.step.pipeline == 0 || add_step!(core, between, a, first, b, from, true, true)
    return nothing
end

# Whether a text can turn into another one: all of the first one shows, both have as many strings, and the array `strings` that the shader
# needs. A shader can read eight arrays, and those of the two texts leave no room for clip planes.
can_melt(p::At{Plot}, q::At{Plot}) = p.kind == q.kind && value_of(p, KINDS[p.kind], KINDS[p.kind].roles.presence) == 1 && p.strings == q.strings && has_strings(p) && has_strings(q) && !is_clipped(p) && !is_clipped(q)
has_strings(plot::At{Plot}) = has_array(plot, KINDS[plot.kind].roles.strings)
is_clipped(plot::At{Plot}) = has_array(plot, KINDS[plot.kind].roles.clip_planes)

function add_melting!(core::At{Core}, between::At{Between}, i::Int, k::Int)
    a, b, figure = state_of(core, between.first), state_of(core, between.second), between.figure
    first, second = a.plots[i], b.plots[k]
    plot = new_plot!(core, figure.region, MELTING_KIND)
    push!(figure.plots, plot)
    push!(between.plots, (i, k))
    plot.scene, plot.order, plot.overdraw, plot.strings = b.scenes[second.scene].place_between, 2second.order, second.overdraw, second.strings
    plot.name, plot.clock, plot.change = second.name, second.clock, second.change
    plot.is_flat, plot.plane = are_level(a, first, b, second), second.plane
    take_painter!(plot, second)
    from = KINDS[second.kind]
    for (n, attribute) in enumerate(KINDS[MELTING_KIND].attributes)
        for (m, other) in enumerate(from.attributes)
            if other.name == attribute.name
                ## The space and the model are those of the second figure.
                n <= SHARED_ATTRIBUTES ? take_attribute!(figure, plot, n, b, second, m, from) : take_attribute!(figure, plot, n, a, first, m, from)
            elseif attribute.next_of == other.name
                take_attribute!(figure, plot, n, b, second, m, from)
            end
        end
    end
    roles = KINDS[MELTING_KIND].roles
    take_attribute!(figure, plot, roles.first_space, a, first, from.roles.space, from)
    take_attribute!(figure, plot, roles.first_model, a, first, from.roles.model, from)
    return nothing
end
# Take attribute `m` of `plot` as attribute `n` of the melting text.
function take_attribute!(figure::At{Figure}, melting::At{Plot}, n::Int, own::At{Figure}, plot::At{Plot}, m::Int, kind::At{<:Kind})
    melting.arrays[n] = plot.arrays[m] == 0 ? UInt32(0) : share!(figure, own.arrays[plot.arrays[m]])
    for c in 1:4rows(kind.attributes[m].width)
        melting.values[4 * place(KINDS[MELTING_KIND], n) + c] = plot.values[4 * place(kind, m) + c]
    end
    return nothing
end
# Use an array of a state in the figure between.
share!(figure::At{Figure}, array::At{ArrayPart}) = (push!(figure.arrays, array); length(figure.arrays) % UInt32)

# A new array in the figure between, which goes with it.
function new_array!(core::At{Core}, between::At{Between}, source::Source, size::NTuple{2, Int}, dims::Int)
    count = max(size[1] * size[2], 1) * (source.element == BYTES ? 1 : source.width)
    array = new!(between.region, ArrayPart(new_id!(core), source, size, dims, 4count, 1, true))
    buffer!(core.commands, array.buffer, 4count, STORAGE)
    push!(between.arrays, array.buffer)
    return array
end

# The array of attribute `n`, or one with a single value if the plot has only that. It has the kind of numbers that `other` has.
function array_or_value!(core::At{Core}, between::At{Between}, figure::At{Figure}, plot::At{Plot}, n::Int, other_figure::At{Figure}, other::At{Plot})
    has_array(plot, n) && return figure.arrays[plot.arrays[n]]
    width = KINDS[plot.kind].attributes[n].width
    like = has_array(other, n) ? other_figure.arrays[other.arrays[n]].source : Source(DECIMAL, width)
    array = new_array!(core, between, Source(like.element, like.element == BYTES ? 4 : width), (1, 1), 1)
    first = 4 * place(KINDS[plot.kind], n)
    numbers = empty!(core.numbers)
    if like.element == BYTES
        color = UInt32(0)
        for c in 1:4
            color |= (whole(255 * clamp(plot.values[first + c], 0.0f0, 1.0f0)) % UInt32) << 8(c - 1)
        end
        push!(numbers, reinterpret(Float32, color))
    else
        for c in 1:width
            push!(numbers, plot.values[first + c])
        end
    end
    write!(core.commands, array.buffer, 0, numbers)
    return array
end

# ## Arrays

# An array whose values a shader mixes from two others. `plot` is the plot whose points it holds, if they become places in
# the picture, or 0.
function mix_array!(core::At{Core}, between::At{Between}, one::At{ArrayPart}, other::At{ArrayPart}, plot::Int)
    size = length(one) > length(other) ? one.size : other.size
    source = Source(other.source.element, max(one.source.width, other.source.width, plot == 0 ? 0 : 3))
    array = new_array!(core, between, source, size, other.dims)
    features = source.element == BYTES ? SECOND : plot == 0 ? Features(0) : FIRST
    mix = Mix(new_id!(core), new_id!(core), mix_pipeline!(core, features), (length(one), length(other), length(array)),
        (one.source.width, other.source.width, source.width), plot, length(between.figure.plots), (one, other, array), one.made + other.made)
    push!(between.mixes, mix)
    push!(between.buffers, mix.uniform)
    push!(between.groups, mix.group)
    buffer!(core.commands, mix.uniform, 160, UNIFORM)
    group_mix!(core, mix)
    return share!(between.figure, array)
end

function group_mix!(core::At{Core}, mix::Mix)
    one, other, array = mix.arrays
    group!(core.commands, mix.group, mix.pipeline, mix.uniform, one.buffer, other.buffer, array.buffer)
    return nothing
end

function mix_pipeline!(core::At{Core}, features::Features)
    key = mixed(typemax(UInt64), UInt64(features))
    known = find(core.pipelines, key)
    known == 0 || return known % UInt32
    id = new_id!(core)
    put!(core.pipelines, key, Int(id))
    text!(empty!(core.shader), MIX, features)
    compute_pipeline!(core.commands, id, core.shader,
        (Binding(READS_UNIFORM, COMPUTING), Binding(READS_BUFFER, COMPUTING), Binding(READS_BUFFER, COMPUTING), Binding(WRITES_BUFFER, COMPUTING)))
    return id
end

function mix_arrays!(core::At{Core}, between::At{Between})
    isempty(between.mixes) && isempty(between.steps) && return nothing
    list, numbers = core.commands, core.numbers
    whole_number(value) = push!(numbers, reinterpret(Float32, value % UInt32))
    for (n, mix) in enumerate(between.mixes)
        ## An animation gives an array another buffer with each step.
        made = mix.arrays[1].made + mix.arrays[2].made
        if made != mix.made
            between.mixes[n] = Mix(mix.uniform, mix.group, mix.pipeline, mix.counts, mix.widths, mix.plot, mix.owner, mix.arrays, made)
            group_mix!(core, mix)
        end
        empty!(numbers)
        for state in 1:2
            append_matrix!(numbers, mix.plot == 0 ? NO_CHANGE : to_picture(core, between, mix.plot, state))
        end
        push!(numbers, moment_of(core, between, between.figure.plots[mix.owner]))
        foreach(whole_number, mix.counts)
        foreach(whole_number, mix.widths)
        write!(list, mix.uniform, 0, numbers)
    end
    foreach(n -> prepare_step!(core, between, n), 1:length(between.steps))
    compute!(list)
    foreach(mix -> dispatch!(list, mix.pipeline, mix.group, cld(mix.counts[3], 256)), between.mixes)
    for step in between.steps
        groups = cld(step.count, TOGETHER_PIECES)
        dispatch!(list, step_of(core, between, step).pipeline, step.group, min(groups, MOST_GROUPS), cld(groups, MOST_GROUPS))
    end
    return nothing
end

# ### Steps

# The attributes that a step can use: positions, colors, sizes or widths, the corners of markers, rotations and the presence.
const STEP_ATTRIBUTES = 6
# What a step gets in its uniform, in words of 32 bits: two matrices from the units of the plot to the picture, one for each figure, the moment, the
# number of points, and for each attribute the number of values and their width, in the first and in the second figure. Its own parameters follow.
const STEP_WORDS = 2 * 16 + 2 + 4 * STEP_ATTRIBUTES

# The fields come in this order: `attributes`, `first`, `second`, `writes`, `parameters` and `text`.
@noinline function read_step!(core::At{Core}, plot::At{Plot}, kind::At{<:Kind}, r::At{Reader})
    step = plot.step
    empty!(step.attributes)
    map!(r)
    skip!(r)
    for _ in 1:list!(r)
        push!(step.attributes, find_attribute(kind, name!(r)))
    end
    length(step.attributes) <= STEP_ATTRIBUTES || fault()
    skip!(r)
    step.first = whole!(r) % UInt32
    skip!(r)
    step.second = whole!(r) % UInt32
    skip!(r)
    step.writes = whole!(r) % UInt32
    skip!(r)
    read_words!(step.parameters, r)
    skip!(r)
    key = mixed(mixed(mixed(~NO_LETTERS, UInt64(step.first)), UInt64(step.second)), UInt64(step.writes))
    step.pipeline = read_shader!(core, r, key, count_ones(step.first) + count_ones(step.second), count_ones(step.writes))
    return nothing
end
function writes(step::At{Step}, n::Int)
    for (k, attribute) in enumerate(step.attributes)
        attribute == n && is_in(step.writes, k) && return true
    end
    return false
end
function step_of(core::At{Core}, between::At{Between}, step::StepBetween)
    i, k = between.plots[step.plot]
    return k == 0 ? state_of(core, between.first).plots[i].step : state_of(core, between.second).plots[k].step
end

# Let the step of plot `q` compute the arrays of the last plot of the figure between, from those of `p` and `q`. New points are places in the picture.
# If only one figure has the plot, `p` and `q` are the same, and `in_first` or `in_second` is false.
function add_step!(core::At{Core}, between::At{Between}, a::At{Figure}, p::At{Plot}, b::At{Figure}, q::At{Plot}, in_first::Bool, in_second::Bool)
    figure, step, roles = between.figure, q.step, KINDS[q.kind].roles
    plot, start = figure.plots[end], length(between.parts) + 1
    count_points(own, plot) = has_array(plot, roles.position) ? length(own.arrays[plot.arrays[roles.position]]) : 1
    points = max(count_points(a, p), count_points(b, q))
    values(exists, n, own, plot, other, partner) = exists || n != roles.presence ? array_or_value!(core, between, own, plot, n, other, partner) : zero_array!(core, between)
    for (k, n) in enumerate(step.attributes)
        push!(between.parts, is_in(step.first, k) ? values(in_first, n, a, p, b, q) : At{ArrayPart}(0))
        push!(between.parts, is_in(step.second, k) ? values(in_second, n, b, q, a, p) : At{ArrayPart}(0))
        if is_in(step.writes, k)
            like = has_array(q, n) ? b.arrays[q.arrays[n]].source : Source(DECIMAL, KINDS[q.kind].attributes[n].width)
            array = new_array!(core, between, n == roles.position ? Source(DECIMAL, 3) : like, (points, 1), 1)
            push!(between.parts, array)
            plot.arrays[n] = share!(figure, array)
            ## The new colors can be see-through.
            (n == roles.presence || n == roles.color && array.source.width == 4) && (plot.opaque = false)
        else
            push!(between.parts, At{ArrayPart}(0))
        end
    end
    ## Clip planes are in the units of the plot.
    roles.clip_planes == 0 || !writes(step, roles.position) || (plot.arrays[roles.clip_planes] = 0)
    added = StepBetween(length(figure.plots), new_id!(core), new_id!(core), start, points, -1)
    push!(between.steps, added)
    push!(between.buffers, added.uniform)
    push!(between.groups, added.group)
    buffer!(core.commands, added.uniform, 16 * cld(STEP_WORDS + length(step.parameters), 4), UNIFORM)
    return nothing
end
# An array with a single 0, for the presence of a plot in the figure that lacks it.
function zero_array!(core::At{Core}, between::At{Between})
    array = new_array!(core, between, Source(DECIMAL, 1), (1, 1), 1)
    numbers = empty!(core.numbers)
    push!(numbers, 0.0f0)
    write!(core.commands, array.buffer, 0, numbers)
    return array
end
# The array of a step for its attribute `k`: `which` is 1 for the first figure, 2 for the second one, and 3 for the result.
part_of(between::At{Between}, added::StepBetween, k::Int, which::Int) = between.parts[added.start + 3(k - 1) + which - 1]

# Give a step what it needs for a moment.
function prepare_step!(core::At{Core}, between::At{Between}, number::Int)
    added = between.steps[number]
    step, list, numbers = step_of(core, between, added), core.commands, empty!(core.numbers)
    foreach(state -> append_matrix!(numbers, to_picture(core, between, added.plot, state)), 1:2)
    whole_number(value) = push!(numbers, reinterpret(Float32, value % UInt32))
    push!(numbers, moment_of(core, between, between.figure.plots[added.plot]))
    whole_number(added.count)
    made = 0
    for k in 1:STEP_ATTRIBUTES, which in 1:2
        part = k <= length(step.attributes) ? part_of(between, added, k, which) : At{ArrayPart}(0)
        exists = address(part) != 0
        whole_number(exists ? length(part) : 0)
        whole_number(exists ? part.source.width : 0)
        exists && (made += part.made)
    end
    foreach(whole_number, step.parameters)
    write!(list, added.uniform, 0, numbers)
    made == added.made && return nothing
    ## The first moment, or an animation has given an array another buffer.
    between.steps[number] = StepBetween(added.plot, added.uniform, added.group, added.start, added.count, made)
    resources = empty!(core.resources)
    push!(resources, added.uniform)
    for (which, used) in ((1, step.first), (2, step.second), (3, step.writes))
        for k in 1:length(step.attributes)
            is_in(used, k) && push!(resources, part_of(between, added, k, which).buffer)
        end
    end
    group!(list, added.group, step.pipeline, resources)
    return nothing
end

# From the units of a plot in one of the two states to the picture of its scene. A plot that this state lacks has its points where they would be
# there, so it moves with its axis.
function to_picture(core::At{Core}, between::At{Between}, number::Int, state::Int)
    first, second = between.plots[number]
    in_first = second == 0 || first != 0 && state == 1
    own = in_first ? state_of(core, between.first).plots[first] : state_of(core, between.second).plots[second]
    return plot_to_picture(scene_around(core, between, between.figure.plots[number], state), own)
end

# ## The values at a moment

# Mix `count` numbers from two places in memory to a third one.
@noinline function mix!(to::Address, one::Address, other::Address, count::Int, moment::Float32)
    for at in 0:4:(4count - 1)
        store!(after(to, at), mix(load(Float32, after(one, at)), load(Float32, after(other, at)), moment))
    end
    return nothing
end

function mix_scenes!(core::At{Core}, between::At{Between})
    for (n, scene) in enumerate(between.figure.scenes)
        one, other, moment = scene_at(core, between, n, 1), scene_at(core, between, n, 2), moment_of(core, between, scene)
        mix!(numbers_of(scene), numbers_of(one), numbers_of(other), SCENE_NUMBERS, moment)
        mix_lights!(scene.lights, one.lights, other.lights, moment)
        scene.changed = true
    end
    return nothing
end

# TODO: If the figures have different lights, those of the second one show at once.
function mix_lights!(lights::List{Float32}, one::List{Float32}, other::List{Float32}, moment::Float32)
    empty!(lights)
    for i in 1:length(other)
        push!(lights, length(one) == length(other) ? mix(one[i], other[i], moment) : other[i])
    end
    return nothing
end

function mix_plots!(core::At{Core}, between::At{Between})
    a, b = state_of(core, between.first), state_of(core, between.second)
    for (n, (i, k)) in enumerate(between.plots)
        plot = between.figure.plots[n]
        kind = KINDS[plot.kind]
        roles = kind.roles
        plot.changed = true
        if rests(between, plot)
            plot.height = b.plots[k].height
            copy_list!(plot.painter.parameters, b.plots[k].painter.parameters)
            plot.painter.began = b.plots[k].painter.began
            continue
        end
        moment = moment_of(core, between, plot)
        plot.moment < 0 || (plot.moment = moment)
        has_painter(plot) && copy_list!(plot.painter.parameters, painter_between(k == 0 ? a.plots[i] : b.plots[k]).parameters)
        presence = 4 * place(kind, roles.presence) + 1
        if i == 0 || k == 0
            own = k == 0 ? a.plots[i] : b.plots[k]
            share = k == 0 ? 1 - moment : moment
            plot.height = own.height
            if plot.change == SHRINKS && !has_ticks(own) && !(kind.pieces in (EACH_FACE, ONE_BOX))
                shrink!(plot, own, kind, share)
            else
                plot.values[presence] = opacity(share, plot.takes_turns) * own.values[presence]
            end
            scene = scene_around(core, between, plot, k == 0 ? 1 : 2)
            if moves_by_step(own, kind)
                are_in_picture!(plot, kind)
                plot.plane = plane_in_picture(scene, own)
            elseif turns_around(core, between, plot) && has_one_place(scene, own)
                stay_in_picture!(plot, own, kind, scene)
            end
            continue
        end
        one, other = a.plots[i], b.plots[k]
        plot.height = mix(one.height, other.height, moment)
        if kind.pieces == EACH_STRING
            plot.values[4 * place(kind, roles.moment) + 1] = moment
            continue
        end
        mix!(place_of(plot.values, 1), place_of(one.values, 1), place_of(other.values, 1), length(plot.values), moment)
        if moves_by_step(other, kind) || have_one_place(core, between, a, one, b, other)
            are_in_picture!(plot, kind)
            plot.plane = plane_in_picture(b.scenes[other.scene], other)
        end
    end
    foreach(ticks -> move_ticks!(core, between, ticks, moment_of(core, between, between.figure.plots[ticks.plot])), between.ticks)
    between.figure.sorted = false
    return nothing
end

# Whether a step computes the points of a plot.
moves_by_step(plot::At{Plot}, kind::At{<:Kind}) = plot.step.pipeline != 0 && !has_ticks(plot) && writes(plot.step, kind.roles.position)
# The plane of a flat plot, with its height as a place in the picture. The points of a plot between two figures can be places in the picture already.
function plane_in_picture(scene::At{Scene}, plot::At{Plot})
    m = plot_to_picture(scene, plot)
    return (Float32(m[11] * plot.plane[1] + m[15]), plot.plane[2])
end
# Whether two plots lie in the same plane.
function are_level(a::At{Figure}, p::At{Plot}, b::At{Figure}, q::At{Plot})
    p.is_flat && q.is_flat || return false
    one, other = plane_in_picture(a.scenes[p.scene], p), plane_in_picture(b.scenes[q.scene], q)
    return abs(one[1] - other[1]) <= 1.0f-5 && one[2] == other[2]
end
# The points of `plot` are places in the picture already.
function are_in_picture!(plot::At{Plot}, kind::At{<:Kind})
    first = 4 * place(kind, kind.roles.model)
    for m in 1:16
        plot.values[first + m] = Float32(NO_CHANGE[m])
    end
    plot.values[4 * place(kind, kind.roles.space) + 1] = 3
    return nothing
end

# Whether an axis between the two figures turns around, as from longitudes that grow to the left to values that grow to the right. Then the
# camera between them shows the axis from its other side, and halfway all of it at one place.
function turns_around(core::At{Core}, between::At{Between}, plot::At{Plot})
    one, other = camera(scene_around(core, between, plot, 1), 0), camera(scene_around(core, between, plot, 2), 0)
    return one[1] * other[1] < 0 || one[6] * other[6] < 0
end
# Keep `plot`, which only one figure has, where it is in the picture of that figure.
function stay_in_picture!(plot::At{Plot}, own::At{Plot}, kind::At{<:Kind}, scene::At{Scene})
    m, first = plot_to_picture(scene, own), 4 * place(kind, kind.roles.model)
    for n in 1:16
        plot.values[first + n] = Float32(m[n])
    end
    plot.values[4 * place(kind, kind.roles.space) + 1] = 3
    return nothing
end

# Make the lines or markers of `plot` smaller than those of `own`.
function shrink!(plot::At{Plot}, own::At{Plot}, kind::At{<:Kind}, share::Float32)
    for role in (kind.roles.share_of_width, kind.roles.scale, kind.roles.strokewidth, kind.roles.glowwidth)
        role == 0 && continue
        for c in 1:4
            plot.values[4 * place(kind, role) + c] = share * own.values[4 * place(kind, role) + c]
        end
    end
    return nothing
end

# ## Ticks
#
# A tick keeps its value and moves with the axis. When the limits change from 0..10 to 0..5, the tick at 4 goes to where 4
# lies now, and the new tick at 1 comes from where 1 was:
#
#     first     0       2       4       6       8       10
#               │       │       │
#     second    0   1   2   3   4   5
#
# A value that both figures have shows one tick, that of the second figure. The others appear or disappear, by getting longer
# or shorter if their `change` is to shrink. All of them have the color between those of the two figures.

# Let plot `number` of the figure between move with its axis. `own` is the plot that it shows, and `others` are those with
# the same name in the other figure.
function move_ticks!(core::At{Core}, between::At{Between}, number::Int, own::At{Plot}, others::NTuple{2, At{Plot}}, is_first::Bool, alone::Bool = false)
    plot, kind = between.figure.plots[number], KINDS[own.kind]
    count = 0
    for corners in own.ticks.counts
        count += corners
    end
    points = new_array!(core, between, Source(DECIMAL, 3), (count, 1), 1)
    presence = new_array!(core, between, Source(DECIMAL, 1), (count, 1), 1)
    plot.arrays[kind.roles.position] = share!(between.figure, points)
    plot.arrays[kind.roles.presence] = share!(between.figure, presence)
    push!(between.ticks, MovingTicks(number, points.buffer, presence.buffer, own, others, is_first, alone, plot.change == SHRINKS && kind.pieces == EACH_SEGMENT, plot.takes_turns))
    return nothing
end

# How far the ticks have gone from their own figure to the other one.
way(moving::MovingTicks, moment::Float32) = moving.is_first ? moment : 1 - moment

function move_ticks!(core::At{Core}, between::At{Between}, moving::MovingTicks, moment::Float32)
    plot, away = between.figure.plots[moving.plot], way(moving, moment)
    first = 4 * place(KINDS[plot.kind], KINDS[plot.kind].roles.color) + 1
    mix!(place_of(plot.values, first), place_of(moving.own.values, first), place_of(moving.others[1].values, first), 4, away)
    own, other = moving.own.ticks, moving.others[1].ticks
    points, presence = empty!(core.numbers), empty!(core.shares)
    for i in 1:length(own.values)
        along = mix(place_on(own, own.values[i]), place_on(other, own.values[i]), away)
        share = share_of(moving, i, away)
        ## What moves past the end of the axis is gone soon.
        ends = minmax(mix(own.place[1], other.place[1], away), mix(own.place[2], other.place[2], away))
        beyond = max(ends[1] - along, along - ends[2], 0.0)
        share *= Float32(clamp(1.5 - beyond / 10, 0, 1))
        start, stop = mix(own.across, other.across, away)
        moving.shrinks && (stop = mix(start, stop, share))
        for n in 1:own.counts[i]
            across = own.counts[i] == 2 && start != stop && n == 2 ? stop : start
            push!(points, Float32(own.vertical ? across : along))
            push!(points, Float32(own.vertical ? along : across))
            push!(points, 0.0f0)
            push!(presence, moving.shrinks && share > 0 ? 1.0f0 : share)
        end
    end
    write!(core.commands, moving.points, 0, points)
    write!(core.commands, moving.presence, 0, presence)
    return nothing
end

# How much of tick `i` shows. If both figures have it, only that of the second one shows.
function share_of(moving::MovingTicks, i::Int, away::Float32)
    own = moving.own.ticks
    before = isempty(own.shares) ? 1.0f0 : own.shares[i]
    moving.alone && return opacity(1 - away, moving.takes_turns) * before
    ## How much of the same tick shows in the other figure, and whether that has one with other letters.
    shown, both, has_other = 0.0f0, false, false
    for other in moving.others
        address(other) == 0 && continue
        ticks = other.ticks
        k = tick_in(ticks, own, i)
        both |= k != 0
        k == 0 || (shown = max(shown, isempty(ticks.shares) ? 1.0f0 : ticks.shares[k]))
        has_other |= tick_in(ticks, own, i, false) != 0
    end
    both && return moving.is_first ? 0.0f0 : mix(before, shown, away)
    ## A label such as 1.0 that becomes 1 goes before the other one comes.
    return before * (has_other ? max(1 - 2away, 0.0f0) : 1 - away)
end

place_on(ticks::At{Ticks}, value::Float64) =
    ticks.place[1] + (value - ticks.limits[1]) / (ticks.limits[2] - ticks.limits[1]) * (ticks.place[2] - ticks.place[1])

# Which tick of `ticks` is the tick `i` of `own`, and by default has the same letters, or 0. The values come from places on the
# screen, so they are not exact.
function tick_in(ticks::At{Ticks}, own::At{Ticks}, i::Int, same_letters::Bool = true)
    near = 1e-3 * min(abs(ticks.limits[2] - ticks.limits[1]), abs(own.limits[2] - own.limits[1]))
    for k in 1:length(ticks.values)
        abs(ticks.values[k] - own.values[i]) < near || continue
        (!same_letters || ticks.keys[k] == own.keys[i] && ticks.counts[k] == own.counts[i]) && return k
    end
    return 0
end
