# # The limits of a part of a plot
#
# While the user zooms along x, the y axis can follow the data in view. That takes the lowest and the highest y between two values of x. The points are on the
# graphics card, and sometimes only there, so the card finds the two numbers, and the host reads them:
#
#     points of the plot ──▶ `limits.wgsl` ──▶ buffer `LIMITS_FOUND` ──▶ host
#     10,000,000                               28 bytes
#
# A line with many points has a box around each block of 16 to 4096 points, for its drawing: see `thinning.wgsl`. For such a line, the shader looks at
# the boxes, and at single points only near the two values of x.

const LIMITS_WORDS = 7

"""
Write the commands that find the box around the part of a plot between `left` and `right`, which are values of x in the units of the positions. `number` is that of the plot in the
figure `state`, and the size and `px` are those of the last picture. The host then reads `LIMITS_WORDS` words from the buffer `LIMITS_FOUND`:
`left`, `right`, the numbers of `limits.wgsl`, and 1, or 0 for a plot that the last picture doesn't show or that has no points.
"""
function find_limits!(core::At{Core}, state::Int, number::Int, left::Float32, right::Float32, width::Int, height::Int, px::Float32, corner::NTuple{2, Float32} = upper_left(core.states[state], height, px))
    figure, list = core.states[state], open_list!(core)
    ## A change since the last picture counts, too.
    start_animations!(core, figure)
    prepare!(core, figure, width, height, px, corner)
    plot = figure.plots[number]
    kind = KINDS[plot.kind]
    works = plot.exists && kind.pieces in (EACH_SEGMENT, EACH_FACE, EACH_POINT) && has_array(plot, kind.roles.position) && is_drawn(core, figure.scenes[plot.scene], plot)
    buffer!(list, LIMITS_FOUND, 4LIMITS_WORDS, STORAGE | READ_BACK)
    write_whole!(list, LIMITS_FOUND, 0, (reinterpret(UInt32, left), reinterpret(UInt32, right), 0, 0, 0, 0, works))
    if works
        has_blocks = plot.way == WITH_FEWER_POINTS
        features = LIMITS | (has_blocks ? BLOCKS : kind.pieces == EACH_SEGMENT ? FIRST : kind.pieces == EACH_FACE ? SECOND : THIRD)
        pipeline = pipeline_for!(core, plot, kind, FINDS_LIMITS, features)
        group!(list, LIMITS_GROUP, pipeline, resources!(core, plot, kind, features))
        compute!(list)
        dispatch!(list, pipeline, LIMITS_GROUP, has_blocks ? cld(plot.selection.count, 64POINTS_IN_BLOCK) : cld(count_pieces(core, plot), TESTED))
    end
    finish!(list)
    core.finished = true
    return list
end
