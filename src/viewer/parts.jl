# # Parts that a webpage can do without
#
# Most figures need only some of this code: one with lines needs no shader for a volume. So `save` leaves out of the core what none of the figures needs
# that share it. What it can leave out comes in *parts*:
#
#     lines.html   ──▶ lines, shapes                   ┐
#                                                      ├──▶ viewer.js with lines, shapes, volume, order
#     brain.html   ──▶ lines, shapes, volume, order    ┘
#
#   - `find_parts!` finds the parts of a figure. `save` asks the core on the desktop for them.
#   - `CODE_OF_PARTS` has the functions and the shaders of each part. `gen/core/parts.jl` writes down where they are in the compiled core, and `src/web_viewer.jl`
#     takes them out.
#   - A core knows its parts, and `has_part` stops it before it calls a function that it lacks.

# Each part has a bit. The first ones are the kinds of plots, in the order of `KINDS`. A text melts only in a transition, so that kind is a part of `moments`.
const PART_NAMES = [:lines, :shapes, :triangles, :meshes, :volume, :voxels, :dashes, :large, :order, :transparency, :animation, :moments, :requests, :smoothing, :live]
bit_of(part::Symbol) = UInt32(1) << (findfirst(==(part), PART_NAMES)::Int - 1)
const VOLUME_PART, DASHES_PART, LARGE_PART, ORDER_PART, TRANSPARENCY_PART, ANIMATION_PART, MOMENTS_PART, SMOOTHING_PART, LIVE_PART =
    bit_of.((:volume, :dashes, :large, :order, :transparency, :animation, :moments, :smoothing, :live))
const ALL_PARTS = typemax(UInt32)
@inline has_part(core::At{Core}, part::UInt32) = core.parts & part != 0

"""
Find the parts that the figure `state` needs, each as a bit. The core has read the figure, and has all parts. `save` adds what the core can't know: which figures share
the viewer, and what JavaScript asks for.
"""
function find_parts!(core::At{Core}, state::Int)
    figure, parts, pieces = core.states[state], UInt32(0), 0
    prepare!(core, figure, whole(figure.size[1]), whole(figure.size[2]), 1.0f0, (0.0f0, 0.0f0))
    finish!(core.commands)
    core.finished = true
    isempty(core.orderings) || (parts |= ORDER_PART)
    frame_colors(core) == PICTURE_COLORS && (parts |= SMOOTHING_PART)
    for plot in figure.plots
        plot.exists && plot.visible || continue
        kind = KINDS[plot.kind]
        parts |= UInt32(1) << (plot.kind - 1)
        sums(plot) && (parts |= TRANSPARENCY_PART)
        has_array(plot, kind.roles.pattern) && (parts |= DASHES_PART)
        (has_painter(plot) || plot.passing.key != 0) && (parts |= ANIMATION_PART)
        (is_large(core, plot) || is_fast_pixel(plot) || can_go_under(plot)) && (parts |= LARGE_PART)
        kind.pieces in (EACH_POINT, EACH_SEGMENT, EACH_PLACE) && (pieces += count_pieces(core, plot) + 1)
    end
    ## The lowest number of pieces that anything in `large.jl` or `order.jl` begins with. Some of it counts the pieces of several plots.
    pieces >= min(LARGE_LINE, MANY_BALLS, FEWEST_NEAREST_FIRST) && (parts |= LARGE_PART)
    for animation in figure.animations
        animation.exists && (parts |= ANIMATION_PART)
    end
    return parts
end

# The functions and the shaders of each part, in the order of `PART_NAMES`. The core never calls these functions without the part, and what only they call goes
# with them. What belongs to several parts stays for each of them. A function of `requests` answers JavaScript.
# `live` is for a figure that a running Julia keeps up to date: `page.js` uses it, and `save` never adds it.
const CODE_OF_PARTS = [
    (name = :lines, functions = [], shaders = [PACKED_KINDS[1].shader]),
    (name = :shapes, functions = [], shaders = [PACKED_KINDS[2].shader, CURVES_SHADER]),
    (name = :triangles, functions = [], shaders = [PACKED_KINDS[3].shader, LIGHTS_SHADER]),
    (name = :meshes, functions = [], shaders = [PACKED_KINDS[4].shader, LIGHTS_SHADER]),
    (name = :volume, functions = [fill_texture!], shaders = [PACKED_KINDS[5].shader, FILLING, LIGHTS_SHADER, BOXES_SHADER]),
    (name = :voxels, functions = [], shaders = [PACKED_KINDS[6].shader, LIGHTS_SHADER, BOXES_SHADER]),
    (name = :dashes, functions = [measure_dashes!], shaders = [LENGTHS]),
    (name = :large, functions = [choose_group_ways!, update_selection!, make_lists!, drop_selection!, choose_points!, write_pixels!, plan_rounds!, draw_round!, drop_covered!, test_pieces!,
        draw_pixels!, draw_selected!, draw_nearest_first!, schedule_scatter!], shaders = [HIDDEN, LISTS, FARTHEST, SORTED, THINNING, PIXELS_SHADER, NEWEST]),
    (name = :order, functions = [set_order!, sort_pieces!, choose_nearest_first!, draw_runs!, draw_nearest_first!], shaders = [ORDER, DISTANCES, NEWEST]),
    (name = :transparency, functions = [draw_transparent!], shaders = [TOGETHER]),
    (name = :animation, functions = [read_animation!, read_parameters!, remove_animation!, advance!, start_animations!, read_painter!, send_painter!], shaders = []),
    (name = :moments, functions = [read_ticks!, read_step!, find_moment!], shaders = [MIX, PACKED_KINDS[MELTING_KIND].shader, CURVES_SHADER]),
    (name = :requests, functions = [viewer_limits, viewer_array, viewer_share, viewer_close], shaders = [FINDS_LIMITS]),
    (name = :smoothing, functions = [smooth_pipeline!], shaders = [SMOOTH]),
    (name = :live, functions = [viewer_draw_now, viewer_movable, viewer_shift, viewer_coast_time, viewer_zoom, read_play!, repeat_steps!], shaders = []),
]
