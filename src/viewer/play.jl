# # Playing transitions
#
# The core can turn the figure into its next version by itself, so that a transition runs at the full rate of the screen whatever Julia does
# meanwhile. The message `play` announces it, and the messages that come with it change the figure as always. Of what they change, the core keeps how
# it was, and draws the moments between that and the figure as it is now:
#
#     messages       play: 1 s   put_plot   put_scene                        put_plot, from a zoom of the user
#                    ──┬──────────┬──────────┬──────────────────────────────────┬─────────────────────────────▶ time
#     kept figure      └ these parts as they were                               │                  let go ┐
#     figure           ───────────┴──────────┴── as it will be ─────────────────┴── as it will be ────────┴───
#     the user sees    the kept parts ──────▶ moments between the two, for one second ───────────▶ the figure
#
# The program that draws asks for a frame at each refresh of the screen while `is_playing`, and says what time it is.
#
# Several transitions can play at once. Each has a *clock*, which says how far it has gone, and each scene and plot has the number of the clock that
# brings it to its new version, or 0:
#
#     play: 2 s      the markers move       ├───────────────────────────────────┤     clock 1
#     play: 0.5 s    the title changes               ├────────┤                       clock 2
#     play: 1 s      the markers move on                           ├─────────────────┤ clock 3, from where clock 1 has brought them
#     no play        the limits change                  │                             clock 0: at once
#
# If a transition changes a part that another one still brings to its new version, the part goes on from where it is, by the new clock. A part that
# no transition changes shows as it is, without any cost: it is drawn with the arrays that it always has.
#
# To keep a part costs almost nothing: it has the same buffers, and only an array that changes gets a new one.

# The numbers of two more figures for `find_moment!`: the kept one, and the whole figure before the messages that start a transition.
const KEPT, BEFORE = 0, -1
state_of(core::At{Core}, number::Int) = number == KEPT ? core.play.first : number == BEFORE ? core.before.first : core.states[number]

"Whether a transition plays, so that the next frame is another one although no message came."
is_playing(core::At{Core}) = address(core.play) != 0
"Whether the figure moves by itself: a transition plays, or the figure has an animation."
is_moving(core::At{Core}) = is_playing(core) || is_animated(core)

function new_play!(core::At{Core})
    play = At{Play}(take(sizeof(Play)))
    address(play) == 0 && fault()
    store!(address(play.region), Region())
    region = play.region
    figure = new!(region, Figure(region))
    store!(address(play), Play(load(Region, address(region)), figure, Items{UInt32}(region), Items{Clock}(region), Items{Float32}(region)))
    core.plays += 1
    figure.version = core.plays
    return play
end
# Give back the memory of a `Play`.
function forget_play!(play::At{Play})
    let_go!(play.region)
    let_go(address(play))
    return nothing
end

# The clock with this number. A part of the figure has the number only as long as the clock runs.
function clock_of(play::At{Play}, number::Int)
    for clock in play.clocks
        clock.number == number && return clock
    end
    return fault()
end
moment_of(play::At{Play}, number::Int) = number == 0 ? 1.0f0 : clock_of(play, number).moment

# ## The start of a transition

# The fields of `play`: the `seconds` that it takes, and `ease`, which says how much of the change has happened after equal parts of that time. The core
# now takes a copy of the whole figure, because it can't know yet what the next messages change.
@noinline function read_play!(core::At{Core}, r::At{Reader}, count::Int)
    address(core.before) == 0 || start_play!(core)
    before, live = new_play!(core), core.states[1]
    copy_figure!(core, before.first, live)
    ## So each of them gets another buffer with its next values.
    foreach(array -> (array.is_kept = array.buffer != 0), live.arrays)
    seconds, frames = 0.0, 0
    for _ in 1:count
        field = name!(r)
        if field == name"seconds"
            seconds = number!(r)
        elseif field == name"ease"
            for _ in 1:list!(r)
                push!(before.eases, Float32(number!(r)))
            end
        elseif field == name"frames"
            frames = whole!(r)
        else
            skip!(r)
        end
    end
    push!(before.clocks, Clock(core.plays, seconds, 0, frames, 0, 0, length(before.eases)))
    core.before = before
    return nothing
end

# A plot that disappears brings how it does so, if the user chose it. The core reads this into what is left of the plot.
@noinline function read_way_out!(core::At{Core}, number::Int, r::At{Reader}, count::Int)
    plot = core.figure.plots[number]
    last, plot.choice = plot.choice, 0
    for _ in 1:count
        read_choice!(core, plot, r, name!(r), last) || skip!(r)
    end
    return nothing
end

# The messages that came with `play` are read. Give what they changed the new clock, and keep how it was.
@noinline function start_play!(core::At{Core})
    before, live = core.before, core.states[1]
    is_playing(core) || (core.play = new_play!(core))
    old, next, clock = core.play, new_play!(core), before.clocks[1]
    ## The moment that the last frame shows, for parts that leave their transition for the new one.
    find_moment!(core, KEPT, BEFORE, 0.0f0)
    ## Let the graphics card mix the arrays now, before the buffers that it reads for this are dropped.
    finish!(core.commands)
    region = next.region
    plots, scenes = new_list!(Bool, region), new_list!(Bool, region)
    foreach(k -> push!(scenes, is_scene_changed(before.first, live, k)), 1:length(live.scenes))
    for k in 1:length(live.plots)
        plot, was = live.plots[k], k <= length(before.first.plots) ? before.first.plots[k] : At{Plot}(0)
        existed = address(was) != 0
        has_new_choice = plot.choice != 0 && !(existed && was.choice == plot.choice)
        ## A function of the user can change a plot for the time of the transition only.
        ## A plot that goes along with its scene leaves the transition together with it.
        changed = is_plot_changed(before.first, was, live, plot) ||
            existed && was.exists && was.clock != 0 && scenes[was.scene] && was.clock == before.first.scenes[was.scene].clock ||
            plot.exists && has_new_choice && (!existed || was.clock == 0) && (plot.step.pipeline != 0 || plot.passing.key != 0)
        push!(plots, changed)
        if changed
            plot.clock, plot.turns = is_visible(live, plot) ? clock.number : 0, 0
            has_new_choice || forget_choice!(plot)
        elseif has_new_choice && existed && was.clock != 0
            ## It goes on as the earlier transition says.
            copy_step!(plot.step, was.step)
            copy_painter!(plot.passing, was.passing)
            plot.change, plot.is_chosen = was.change, false
        end
    end
    for (k, scene) in enumerate(live.scenes)
        scenes[k] && (scene.clock = clock.number)
    end
    keep_parts!(core, next, plots, scenes)
    for play in (old, before), each in play.clocks
        has_part_with(next.first, each.number) || has_part_with(live, each.number) || continue
        first = length(next.eases)
        foreach(n -> push!(next.eases, play.eases[each.before + n]), 1:each.count)
        push!(next.clocks, Clock(each.number, each.seconds, each.began, each.frames, each.moment, first, each.count))
    end
    used = used_buffers!(new!(region, Index(region)), next.first)
    foreach(buffers -> take_buffers!(core, next, buffers, used), (core.between.arrays, old.buffers, before.buffers))
    forget_play!(old)
    forget_play!(before)
    core.play, core.before = next, At{Play}(0)
    isempty(next.clocks) ? end_play!(core) : mark_kept!(live, used)
    return nothing
end

# Whether a plot is another one than before the messages, apart from its name, which changes when other plots come or go. If only the camera of its
# scene moves, the plot doesn't change. So a zoom of ten million points costs the graphics card only the frames.
function is_plot_changed(a::At{Figure}, p::At{Plot}, b::At{Figure}, q::At{Plot})
    was_visible, is_now = address(p) != 0 && is_visible(a, p), is_visible(b, q)
    was_visible && is_now || return was_visible != is_now
    (p.kind, p.scene, p.letters, p.strings, p.painter.key) == (q.kind, q.scene, q.letters, q.strings, q.painter.key) || return true
    p.told == q.told || return true
    for n in 1:length(p.arrays)
        ## All plots share the array of the outlines, and new ones come after those that it has.
        n == KINDS[p.kind].roles.outlines && continue
        buffer(figure, plot) = plot.arrays[n] == 0 ? UInt32(0) : figure.arrays[plot.arrays[n]].buffer
        buffer(a, p) == buffer(b, q) || return true
    end
    return false
end
function is_scene_changed(a::At{Figure}, b::At{Figure}, k::Int)
    k <= length(a.scenes) || return true
    was, scene = a.scenes[k], b.scenes[k]
    (was.exists, was.visible, was.clear) == (scene.exists, scene.visible, scene.clear) || return true
    return !(have_same_bytes(numbers_of(was), numbers_of(scene), 4 * SCENE_NUMBERS) && have_same_entries(was.lights, scene.lights))
end
have_same_entries(a::List{T}, b::List{T}) where {T} = length(a) == length(b) && have_same_bytes(a.items.first, b.items.first, length(a) * sizeof(T))
## All of these have entries of 4 or 8 bytes.
@noinline function have_same_bytes(a::Address, b::Address, count::Int)
    for at in 0:4:(count - 1)
        load(UInt32, after(a, at)) == load(UInt32, after(b, at)) || return false
    end
    return true
end

# Fill the kept figure of `play` from the figure that was kept before, the whole figure before the messages, and the moment between these two. `plots` and
# `scenes` tell what the messages changed:
#
#     a part             changed                             not changed
#     at rest            as it was before the messages       not kept
#     in a transition    the moment that shows               as it was kept
#
function keep_parts!(core::At{Core}, play::At{Play}, plots::List{Bool}, scenes::List{Bool})
    between, live, clock = core.between, core.states[1], core.before.clocks[1].number
    a, b, shown, to = state_of(core, KEPT), state_of(core, BEFORE), between.figure, play.first
    region = to.region
    ## What disappears can come back, under another number.
    new_scenes, new_plots = new!(region, Index(region)), new!(region, Index(region))
    foreach(k -> scenes[k] && live.scenes[k].exists && put!(new_scenes, live.scenes[k].name, k), 1:length(scenes))
    foreach(k -> plots[k] && is_visible(live, live.plots[k]) && live.plots[k].name != 0 && put!(new_plots, live.plots[k].name, k), 1:length(plots))
    ## Whether the transition has shown anything but its start.
    has_moved(number) = number != 0 && clock_of(core.play, number).moment > 0
    to.size = b.size
    foreach(i -> push!(to.order, i), shown.order)
    for (n, (i, k)) in enumerate(between.scenes)
        scene, is_changed = shown.scenes[n], k == 0 ? find(new_scenes, a.scenes[i].name) != 0 : scenes[k]
        from = is_changed && has_moved(scene.clock) ? scene : i != 0 && scene.clock != 0 ? a.scenes[i] : k != 0 ? b.scenes[k] : a.scenes[i]
        push!(to.scenes, copy_scene!(core, region, from))
        copy = to.scenes[n]
        copy.name, copy.parent, copy.clock = scene.name, scene.parent, is_changed ? clock : scene.clock
        copy.partner = k != 0 && live.scenes[k].exists ? k : 0
    end
    ## What is on its way out of a scene goes along when the scene disappears, or when it leaves the transition that both are in.
    function goes_along(plot)
        k = between.scenes[plot.scene][2]
        return k != 0 && scenes[k] && (!live.scenes[k].exists || plot.clock == shown.scenes[plot.scene].clock)
    end
    places = new_list!(Int, region)
    for (n, (i, k)) in enumerate(between.plots)
        plot = shown.plots[n]
        push!(places, 0)
        is_changed = k == 0 ? find(new_plots, plot.name) != 0 || goes_along(plot) : plots[k]
        is_changed || plot.clock != 0 || continue
        is_moment = is_changed && has_moved(plot.clock)
        is_kept = !is_moment && plot.clock != 0
        is_kept && i == 0 && continue
        figure = is_moment ? shown : is_kept ? a : b
        from = is_moment ? plot : is_kept ? a.plots[i] : b.plots[k]
        copy = copy_plot!(core, to, figure, from)
        push!(to.plots, copy)
        places[n] = length(to.plots)
        copy.scene, copy.change = plot.scene, plot.change
        ## `add_plot!` doubles the order.
        is_moment && ((copy.order, copy.leaves) = ((plot.order + 1) ÷ 2, k == 0))
        if is_changed
            copy.clock, copy.turns = clock, 0
            if k == 0
                copy.step.pipeline = 0
            else
                ## The other figure can lack the plot, and then the choice of the user for its way out is in what is left of it.
                own = live.plots[k]
                copy_step!(copy.step, own.step)
                copy_painter!(copy.passing, own.passing)
                copy.change = own.change
            end
        else
            copy.clock = plot.clock
        end
        ## Ticks fade into those of the other figure, so the two are never one plot of the figure between.
        same = k != 0 ? k : is_kept ? a.plots[i].partner : 0
        copy.partner = same != 0 && is_visible(live, live.plots[same]) ? same : 0
    end
    for moving in between.ticks
        place = places[moving.plot]
        place != 0 && to.plots[place].clock == clock && has_moved(shown.plots[moving.plot].clock) &&
            hold_ticks!(to.plots[place].ticks, moving, moment_of(core.play, shown.plots[moving.plot].clock))
    end
    return nothing
end

function has_part_with(figure::At{Figure}, clock::Int)
    for plot in figure.plots
        plot.exists && plot.clock == clock && return true
    end
    for scene in figure.scenes
        scene.exists && scene.clock == clock && return true
    end
    return false
end

# ## The kept figure

# Put the buffers that the plots of a figure use into `used`.
function used_buffers!(used::At{Index}, figure::At{Figure})
    for plot in figure.plots
        plot.exists && foreach(number -> number == 0 || put!(used, UInt64(figure.arrays[number].buffer), 1), plot.arrays)
    end
    return used
end
# Take the buffers that the kept figure uses, and drop the others.
function take_buffers!(core::At{Core}, play::At{Play}, buffers::List{UInt32}, used::At{Index})
    count = length(buffers)
    for n in 1:count
        id = buffers[n]
        find(used, UInt64(id)) == 0 ? drop_buffer!(core.commands, id) : push!(play.buffers, id)
    end
    empty!(buffers)
    return nothing
end
# Mark the arrays whose buffer the kept figure needs too.
mark_kept!(live::At{Figure}, used::At{Index}) = foreach(array -> (array.is_kept = find(used, UInt64(array.buffer)) != 0), live.arrays)
# An array gets another buffer if the kept figure needs the old one.
function keep_buffer!(core::At{Core}, array::At{ArrayPart})
    array.is_kept || return nothing
    push!((address(core.before) == 0 ? core.play : core.before).buffers, array.buffer)
    array.buffer, array.is_kept = 0, false
    return nothing
end

function copy_figure!(core::At{Core}, to::At{Figure}, from::At{Figure})
    to.size = from.size
    foreach(i -> push!(to.order, i), from.order)
    foreach(scene -> push!(to.scenes, copy_scene!(core, to.region, scene)), from.scenes)
    foreach(plot -> push!(to.plots, copy_plot!(core, to, from, plot)), from.plots)
    return nothing
end
function copy_scene!(core::At{Core}, region::At{Region}, from::At{Scene})
    copy = new_scene!(core, region)
    copy_start!(copy, from)
    copy_list!(copy.lights, from.lights)
    return copy
end
# A copy of a plot in the figure `to`, which also gets its arrays.
function copy_plot!(core::At{Core}, to::At{Figure}, figure::At{Figure}, from::At{Plot})
    region = to.region
    copy = new_plot!(core, region, from.kind)
    copy_start!(copy, from)
    from.exists || return copy
    copy_list!(copy.values, from.values)
    for (n, number) in enumerate(from.arrays)
        number == 0 || (copy.arrays[n] = share!(to, new!(region, load(ArrayPart, address(figure.arrays[number])))))
    end
    copy_ticks!(copy.ticks, from.ticks)
    copy_step!(copy.step, from.step)
    copy_painter!(copy.painter, from.painter)
    copy_painter!(copy.passing, from.passing)
    return copy
end
function copy_list!(to::List{T}, from::List{T}) where {T}
    set_length!(to, length(from))
    copy_bytes!(to.items.first, from.items.first, length(from) * sizeof(T))
    return nothing
end
function copy_step!(to::At{Step}, from::At{Step})
    copy_start!(to, from)
    copy_list!(to.attributes, from.attributes)
    copy_list!(to.parameters, from.parameters)
    return nothing
end
function copy_ticks!(to::At{Ticks}, from::At{Ticks})
    copy_start!(to, from)
    copy_list!(to.values, from.values)
    copy_list!(to.counts, from.counts)
    copy_list!(to.keys, from.keys)
    copy_list!(to.shares, from.shares)
    return nothing
end

# Give `to` the ticks as they are at a moment: the ends of the axis, the values there, and how much of each tick shows.
function hold_ticks!(to::At{Ticks}, moving::MovingTicks, moment::Float32)
    own, other, away = moving.own.ticks, moving.others[1].ticks, way(moving, moment)
    copy_ticks!(to, own)
    empty!(to.shares)
    foreach(i -> push!(to.shares, share_of(moving, i, away)), 1:length(own.values))
    ends = mix(own.place, other.place, away)
    along(value) = mix(place_on(own, value), place_on(other, value), away)
    first, second = own.limits
    slope = (along(second) - along(first)) / (second - first)
    to.limits = (first + (ends[1] - along(first)) / slope, first + (ends[2] - along(first)) / slope)
    to.place = ends
    to.across = mix(own.across, other.across, away)
    return nothing
end


# ## Frames

"""
Write the commands for the frame at the time `now`, in seconds from any start, and return them. The other arguments are those of
[`draw!`](@ref). Without a transition and an animation, this is the same as `draw!`.
"""
function draw_now!(core::At{Core}, now::Float64, width::Int, height::Int, px::Float32)
    open_list!(core)
    core.now = now
    is_playing(core) && start_painters!(core.play.first, now)
    if !isempty(core.states)
        start_painters!(core.states[1], now)
        advance!(core, core.states[1], now)
    end
    is_playing(core) && run_clocks!(core, now)
    is_playing(core) || return draw!(core, width, height, px)
    find_moment!(core, KEPT, 1, 0.0f0)
    return draw_figure!(core, core.between.figure, width, height, px)
end

# Bring the clocks to the time `now`, and end those that are at their end.
function run_clocks!(core::At{Core}, now::Float64)
    play = core.play
    clocks, runs = play.clocks, 0
    for n in 1:length(clocks)
        clock = clocks[n]
        ## The first frame can take long, because it may need new shaders. So in a window, the time runs from the second one on.
        began = clock.frames < 2 ? now : clock.began
        share = (now - began) / clock.seconds
        if !(share < 1)
            end_clock!(core, clock.number)
            continue
        end
        runs += 1
        moment = clamp(eased(play.eases, clock, max(share, 0.0)), 1.0f-6, 1.0f0)
        clocks[runs] = Clock(clock.number, clock.seconds, began, min(clock.frames + 1, 2), moment, clock.before, clock.count)
    end
    runs == length(clocks) && return nothing
    set_length!(clocks, runs)
    runs == 0 && return end_play!(core)
    forget_unused!(core)
    return nothing
end
function end_clock!(core::At{Core}, number::Int)
    for plot in core.states[1].plots
        plot.clock == number && (plot.clock = 0)
    end
    foreach(scene -> scene.clock == number && (scene.clock = 0), core.states[1].scenes)
    foreach(scene -> scene.clock == number && (scene.clock = 0), core.play.first.scenes)
    foreach(plot -> plot.clock == number && (plot.exists = false), core.play.first.plots)
    return nothing
end
# Drop the buffers that the kept figure had only for transitions that have ended.
function forget_unused!(core::At{Core})
    play, kept = core.play, core.play.first
    core.plays += 1
    kept.version = core.plays
    used = used_buffers!(new!(play.region, Index(play.region)), kept)
    buffers = new_list!(UInt32, play.region)
    copy_list!(buffers, play.buffers)
    empty!(play.buffers)
    take_buffers!(core, play, buffers, used)
    mark_kept!(core.states[1], used)
    return nothing
end
function end_play!(core::At{Core})
    forget_between!(core)
    foreach(id -> drop_buffer!(core.commands, id), core.play.buffers)
    foreach(array -> (array.is_kept = false), core.states[1].arrays)
    forget_play!(core.play)
    core.play = At{Play}(0)
    return nothing
end

# How much of the change has happened after a `share` of the time, between two entries of the list.
function eased(eases::List{Float32}, clock::Clock, share::Float64)
    clock.count < 2 && return Float32(share)
    at = share * (clock.count - 1)
    whole = unsafe_trunc(Int, at)
    return mix(eases[clock.before + whole + 1], eases[clock.before + whole + 2], Float32(at - whole))
end

# ## Saved figures

"""
Write the commands for a frame of a saved figure, `width` x `height` pixels, and return them. It shows a moment between two states: `first` at 0,
and `second` at 1. For one figure alone, both are the same. The figure is as large as the frame allows, in its middle. The animations of the
two go on to the time `now`.
"""
function draw_saved!(core::At{Core}, now::Float64, first::Int, second::Int, moment::Float32, width::Int, height::Int)
    open_list!(core)
    core.now = now
    a, b = core.states[first], core.states[second]
    for figure in (moment < 1 ? a : b, moment > 0 ? b : a)
        has_part(core, ANIMATION_PART) || continue
        start_painters!(figure, now)
        advance!(core, figure, now)
        start_animations!(core, figure)
    end
    ## The two can have different sizes.
    px, corner = middle(mix(a.size, b.size, clamp(moment, 0.0f0, 1.0f0)), width, height)
    moment <= 0 && return draw_figure!(core, a, width, height, px, corner)
    moment >= 1 && return draw_figure!(core, b, width, height, px, corner)
    find_moment!(core, first, second, moment)
    return draw_figure!(core, core.between.figure, width, height, px, corner)
end
