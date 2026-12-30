# # Playing a transition
#
# The core can turn the figure into its next version by itself, so that a transition runs at the full rate of the screen whatever Julia does
# meanwhile. The message `play` announces it. The core then keeps the figure as the user sees it, and the messages that follow change the figure
# as always:
#
#     messages       play: 1 s   put_plot   put_scene                        put_plot, from a zoom of the user
#                    ──┬──────────┬──────────┬──────────────────────────────────┬─────────────────────────────▶ time
#     first figure     └ kept     │          │                                  │                  let go ┐
#     figure           ───────────┴──────────┴── as it will be ─────────────────┴── as it will be ────────┴───
#     the user sees    the first figure ────▶ moments between the two, for one second ───────────▶ the figure
#
# The program that draws asks for a frame at each refresh of the screen while `is_playing`, and says what time it is. If a `play` comes while
# another one plays, the core keeps the moment that shows, and goes on from there.
#
# To keep the figure costs almost nothing: the kept one has the same buffers, and only an array that changes gets a new one.

"""
Whether a running Julia can change the figure. The core for the webpages of `save` has another method, which returns `false`: see `gen/core/build.jl`. The
compiler then leaves out what only those messages of Julia need, so that readers don't download it.
"""
is_live() = true

# The number of the kept figure, for `draw_between!`.
const KEPT = 0
state_of(core::At{Core}, number::Int) = is_live() && number == KEPT ? core.play.first : core.states[number]

"Whether a transition plays, so that the next frame is another one although no message came."
is_playing(core::At{Core}) = is_live() && address(core.play) != 0
"Whether the figure moves by itself: a transition plays, or the figure has an animation."
is_moving(core::At{Core}) = is_playing(core) || is_animated(core)

# The fields of `play`: the `seconds` that it takes, and `ease`, which says how much of the change has happened after equal parts of that time.
function read_play!(core::At{Core}, r::At{Reader}, count::Int)
    play = keep_shown!(core)
    empty!(play.ease)
    for _ in 1:count
        field = name!(r)
        if field == name"seconds"
            play.seconds = number!(r)
        elseif field == name"ease"
            for _ in 1:list!(r)
                push!(play.ease, Float32(number!(r)))
            end
        else
            skip!(r)
        end
    end
    return nothing
end

# Keep the figure as the last frame shows it.
function keep_shown!(core::At{Core})
    old = core.play
    ## No frame of the last one has been drawn, so it goes on from the same figure.
    is_playing(core) && old.frames == 0 && return old
    play = At{Play}(take(sizeof(Play)))
    address(play) == 0 && fault()
    store!(address(play.region), Region())
    region = play.region
    figure = new!(region, Figure(region))
    store!(address(play), Play(load(Region, address(region)), figure, Items{UInt32}(region), Items{Float32}(region), 0, 0, 0, 0))
    core.plays += 1
    figure.version = core.plays
    live, used = core.states[1], new!(region, Index(region))
    if is_playing(core)
        ## Messages may have changed the figure since the last frame.
        find_moment!(core, KEPT, 1, old.moment)
        ## Let the graphics card mix the arrays now, before the buffers that it reads for this are dropped.
        finish!(core.commands)
        between = core.between
        copy_figure!(core, figure, between.figure, used)
        for (n, (_, k)) in enumerate(between.plots)
            plot = figure.plots[n]
            plot.leaves = k == 0
            ## `add_plot!` doubles the order.
            plot.order = (plot.order + 1) ÷ 2
        end
        foreach(moving -> hold_ticks!(figure.plots[moving.plot].ticks, moving, old.moment), between.ticks)
        take_buffers!(core, play, between.arrays, used)
        take_buffers!(core, play, old.buffers, used)
        forget_play!(core)
    else
        copy_figure!(core, figure, live, used)
    end
    core.play = play
    foreach(array -> (array.is_kept = find(used, UInt64(array.buffer)) != 0), live.arrays)
    return play
end
# Take the buffers that the kept figure uses, and drop the others.
function take_buffers!(core::At{Core}, play::At{Play}, buffers::List{UInt32}, used::At{Index})
    foreach(id -> find(used, UInt64(id)) == 0 ? drop_buffer!(core.commands, id) : push!(play.buffers, id), buffers)
    empty!(buffers)
    return nothing
end

# `used` gets the buffers of the arrays that the copy uses.
function copy_figure!(core::At{Core}, to::At{Figure}, from::At{Figure}, used::At{Index})
    region = to.region
    to.size = from.size
    foreach(i -> push!(to.order, i), from.order)
    for scene in from.scenes
        copy = new_scene!(core, region)
        push!(to.scenes, copy)
        copy_bytes!(numbers_of(copy), numbers_of(scene), 4 * SCENE_NUMBERS)
        copy.exists, copy.name, copy.parent, copy.clear, copy.visible = scene.exists, scene.name, scene.parent, scene.clear, scene.visible
        foreach(number -> push!(copy.lights, number), scene.lights)
    end
    foreach(array -> push!(to.arrays, new!(region, load(ArrayPart, address(array)))), from.arrays)
    for plot in from.plots
        copy = new_plot!(core, region, plot.kind)
        push!(to.plots, copy)
        copy.exists = plot.exists
        plot.exists || continue
        copy.name, copy.scene, copy.order, copy.visible, copy.overdraw = plot.name, plot.scene, plot.order, plot.visible, plot.overdraw
        copy.fxaa, copy.saves_edges, copy.msaa, copy.ftbc = plot.fxaa, plot.saves_edges, plot.msaa, plot.ftbc
        copy.opaque, copy.transparency, copy.height, copy.is_flat, copy.plane = plot.opaque, plot.transparency, plot.height, plot.is_flat, plot.plane
        copy.letters, copy.strings, copy.change = plot.letters, plot.strings, plot.change
        copy_list!(copy.values, plot.values)
        copy_list!(copy.arrays, plot.arrays)
        foreach(number -> number == 0 || put!(used, UInt64(from.arrays[number].buffer), 1), plot.arrays)
        copy_ticks!(copy.ticks, plot.ticks)
        copy_step!(copy.step, plot.step)
        copy_painter!(copy.painter, plot.painter)
        copy_painter!(copy.passing, plot.passing)
        copy.moment = plot.moment
    end
    return nothing
end
function copy_list!(to::List{T}, from::List{T}) where {T}
    set_length!(to, length(from))
    copy_bytes!(to.items.first, from.items.first, length(from) * sizeof(T))
    return nothing
end
function copy_step!(to::At{Step}, from::At{Step})
    to.pipeline, to.first, to.second, to.writes = from.pipeline, from.first, from.second, from.writes
    copy_list!(to.attributes, from.attributes)
    copy_list!(to.parameters, from.parameters)
    return nothing
end
function copy_ticks!(to::At{Ticks}, from::At{Ticks})
    to.limits, to.place, to.across, to.vertical, to.scale = from.limits, from.place, from.across, from.vertical, from.scale
    copy_list!(to.values, from.values)
    copy_list!(to.counts, from.counts)
    copy_list!(to.keys, from.keys)
    copy_list!(to.shares, from.shares)
    return nothing
end

# Give `to` the ticks as they are at a moment: the ends of the axis, the values there, and how much of each tick shows.
function hold_ticks!(to::At{Ticks}, moving::MovingTicks, moment::Float32)
    own, other, away = moving.own, moving.others[1], way(moving, moment)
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

# While a transition plays, a new array gets another buffer, and the kept figure has the old one.
function keep_buffer!(core::At{Core}, array::At{ArrayPart})
    array.is_kept || return nothing
    push!(core.play.buffers, array.buffer)
    array.buffer, array.is_kept = 0, false
    return nothing
end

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
    if !is_playing(core)
        return draw!(core, width, height, px)
    end
    play = core.play
    ## The first frame can take long, because it may need new shaders. So the time runs from the second one on.
    play.frames < 2 && (play.began = now)
    play.frames = min(play.frames + 1, 2)
    share = (now - play.began) / play.seconds
    if !(share < 1)
        end_play!(core)
        return draw!(core, width, height, px)
    end
    play.moment = clamp(eased(play.ease, max(share, 0.0)), 1.0f-6, 1.0f0)
    return draw_between!(core, KEPT, 1, play.moment, width, height, px)
end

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

# The value of the list at `share` of its length, between two entries.
function eased(ease::List{Float32}, share::Float64)
    length(ease) < 2 && return Float32(share)
    at = share * (length(ease) - 1)
    before = unsafe_trunc(Int, at)
    return mix(ease[before + 1], ease[before + 2], Float32(at - before))
end

function end_play!(core::At{Core})
    forget_between!(core)
    foreach(id -> drop_buffer!(core.commands, id), core.play.buffers)
    foreach(array -> (array.is_kept = false), core.states[1].arrays)
    return forget_play!(core)
end
# Give back the memory of the transition.
function forget_play!(core::At{Core})
    play = core.play
    let_go!(play.region)
    let_go(address(play))
    core.play = At{Play}(0)
    return nothing
end
