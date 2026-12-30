# # Large plots
#
# A plot of a million markers often hides most of them behind the others, and most points of a line of a million points change
# nothing on the screen. The graphics card finds out which ones count, and draws only those. It does so anew for each frame, so
# the core never looks at the pieces.
#
# ## Hidden pieces
#
# A piece is a marker, a segment of a line, or a mesh of a mesh scatter plot. A plot of many pieces is drawn *in parts*:
#
#     ┌─────────────────────┐   ┌─────────────────────┐   ┌──────────────────────┐
#     │ draw the pieces     │   │ test every piece:   │   │ draw the pieces that │
#     │ that were visible   │──▶│ does the frame so   │──▶│ are visible but      │
#     │ in the last frame   │   │ far hide it whole?  │   │ missing              │
#     └─────────────────────┘   └──────────┬──────────┘   └──────────────────────┘
#                ▲                         │ the visible pieces,
#                └─────────────────────────┘ for the next frame
#
# A piece is left out only if everything in the rectangle around it is nearer than its nearest corner (`hidden.wgsl`), so the picture is
# the same as with all pieces.
#
# ## Markers in the same place
#
# That rule leaves out few markers of a time series. Each one lies a bit to the right of the one before, so of nearly every marker a rim
# stays visible that is much narrower than a pixel. So of the markers whose centers lie in the same quarter of a pixel, a *place*, only the
# nearest is drawn:
#
#     ┌─────────┬─────────┐
#     │ ·3      │         │      one pixel with its four places, and the centers of five markers:
#     │     ·7  │     ·4  │      of 3 and 7, only 7 is drawn, because it is nearer.
#     ├─────────┼─────────┤      4, 5 and 9 are alone in their places
#     │   ·9    │         │
#     │         │  ·5     │
#     └─────────┴─────────┘
#
# A marker that is left out would stick out by at most the diagonal of a place, 0.7 pixels, so the picture changes a little at the edges of
# a cloud of markers. To change nothing else, all these markers are drawn as well:
#
#   - all of a plot that has several colors in one place: red and blue markers in turn look purple only if the rims of all are there, and
#     a rare color would show too much if the markers around it were missing
#   - those with a stroke, for the same reason
#   - those of less than two pixels, because many of them in one pixel cover more of it than one does
#   - those under a marker that has no color
#   - those of a plot whose markers differ in size, turn or outline
#
# When the markers move on the screen, others are the nearest. So the nearest ones are found before the first drawing, and of the markers
# that were visible in the last frame, those that are covered now are dropped from the list.
#
# ## Markers in order
#
# In a 2D axis the visible markers are drawn in the order of their places on the screen (`sorted.wgsl`), which a graphics card does faster.
# With an M1 Pro, a zoom of 10 million markers at 3000 x 1726 pixels takes, in milliseconds:
#
#     markers of 16 pixels       hidden ones left out    and one for each place    and in order
#     sorted by x                448                     100                       57
#     in no order                 90                      87                       75
#
# Only a tie can come out differently. Where two meshes cross, a place in a pixel can have the same depth in both, and then the one that
# is drawn later is on top. That can be the other one for a single frame, in which one of them comes into sight.
#
# The parts belong to a group of scenes, which share their depths. A plot *hides* what lies behind it if it is opaque, and all plots of
# the group that hide something come first. Then come those that mix with what is behind them, such as a text with its
# soft edges, and at last, in space, those that something shows through (`order.jl`),
# and those whose colors are mixed without an order (`draw_transparent!`):
#
#     visible in the last frame ──▶ test ──▶ missing ──▶ plots that mix ──▶ plots without an order
#
# ## Layers
#
# This changes the order of drawing, which is right only if the depth alone decides what is on top. In a 2D axis, all plots
# usually have one depth, and what is drawn later is on top. So there the order of drawing becomes the depth. All pieces of the group
# are numbered from the back to the front, and `piece_depth` in `common.wgsl` turns such a number, the *layer*, into a depth:
#
#     drawn first ─────────────────────────────────────────────▶ drawn last
#     ┌──────────────────┬──────────────────────────────┬──────────────┐
#     │ grid: 12 lines   │ scatter: 1,000,000 markers   │ text: 9 signs│
#     │ layers 0 to 11   │ layers 12 to 1,000,011       │ 1,000,012 on │
#     └──────────────────┴──────────────────────────────┴──────────────┘
#     farthest ─────────────────────────────────────────────────▶ nearest
#
# With layers, a plot that is drawn whole can start with its last marker, the nearest one, so that the graphics card skips what this one hides.
#
# If neither the depth nor layers can decide it, each plot is drawn whole. An example is a mesh scatter plot in a 2D axis, because its
# meshes have heights of their own.
#
# ## Markers as pixels
#
# The markers `FastPixel()` have no soft edges, and each covers whole pixels. A computation writes them into the picture without triangles, whatever their
# number: see `pixels.wgsl`, and "How `FastPixel()` is drawn" below. Large and see-through markers are rectangles that cover the same pixels.
#
# ## Lines with fewer points
#
# A line without transparency that keeps its directions on the screen, as in a 2D axis, is drawn with the points that `choose_copies!` chooses,
# if they are fewer than it has: see "The coarser copies of a line". For that, the color and the width have to be the same all along the line,
# because the points that are left out would take theirs with them. It also can't have dashes, because they follow the length through all points.

# ## Plots from the newest piece on
#
# A line with transparency gets darker where it crosses itself, and in a dense one, thousands of segments can lie on a pixel. But after the newest
# ones, nothing shows through any more. So such a line is drawn on an empty texture, the newest segment first and each other one under it. Every
# pixel has a counter, and once it is at 0, the graphics card skips the pixel:
#
#     opacity 0.5, a counter from 3     segment 9     segment 8     segment 7     segments 1 to 6
#     opacity of the pixel              0.5           0.75          0.875         skipped
#     counter                           2             1             0
#
# Then the pixels whose counter is at 0 become opaque in the color that they have, because the segments that they didn't take look like those above
# them. At last, `newest.wgsl` puts the texture onto the frame, in the layer of the line. An opaque line is one with the opacity 1, whose counters
# start lower. Markers with transparency are drawn in the same way. Milliseconds for a frame of 1 million points with a color for each, 2560 x 1440
# pixels and an M1 Pro:
#
#                                                         all pieces    from the newest on
#     line, noise around a curve, dashed, opacity 0.3     414             8.4
#     line, noise around a curve, opaque                   34             4.5
#     line, random walk, opaque                             7.5           3.9
#     circles of 9 pixels along a noisy curve, 0.3         33             7.6
#     circles of 9 pixels at random places, 0.3            21            17
#     stars of 20 pixels at random places, 0.3            190           100
#
# Two things make most of the difference between 10 and 26 ms for the noise: a short shader for the pixels, and few numbers that the corners pass to it.
#
# A piece also counts at the pixels in its rectangle that it doesn't color. In a dense plot, the newest pieces can use up the counter of a pixel in this
# way, and it would stay empty. Leaving such pixels out in the shader prevents that, and the shader for markers with an outline does so. For lines and
# circles it is too slow: the noise takes 21 ms then and not 8, because the graphics card can skip a full pixel only after its shader has run. So a line
# leaves a trace of its color there, too faint to see, and a pixel whose counter is at 0 takes that color. The gaps between dashes stay empty. A circle
# or another marker without an outline counts only inside of its shape: see "Where a marker counts" in `shapes.wgsl`. Opaque markers gain nothing from
# all this, because the depth already skips what lies behind them.
#
# In space, a nearer piece can be older, so there the pieces are sorted first: see "From the nearest piece on" in `order.jl`.
#
# The texture is as large as the frame, with 8 bytes for the color of a pixel and 1 for its counter. All plots of the figure share it, so many large
# plots need no more memory than one. The plots of an axis go under each other as their pieces do, the last plot first, and the counters skip what
# an earlier plot hides. Small lines and markers between two large plots go there too. Axes that lie next to each other use different parts of the
# texture. But a text, an image or a mesh between two large plots is drawn on the frame itself, and has to come after the lower one. So the texture
# is used again, in a second *round*:
#
#     plots of an axis          on the texture                 on the frame
#
#     line C, large      ┐
#     markers, small     ├──▶   round 2: C, then the markers   4. round 2
#     line B, large      ┘      and B under it
#     text                                                     3. text
#     line A, large      ───▶   round 1: A                     2. round 1
#     grid                                                     1. grid
#
# Most figures have one round. Then the texture keeps what it has, and only the axes in which a large plot changed or moved are drawn again.

# The fewest pieces of a plot that is drawn in parts. A smaller plot is drawn whole, because the test can take longer than drawing the
# hidden pieces. Milliseconds for a picture of 3000 x 1726 pixels, with an M1 Pro:
#
#     markers      on a sphere         loose in space      in a plane, with layers
#                  whole   in parts    whole   in parts    whole   in parts
#     125,000        7.4        5.1      1.3        3.8      5.8        5.8
#     250,000       12.6        7.6      3.7        6.2     10.6        7.2
#     500,000       24.1       12.6      4.9        6.4     19.3       10.8
#     1,000,000     52.9       23.7      8.7       10.1     39.5       18.2
#
# In a loose cloud, few markers hide others, so the test only costs time, and never more than 2.5 ms.
const LARGE = 250_000
# Circles without a stroke and markers that are drawn as plain triangles have a shorter shader (`ROUND` and `SOLID`), so drawing hidden ones costs
# less. The last piece of a flat plot is also drawn first, if the plot has `LARGE_REVERSED` pieces or more. The graphics card then skips most pixels
# of the pieces behind it. The same measurement for circles of 9 pixels in a picture of 2560 x 1440. The star marks the way that is used:
#
#                  in no order in a plane            a time series             on a sphere       loose in space
#                  whole  reversed  in parts    whole  reversed  in parts    whole  in parts    whole  in parts
#     100,000      1.6      1.6 *                 1.6      1.6 *              1.0 *              1.0 *
#     250,000      3.2      2.9 *     7.2         2.5      1.9 *     6.1      2.1 *    2.6       2.7 *    2.8
#     1,000,000   15.2     11.0      11.2 *       8.7      5.6      10.5 *    7.5      6.3 *    10.9      7.5 *
#     3,000,000   59       34        19.5 *      26       15        18.9 *   30       15.6 *    35       18.0 *
#     10,000,000 211      167        47   *      92       50        36.5 *  127       48.7 *   185       53.3 *
const LARGE_SHORT, LARGE_REVERSED = 1_000_000, 20_000
# The segments of a line in space hide each other less than markers do, so they have a limit of their own. A mesh scatter plot counts
# the triangles of all its meshes. The same measurement, for balls of 98 triangles:
#
#     line in space    whole   in parts       balls      whole   in parts
#     500,000            4.9        8.7       50,000       3.7        5.1
#     1,000,000          9.9       10.4       100,000      6.3        7.4
#     3,000,000         23.6       15.8       200,000     12.5        8.9
const LARGE_IN_SPACE, LARGE_TRIANGLES = 1_000_000, 19_200_000
# The fewest spheres that are drawn without triangles, and in parts (see `meshes.wgsl`), and their largest radius in pixels. Without triangles, the time
# grows with the pixels that the spheres cover, and with triangles it grows with the number of spheres. So large spheres are faster with triangles.
# Milliseconds for a picture of 2560 x 1440 pixels, with an M1 Pro, for Makie's sphere of 1058 triangles. The star marks the way that is used:
#
#                  radius       loose in space           on a sphere
#                  in pixels    triangles  without       triangles  without
#     10,000       16              6.8        3.6 *         7.7        4.2 *
#     10,000       54             10.7 *      6.5          11.2 *     28
#     50,000       27              4.4 *      5.5          32   *     36
#     100,000      5              28          5.5 *        36          5.8 *
#     100,000      16              7.6        6.0 *        67         27   *
#     100,000      54              5.1 *     14.9         121   *    315
#     1,000,000    5             183         20   *       560         44   *
const MANY_BALLS, LARGEST_BALL = 10_000, 20
# The fewest points of a line that is drawn with fewer. With 20,000 points both ways take 8 ms, and with 125,000 it is 50 ms against 17.
const LARGE_LINE = 20_000
# How many segments a pixel takes of a line without transparency, and how many more of a fainter one, divided by its opacity. With these numbers, 3
# pixels in 1,000 of a noisy line of a million points with the opacity 0.3 differ by more than 2 % from the line with all segments, and 10 with 0.1.
const FEWEST_LAYERS, OPACITIES = 12, 6.0f0
# After how many markers without an outline a square follows that counts, as in `shapes.wgsl`: one of 1, 2, 4 and 8.
const SQUARE_AFTER = 2
# The most pieces of several plots that are drawn on that texture in one pass. Six axes with a line of a million points each take 32 ms in one pass on
# an M1 Pro, and 24 ms with a pass for each.
const MOST_AT_ONCE = 1_000_000
# The number of layers that `piece_depth` in `common.wgsl` has depths for, and the most pieces that `lists.wgsl` can list.
const MOST_LAYERS, MOST_PIECES = 200_000_000, 1024 * 65535

# ### How `FastPixel()` is drawn
#
# If all markers of a plot have the same size, each writes only one of its pixels, and the steps after that give it its size: see `pixels.wgsl`. They go only over
# the parts of the scene that have markers, so few markers cost little.
#
# A marker of more than `LONGEST_SIDE` pixels is a rectangle of two triangles, which covers the same pixels. So is each marker of a plot that something shows
# through, because `pixels.wgsl` keeps only the nearest marker of a pixel, while such a plot mixes the colors of several.

# The longest side of a marker that is drawn as pixels, as in `pixels.wgsl`.
const LONGEST_SIDE = 16
const FAST_PIXEL = 6   # the number of the shape: see `SHAPES`
is_fast_pixel(plot::At{Plot}) = KINDS[plot.kind].pieces == EACH_POINT && value_of(plot, KINDS[plot.kind], KINDS[plot.kind].roles.shape) == FAST_PIXEL

# How the markers `FastPixel()` of a plot are drawn:
#
#     GATHERED_AS_PIXELS    each marker writes one, and the shader that shows the pixels looks for markers beside each pixel
#     SPREAD_AS_PIXELS      each marker writes one, and two more computations spread it over the others
#     SMALL_AS_PIXELS       the markers have different sizes: the small ones write all of their pixels, and the large ones are rectangles
#     ALL_PIECES            all are rectangles
function way_as_pixels(core::At{Core}, scene::At{Scene}, plot::At{Plot})
    is_fast_pixel(plot) && features_of(core, plot, ALL_PIECES) & SOLID != 0 || return ALL_PIECES
    count = count_pieces(core, plot)
    ## A test draws rectangles, to compare them.
    count >= core.fewest_pieces || return ALL_PIECES
    kind = KINDS[plot.kind]
    pixels = prod(pixels_of(core, scene))
    10 * pixels <= core.largest_buffer && prod(pixel_tiles(core, scene)) <= 65535 || return ALL_PIECES
    if has_array(plot, kind.roles.size) || camera(scene, space_of(plot, kind.roles.markerspace))[12] != 0
        return count <= MOST_PIECES ? SMALL_AS_PIXELS : ALL_PIECES
    end
    sides = sides_of(core, scene, plot)
    ## The shader rounds the sides in the same way: see `whole_sides` in `common.wgsl`.
    longest = floor(max(sides[1], sides[2]) + 0.501)
    longest <= LONGEST_SIDE || return ALL_PIECES
    return longest <= 2 ? GATHERED_AS_PIXELS : SPREAD_AS_PIXELS
end
is_as_pixels(plot::At{Plot}) = plot.way in (GATHERED_AS_PIXELS, SPREAD_AS_PIXELS, SMALL_AS_PIXELS)
# How many pixels of the scene are in the picture, with the margin for markers that begin outside, in whole tiles: see `pixels.wgsl`.
function pixels_of(core::At{Core}, scene::At{Scene})
    _, _, width, height = on_screen(core, place(core, scene.area))
    return (TILE_SIDE * cld(width + LONGEST_SIDE, TILE_SIDE), TILE_SIDE * cld(height + LONGEST_SIDE, TILE_SIDE))
end
# How many numbers `pixels.wgsl` needs: two for each pixel, a byte for each if the markers are spread, two for each tile, and three to compute for each tile.
function numbers_as_pixels(core::At{Core}, scene::At{Scene}, plot::At{Plot})
    pixels = prod(pixels_of(core, scene))
    return 2 * pixels + (plot.way == SPREAD_AS_PIXELS ? pixels ÷ 4 : 0) + 2 * prod(pixel_tiles(core, scene)) + 3
end
# One number for both. If it changes, the pixels need a new buffer.
shape_of((width, height)) = width << 24 + height
# How many tiles these have along each side, and how many pixels a tile has there, as in `pixels.wgsl`.
pixel_tiles(core::At{Core}, scene::At{Scene}) = ((width, height) = pixels_of(core, scene); (width ÷ TILE_SIDE, height ÷ TILE_SIDE))
const TILE_SIDE = 16
# The sides in pixels of the markers of a plot in which all have the same size, before `pixels.wgsl` rounds them.
function sides_of(core::At{Core}, scene::At{Scene}, plot::At{Plot})
    kind = KINDS[plot.kind]
    m = camera(scene, space_of(plot, kind.roles.markerspace))
    size, scale = 4 * place(kind, kind.roles.size), 4 * place(kind, kind.roles.scale)
    share = core.px / abs(m[16]) / 2
    return (share * scene.area[3] * abs(plot.values[size + 1] * plot.values[scale + 1] * m[1]), share * scene.area[4] * abs(plot.values[size + 2] * plot.values[scale + 2] * m[6]))
end

# The limit above for markers or a line in space.
function fewest_in_parts(core::At{Core}, plot::At{Plot})
    ## A line has one segment less than points.
    KINDS[plot.kind].pieces == EACH_SEGMENT && return LARGE_IN_SPACE - 1
    return features_of(core, plot, ALL_PIECES) & (SOLID | ROUND) == 0 ? LARGE : LARGE_SHORT
end
# Whether a plot has as many pieces as its limit above, or as the limit of a test.
function is_large(core::At{Core}, plot::At{Plot})
    kind, count = KINDS[plot.kind], count_pieces(core, plot)
    count <= MOST_PIECES || return false
    kind.pieces in (EACH_POINT, EACH_SEGMENT, EACH_PLACE) || return false
    ## A line in a plane is drawn from its newest segment on.
    kind.pieces == EACH_SEGMENT && plot.is_flat && return false
    core.fewest_pieces > 0 && return count >= core.fewest_pieces
    kind.pieces == EACH_PLACE || return count >= fewest_in_parts(core, plot)
    features_of(core, plot) & BALL == 0 || return true
    return count * length(array_of(core, plot, kind.roles.faces)) >= LARGE_TRIANGLES
end

# Whether the meshes of a plot are many small spheres. The usual one of them decides it for all.
function are_small_balls(core::At{Core}, scene::At{Scene}, plot::At{Plot})
    kind = KINDS[plot.kind]
    kind.pieces == EACH_PLACE && count_pieces(core, plot) >= MANY_BALLS || return false
    first = 4 * place(kind, kind.roles.ball)
    x, y, z, radius = plot.values[first + 1], plot.values[first + 2], plot.values[first + 3], Float64(plot.values[first + 4])
    radius > 0 || return false
    m, model, up = plot_to_picture(scene, plot), model_of(plot), camera(scene, space_of(plot, kind.roles.space))
    value_of(plot, kind, kind.roles.transform_marker) > 0 && (radius *= root(model[1]^2 + model[2]^2 + model[3]^2))
    distance = m[4] * x + m[8] * y + m[12] * z + m[16]
    return core.px * scene.area[4] / 2 * radius * root(up[2]^2 + up[6]^2 + up[10]^2) <= LARGEST_BALL * distance
end

# Whether nothing shows through a piece of the plot, not even at its edges.
hides(core::At{Core}, plot::At{Plot}) = plot.way != NEWEST_FIRST && !is_soft(core, plot) && can_hide(core, plot)
# Whether an opaque plot mixes its edges with what lies behind it while it is drawn. That needs what lies behind to be there already, so only a line in a plane does it,
# where the order of drawing says what lies behind. In space, a line is drawn once with hard edges, and so is each marker, because of those that it hides. Its
# shader saves where the edges are, and `smooth.wgsl` mixes them when the frame is finished.
is_soft(core::At{Core}, plot::At{Plot}) = plot.saves_edges && plot.is_level && KINDS[plot.kind].pieces == EACH_SEGMENT && plot.way != NEWEST_FIRST
# Find the lines that lie in a plane across the view, all at one depth.
function find_level_lines!(core::At{Core}, figure::At{Figure})
    for plot in figure.plots
        plot.exists || continue
        is_level = plot.is_flat && flat_depth(figure.scenes[plot.scene], plot) >= 0
        shows_edges = !are_tiles(core, plot)
        plot.changed |= is_level != plot.is_level || shows_edges != plot.shows_edges
        plot.is_level, plot.shows_edges = is_level, shows_edges
    end
    return nothing
end
# Markers with straight sides and a size in the units of the data are often tiles beside each other, such as those of `hexbin`. Between two soft edges, the background
# would show. `FastPixel()` asks for hard edges.
function are_tiles(core::At{Core}, plot::At{Plot})
    kind = KINDS[plot.kind]
    kind.pieces == EACH_POINT && has_plain_shape(plot, kind) || return false
    return space_of(plot, kind.roles.markerspace) != PIXELS || value_of(plot, kind, kind.roles.shape) == FAST_PIXEL
end
function can_hide(core::At{Core}, plot::At{Plot})
    plot.opaque && !plot.overdraw && !plot.transparency || return false
    features = features_of(core, plot, ALL_PIECES)
    return features & SOLID != 0 || features & HARD != 0 || KINDS[plot.kind].pieces in (EACH_FACE, EACH_PLACE) && features & (PRESENCE | PAINTED) == 0
end

# Decide for each plot how it is drawn.
function choose_ways!(core::At{Core}, figure::At{Figure})
    if !has_part(core, LARGE_PART)
        for plot in figure.plots
            way = plot.ordering > 0 ? FARTHEST_FIRST : ALL_PIECES
            plot.changed |= way != plot.way
            plot.way = way
        end
        return nothing
    end
    foreach(plot -> plot.exists && choose_copies!(core, figure.scenes[plot.scene], plot), figure.plots)
    fewest = core.fewest_pieces > 0 ? core.fewest_pieces : LARGE_LINE
    is_needed = false
    for plot in figure.plots
        is_needed |= plot.exists && (is_fast_pixel(plot) || is_thinned(plot) || plot.way != ALL_PIECES || plot.ordering > 0 || plot.has_layers || count_pieces(core, plot) + 1 >= fewest || KINDS[plot.kind].pieces == EACH_PLACE)
    end
    is_needed || return nothing
    for group in figure.groups
        plots = empty!(core.group_plots)
        for i in figure.order
            scene = figure.scenes[i]
            scene.group == group.scene || continue
            for k in scene.plots
                is_in(group, scene, figure.plots[k]) && is_drawn(core, scene, figure.plots[k]) && push!(plots, k)
            end
        end
        choose_group_ways!(core, figure, group, plots)
    end
    share_pixels!(core, figure)
    return nothing
end

# Decide it for the plots of a group, which are in the order of drawing.
@noinline function choose_group_ways!(core::At{Core}, figure::At{Figure}, group::Group, plots::List{Int})
    in_parts = as_pixels = reverses = goes_under = false
    for k in plots
        plot = figure.plots[k]
        scene = figure.scenes[plot.scene]
        small = are_small_balls(core, scene, plot)
        plot.changed |= small != plot.are_small_balls
        plot.are_small_balls = small
        if way_as_pixels(core, scene, plot) != ALL_PIECES
            as_pixels = true
        elseif needs_parts(core, scene, plot)
            in_parts = true
        elseif is_reversible(core, plot)
            reverses = true
        end
        goes_under |= can_go_under(core, plot)
    end
    ## A graphics card may round the same depth in another way when it computes a marker than when it draws a line. Layers are exact.
    layers = (in_parts || as_pixels || reverses || goes_under) && find_depths!(core, figure, plots)
    in_parts = in_parts && keeps_order(core, figure, plots, layers)
    layers &= in_parts || as_pixels || reverses || goes_under
    if layers
        ## From the back to the front. A plot whose colors `draw_transparent!` mixes comes last, so it lies above the others at its depth.
        ranked = empty!(core.ranked)
        for i in plots
            push!(ranked, Ranked(-figure.plots[i].depth, sums(figure.plots[i]), i))
        end
        take_sorted!(plots, core)
    end
    layers && goes_under && find_between!(core, group)
    next, in_parts_now = 0, false
    for k in plots
        plot = figure.plots[k]
        scene = figure.scenes[plot.scene]
        way = way_as_pixels(core, scene, plot)
        ## Without layers, two markers in a plane have one depth, and a large one drawn as a rectangle would not know which comes later.
        way == SMALL_AS_PIXELS && !layers && looks_along_axis(scene, plot) && (way = ALL_PIECES)
        if way != ALL_PIECES
            plot.changed |= plot.selection.pixels != shape_of(pixels_of(core, scene))
        else
            way = plot.ordering > 0 ? FARTHEST_FIRST : is_thinned(plot) ? WITH_FEWER_POINTS : layers && goes_under && plot.is_between ? NEWEST_FIRST : in_parts && needs_parts(core, scene, plot) ? IN_PARTS :
                layers && can_go_under(core, plot) ? NEWEST_FIRST : ALL_PIECES
        end
        plot.changed |= way != plot.way || layers != plot.has_layers
        ## Each way has other buffers.
        way != plot.way && (plot.selection.is_outdated = true)
        plot.way, plot.has_layers = way, layers
        in_parts_now |= way == IN_PARTS
        keeps_nearest = way == IN_PARTS && can_keep_nearest(core, plot)
        plot.changed |= keeps_nearest != plot.keeps_nearest
        plot.keeps_nearest = keeps_nearest
        roles = KINDS[plot.kind].roles
        set_value!(plot, roles.last_first, 1, Float32(way == NEWEST_FIRST || layers && way == ALL_PIECES && is_reversible(core, plot)))
        set_value!(plot, roles.layers, 1, layers ? Float32(next >> 16) : -1.0f0)
        layers || continue
        set_value!(plot, roles.layers, 2, Float32(next & 0xffff))
        set_value!(plot, roles.layers, 3, Float32(plot.depth))
        next += count_layers(core, plot)
    end
    in_parts_now && make_farthest!(core, figure, plots)
    return nothing
end

# Let the plots of a scene share the buffer for their pixels if they write them in the same way: see `pixels.wgsl`. The first of them, the *holder*, has the buffer.
@noinline function share_pixels!(core::At{Core}, figure::At{Figure})
    for i in figure.order
        scene, before = figure.scenes[i], 0
        for (n, k) in enumerate(scene.plots)
            plot = figure.plots[k]
            is_as_pixels(plot) && is_drawn(core, scene, plot) || continue
            holder = k
            for m in 1:(n - 1)
                other = figure.plots[scene.plots[m]]
                is_as_pixels(other) && is_drawn(core, scene, other) && other.holder == scene.plots[m] && writes_alike(core, scene, plot, other) || continue
                holder = scene.plots[m]
                break
            end
            ## The holder comes first here. If it gets a new buffer, the others have to read that one.
            first = figure.plots[holder]
            plot.selection.is_outdated |= holder != plot.holder || first.selection.is_outdated || first.selection.count != count_pieces(core, first) || first.selection.pixels != shape_of(pixels_of(core, scene))
            plot.changed |= plot.selection.is_outdated
            plot.holder = holder
            count = count_pieces(core, plot)
            for (at, number) in enumerate((before >> 16, before & 0xffff, count >> 16, count & 0xffff))
                set_value!(plot, KINDS[plot.kind].roles.before, at, Float32(number))
            end
            before += count
        end
        ## If a plot disappears, the markers that it has hidden have to be written again.
        for k in scene.plots
            plot, sharing = figure.plots[k], UInt64(0)
            is_as_pixels(plot) && plot.holder == k && is_drawn(core, scene, plot) || continue
            for m in scene.plots
                shares_with(core, scene, figure.plots[m], k) && (sharing = mixed(sharing, UInt64(m)))
            end
            plot.changed |= sharing != plot.sharing
            plot.sharing = sharing
        end
    end
    return nothing
end
shares_with(core::At{Core}, scene::At{Scene}, plot::At{Plot}, holder::Int) = is_as_pixels(plot) && plot.holder == holder && is_drawn(core, scene, plot)
# If each marker writes only its first pixel, the sides of all have to be the same.
writes_alike(core::At{Core}, scene::At{Scene}, plot::At{Plot}, other::At{Plot}) =
    plot.way == other.way && (plot.way == SMALL_AS_PIXELS || sides_of(core, scene, plot) == sides_of(core, scene, other))

is_part(core::At{Core}, plot::At{Plot}) = is_large(core, plot) && !has_array(plot, KINDS[plot.kind].roles.pattern) && (sums(plot) || can_hide(core, plot))

# Whether the last piece of a plot that is drawn whole comes first, once the markers have layers.
is_reversible(core::At{Core}, plot::At{Plot}) = KINDS[plot.kind].pieces in (EACH_POINT, EACH_SEGMENT) && count_pieces(core, plot) >= LARGE_REVERSED && !has_array(plot, KINDS[plot.kind].roles.pattern) && can_hide(core, plot)

# Change number `i` of an attribute that has one value for the whole plot.
function set_value!(plot::At{Plot}, attribute, i::Int, value::Float32)
    i += 4 * place(KINDS[plot.kind], attribute)
    plot.changed |= plot.values[i] != value
    plot.values[i] = value
    return nothing
end

# All triangles between points have one layer, because such a plot is drawn whole.
count_layers(core::At{Core}, plot::At{Plot}) = KINDS[plot.kind].pieces == EACH_FACE ? 1 : count_pieces(core, plot)

# Find the depths of the plots, and return whether all of them are flat, so that they can have layers.
function find_depths!(core::At{Core}, figure::At{Figure}, plots::List{Int})
    count = 0
    for k in plots
        plot = figure.plots[k]
        plot.depth = flat_depth(figure.scenes[plot.scene], plot)
        plot.depth >= 0 || return false
        count += count_layers(core, plot)
    end
    return count <= MOST_LAYERS
end

# Whether the picture stays the same if the plots that hide something are drawn first, and their missing pieces last of those.
function keeps_order(core::At{Core}, figure::At{Figure}, plots::List{Int}, layers::Bool)
    for (n, k) in enumerate(plots)
        plot = figure.plots[k]
        can_hide(core, plot) || continue
        in_line = !layers && looks_along_axis(figure.scenes[plot.scene], plot)
        ## Two pieces of it can have one depth, and then the later one has to be on top.
        in_line && is_large(core, plot) && return false
        for i in 1:(n - 1)
            before = figure.plots[plots[i]]
            (can_hide(core, before) || before.see_through || sums(before)) && continue
            in_line && looks_along_axis(figure.scenes[before.scene], before) && return false
        end
    end
    return true
end

# Whether the depth of a point of the plot depends on only one of its coordinates x, y and z, as in a 2D axis or in a 3D scene seen from
# straight above.
function looks_along_axis(scene::At{Scene}, plot::At{Plot})
    m = plot_to_picture(scene, plot)
    changes = ntuple(k -> max(abs(m[4k - 1]), abs(m[4k])), Val(3))
    smallest = 1.0e-6 * max(changes[1], changes[2], changes[3])
    return (changes[1] > smallest) + (changes[2] > smallest) + (changes[3] > smallest) <= 1
end

@noinline model_of(plot::At{Plot}) = (before = 4 * place(KINDS[plot.kind], KINDS[plot.kind].roles.model); ntuple(i -> Float64(plot.values[before + i]), Val(16)))
space_of(plot::At{Plot}, i::Int) = unsafe_trunc(Int, value_of(plot, KINDS[plot.kind], i))
plot_to_picture(scene::At{Scene}, plot::At{Plot}) = times(camera(scene, space_of(plot, KINDS[plot.kind].roles.space)), model_of(plot))

# Whether the depths that a matrix gives don't depend on x and y, and nothing gets smaller with its distance.
is_across(m::Matrix4) = m[3] == 0 && m[7] == 0 && m[4] == 0 && m[8] == 0 && m[12] == 0 && abs(m[16] - 1) < 1.0e-5

# The depth of all points of a flat plot, from 0 for the nearest to 1 for the farthest. It is -1 if the points have several depths, or lie
# outside of what the camera shows. This computes the same as the shaders do.
function flat_depth(scene::At{Scene}, plot::At{Plot})
    plot.is_flat || return -1.0
    kind = KINDS[plot.kind]
    z, offset = Float64(plot.plane[1]), Float64(plot.plane[2])
    shift = Float64(value_of(plot, kind, kind.roles.depth_shift))
    if kind.pieces in (EACH_POINT, EACH_STRING)
        space, own = space_of(plot, kind.roles.space), space_of(plot, kind.roles.markerspace)
        model = model_of(plot)
        to_own = space == own ? model : times(inverse(camera(scene, own)), times(camera(scene, space), model))
        to_clip = camera(scene, own)
        is_across(to_own) && is_across(to_clip) || return -1.0
        if kind.pieces == EACH_POINT && value_of(plot, kind, kind.roles.transform_marker) > 0
            is_across(model) || return -1.0
            offset *= model[11]
        end
        z = to_clip[11] * (to_own[11] * z + to_own[15] + offset) + to_clip[15]
    else
        m = plot_to_picture(scene, plot)
        is_across(m) || return -1.0
        z = m[11] * z + m[15]
        kind.pieces == EACH_SEGMENT && (shift /= 2)
    end
    depth = 0.5z + 0.5 + shift
    shown = clamp(depth, 0.0, 1.0)
    return abs(depth - shown) <= 1.0e-6 ? shown : -1.0
end

# Whether the plot is a line that the shader draws with fewer points in this frame, or whether only the markers near the view are drawn.
is_thinned(plot::At{Plot}) = !isempty(plot.chosen)
# Whether the graphics card has to find the pieces to draw, because the core didn't choose them.
needs_parts(core::At{Core}, scene::At{Scene}, plot::At{Plot}) =
    is_part(core, plot) && !is_thinned(plot) && (KINDS[plot.kind].pieces != EACH_SEGMENT || !has_boxes(core, scene, plot))
# Whether the core can choose the points of the plot: it knows the boxes around them, and the plot has no transparency and lies in an axis whose sides follow x and y.
function has_boxes(core::At{Core}, scene::At{Scene}, plot::At{Plot})
    kind = KINDS[plot.kind]
    roles = kind.roles
    has_array(plot, roles.position) || return false
    array = array_of(core, plot, roles.position)
    array.measured == length(array) || return false
    if kind.pieces == EACH_POINT
        !isempty(array.boxes) && is_part(core, plot) || return false
        ## The core sees no other arrays, so it can't tell how far these markers reach.
        (has_array(plot, roles.size) || has_array(plot, roles.offset) || has_array(plot, roles.marker_offset)) && return false
        follows_axis(camera(scene, space_of(plot, roles.markerspace))) || return false
    else
        kind.pieces == EACH_SEGMENT && !isempty(array.blocks) && value_of(plot, kind, roles.segments) == 0 && has_one_look(plot) && can_hide(core, plot) || return false
    end
    return follows_axis(plot_to_picture(scene, plot))
end
# Whether x and y of a place alone decide x and y in the picture, without perspective.
function follows_axis(m)
    return m[2] == 0 && m[5] == 0 && m[9] == 0 && m[10] == 0 && m[4] == 0 && m[8] == 0 && m[12] == 0 && m[1] != 0 && m[6] != 0 && abs(m[16] - 1) < 1.0e-5
end

# ### The coarser copies of a line
#
# A screen has only a few thousand pixels from one side to the other, so most points of a long line change nothing. The line is cut into *blocks* of 16 points in a
# row, and four blocks make a larger one, up to 4096 points. A block that is narrower than half a pixel, from left to right or from the bottom to the top, is
# drawn with at most four points: its first and last, and the two at its ends in the other direction. The line through the block covers all between these ends, so it
# looks the same:
#
#         │ highest point                    a block of 256 points, 0.3 pixels wide:
#      ╷  │  ╷                               all its points lie on the line between
#      │╷ │ ╷│                               the highest and the lowest one
#      ││╷│╷││
#      ╵│╵│╵│╵
#       ╵ │ ╵
#         │ lowest point
#
# When a line gets its points, the processor measures each block once. For each zoom or pan, it goes through the blocks from the largest on, and writes the numbers of the
# points to draw into a list for the graphics card:
#
#     block of 4096 points       narrow: 4 points. Outside of the axis: its first and last point
#     └─ 4 blocks of 1024        otherwise look at its four parts, and so on
#        └─ ...
#           └─ 16 points         all of them
#
# A line that needs most of its points has no list, and is drawn as any other.
#
# A flat end of the line can move by less than half the line's width: with all its points, the round joints of the last short segments
# reach past the end, and with fewer points the end is where `cap` puts it.
#
# TODO: The core doesn't see the points that the graphics card computes, for an animation or between two figures. So such a line is drawn with all its points.
const LEVELS = 5
points_in_block(level::Int) = 4 << 2level
# Boxes begin with this level. Smaller blocks have only their sizes, because a box takes more memory.
const FIRST_WITH_BOX = 3
# Where the blocks of a level begin in the list.
function first_block(count::Int, level::Int)
    first = 0
    for l in 1:(level - 1)
        first += cld(count, points_in_block(l))
    end
    return first
end

# What part of the line the axis shows, and how wide and high half a pixel is, in the units of the points.
struct Sight
    low::NTuple{2, Float32}
    high::NTuple{2, Float32}
    half_pixel::NTuple{2, Float32}
end
function sight_of(core::At{Core}, scene::At{Scene}, plot::At{Plot})
    m = plot_to_picture(scene, plot)
    sides = (Float64(scene.area[3]), Float64(scene.area[4])) .* core.px
    scale, origin = (m[1], m[6]), (m[13], m[14])
    ## Two pixels more than the width of the line or than a marker reaches, on each side.
    kind = KINDS[plot.kind]
    is_line = kind.pieces == EACH_SEGMENT
    pixels = is_line ? value_of(plot, kind, kind.roles.width) : max(value_of(plot, kind, kind.roles.strokewidth), 0.0f0) + value_of(plot, kind, kind.roles.glowwidth)
    edge = 1 .+ 2 .* (2 + core.px * Float64(pixels)) ./ sides
    is_line || (edge = edge .+ reach_of_marker(scene, plot, kind))
    a, b = (.-edge .- origin) ./ scale, (edge .- origin) ./ scale
    return Sight(map(Float32, min.(a, b)), map(Float32, max.(a, b)), map(Float32, 1 ./ (sides .* abs.(scale))))
end

# How far a corner of a marker can lie from its point, whatever its rotation, as a share of half the width and of half the height of the axis.
function reach_of_marker(scene::At{Scene}, plot::At{Plot}, kind::At{<:Kind})
    roles = kind.roles
    far = long(plot, kind, roles.marker_offset, 3) + long(plot, kind, roles.offset, 2) + long(plot, kind, roles.size, 2)
    first = 4 * place(kind, roles.scale)
    far *= Float64(max(abs(plot.values[first + 1]), abs(plot.values[first + 2]), abs(plot.values[first + 3])))
    if value_of(plot, kind, roles.transform_marker) > 0
        model = model_of(plot)
        far *= sqrt(sum(abs2, (model[1], model[2], model[3], model[5], model[6], model[7], model[9], model[10], model[11])))
    end
    m = camera(scene, space_of(plot, roles.markerspace))
    return (far * abs(m[1]), far * abs(m[6]))
end
# The length of an attribute with `numbers` numbers that has one value for the whole plot.
function long(plot::At{Plot}, kind::At{<:Kind}, attribute, numbers::Int)
    first, squares = 4 * place(kind, attribute), 0.0
    for i in 1:numbers
        squares += Float64(plot.values[first + i])^2
    end
    return sqrt(squares)
end

@noinline function choose_copies!(core::At{Core}, scene::At{Scene}, plot::At{Plot})
    chosen = plot.chosen
    if !has_boxes(core, scene, plot)
        empty!(chosen)
        return nothing
    end
    array = array_of(core, plot, KINDS[plot.kind].roles.position)
    scene.changed || plot.changed || plot.chosen_from != array.given || return nothing
    plot.chosen_from = array.given
    sight = sight_of(core, scene, plot)
    ## The first time only counts the points. To list a point takes about as long as to draw one, so a list has to leave out more points than it has.
    is_line = KINDS[plot.kind].pieces == EACH_SEGMENT
    count = is_line ? list_points!(Address(0), array, sight) : list_markers!(Address(0), array, sight)
    ## So few markers are drawn as those of a small plot. Of more, the graphics card looks for those that others hide.
    if is_line ? 2count > length(array) : is_many(core, count)
        empty!(chosen)
        return nothing
    end
    set_length!(chosen, count + 1)
    chosen[1] = count % UInt32
    is_line ? list_points!(place_of(chosen, 2), array, sight) : list_markers!(place_of(chosen, 2), array, sight)
    ## The buffer of the list grows with the list.
    plot.selection.room < length(chosen) && (plot.changed = plot.selection.is_outdated = true)
    return nothing
end
# Write the numbers of the points to draw to the address `place`, unless it is 0. Returns how many they are.
function list_points!(place::Address, array::At{ArrayPart}, sight::Sight)
    n = 0
    for i in 0:(cld(length(array), points_in_block(LEVELS)) - 1)
        n = list_block!(place, n, array, LEVELS, i, sight)
    end
    return n
end
# Add the points of a block to the list, which has `n` points. Returns how many it has then.
function list_block!(place::Address, n::Int, array::At{ArrayPart}, level::Int, i::Int, sight::Sight)
    count = length(array)
    at, first = first_block(count, level) + i + 1, points_in_block(level) * i
    last = min(first + points_in_block(level), count) - 1
    if level >= FIRST_WITH_BOX && is_outside(array.boxes[at - first_block(count, FIRST_WITH_BOX)], sight)
        return list_ends!(place, n, first, first, last, last)
    end
    block, start = array.blocks[at], first & ~(points_in_block(LEVELS) - 1)
    left, right, low, high = map(Int, block.ends)
    widened(block.sides[1]) < sight.half_pixel[1] && return list_ends!(place, n, first, start + low, start + high, last)
    widened(block.sides[2]) < sight.half_pixel[2] && return list_ends!(place, n, first, start + left, start + right, last)
    if level > 1
        for k in 4i:min(4i + 3, cld(count, points_in_block(level - 1)) - 1)
            n = list_block!(place, n, array, level - 1, k, sight)
        end
        return n
    end
    for k in first:last
        n = list_point!(place, n, k)
    end
    return n
end
# The same for markers: all points of each block of 256 whose box reaches into the view.
function list_markers!(place::Address, array::At{ArrayPart}, sight::Sight)
    n, count, each = 0, length(array), points_in_block(FIRST_WITH_BOX)
    for i in 0:(cld(count, each) - 1)
        is_outside(array.boxes[i + 1], sight) && continue
        for k in (each * i):(min(each * (i + 1), count) - 1)
            n = list_point!(place, n, k)
        end
    end
    return n
end
is_many(core::At{Core}, count::Int) = count >= (core.fewest_pieces > 0 ? core.fewest_pieces : LARGE)
is_outside(box::Box, sight::Sight) = box.low[1] > sight.high[1] || box.low[2] > sight.high[2] || box.high[1] < sight.low[1] || box.high[2] < sight.low[2]
@inline list_point!(place::Address, n::Int, k::Int) = (place == 0 || store!(after(place, 4n), k % UInt32); n + 1)
# Add the first and the last point of a block, and two others of it. Each point comes once, because a segment without a length has no joint.
function list_ends!(place::Address, n::Int, first::Int, a::Int, b::Int, last::Int)
    low, high = min(a, b), max(a, b)
    n = list_point!(place, n, first)
    first < low < last && (n = list_point!(place, n, low))
    low < high && first < high < last && (n = list_point!(place, n, high))
    last > first && (n = list_point!(place, n, last))
    return n
end

"How many bytes a point in the array `number` of a figure has, if the core needs the points for the coarser copies of a line or for the boxes around markers. Otherwise 0."
function wants_points(core::At{Core}, state::Int, number::Int)
    has_part(core, LARGE_PART) || return 0
    figure = core.states[state]
    number <= length(figure.arrays) || return 0
    array = figure.arrays[number]
    array.source.element == DECIMAL && array.source.width in 2:3 && points_in_block(1) < length(array) <= MOST_PIECES || return 0
    for plot in figure.plots
        kind = KINDS[plot.kind]
        k = kind.roles.position
        plot.exists && kind.pieces in (EACH_SEGMENT, EACH_POINT) && has_array(plot, k) && plot.arrays[k] == number || continue
        is_line = kind.pieces == EACH_SEGMENT
        is_line || is_many(core, length(array)) || continue
        (array.measured < length(array) || is_line && isempty(array.blocks)) && return 4array.source.width
    end
    return 0
end
# Markers need only the boxes, and the blocks of a line take 1 byte for each point.
function is_in_line(core::At{Core}, state::Int, number::Int)
    for plot in core.states[state].plots
        plot.exists && KINDS[plot.kind].pieces == EACH_SEGMENT || continue
        k = KINDS[plot.kind].roles.position
        has_array(plot, k) && plot.arrays[k] == number && return true
    end
    return false
end
# The most points that the core takes at once: 16 of the largest blocks.
const POINTS_AT_ONCE = 2^16
"Measure the blocks of `count` points at the address `place`, from the point `from` of the array on, counted from 0. The points come in their order, `POINTS_AT_ONCE` at a time."
@noinline function read_points!(core::At{Core}, state::Int, number::Int, place::Address, from::Int, count::Int)
    array = core.states[state].arrays[number]
    if from == 0
        forget_points!(array)
        all = first_block(length(array), LEVELS + 1)
        set_length!(array.blocks, is_in_line(core, state, number) ? all : 0)
        set_length!(array.boxes, all - first_block(length(array), FIRST_WITH_BOX))
    end
    for i in 0:(cld(count, points_in_block(LEVELS)) - 1)
        measure_block!(array, place, from, LEVELS, from ÷ points_in_block(LEVELS) + i)
    end
    array.measured = from + count
    return nothing
end

# #### Points that the graphics card computes
#
# The programs of `start` of an animation compute points that only the graphics card has. If no later step changes them, the host reads them back once:
#
#     core                                                            host
#       │  find_unread!: the array 3 of the figure 1, from point 0 on ──▶ │
#       │                                                                 │ copy the next points from the graphics card, which can take some frames
#       │ ◀────────────────────────────────── read_unread!: these points  │
#       │  measure their blocks                                           │
#       ⋮  and so on, until all points are measured                       ⋮
#
# Until then, the plot is drawn with all its points. If the points change while the host waits for them, the core refuses what it brings, and asks again from the
# first point on.

"Find an array whose points the core needs and only the graphics card has. Returns the number of its figure, that of the array, and how many of its points the core has already, or zeros. The host then reads the next points and calls `read_unread!`."
@noinline function find_unread!(core::At{Core})
    has_part(core, LARGE_PART) || return (0, 0, 0)
    for state in 1:length(core.states), animation in core.states[state].animations
        ## Before the first round, each frame computes the points anew.
        animation.exists && animation.rounds > 0 || continue
        changing = written_by_steps(animation)
        for (k, array) in enumerate(animation.arrays)
            part = core.states[state].arrays[array.number]
            part.buffer != 0 && !is_in(changing, k) && wants_points(core, state, array.number) > 0 || continue
            part.is_asked = true
            return (state, array.number, points_read(part))
        end
    end
    return (0, 0, 0)
end
# An array with boxes for markers can need blocks as well, once a line uses it. That begins anew.
points_read(array::At{ArrayPart}) = array.measured == length(array) ? 0 : array.measured
"Measure the next `count` points of the array, at the address `place`, which the host has read after `find_unread!`. It can bring them in several calls."
@noinline function read_unread!(core::At{Core}, state::Int, number::Int, place::Address, count::Int)
    figure = core.states[state]
    array = figure.arrays[number]
    array.is_asked || return nothing
    read_points!(core, state, number, place, points_read(array), count)
    array.is_asked = array.measured < length(array)
    (array.is_asked || !array.is_shared) && return nothing
    ## The line and the markers of a `scatterlines!` can have the same points.
    for other in figure.arrays
        other.buffer == array.buffer && other.measured == 0 && share_blocks!(other, array)
    end
    return nothing
end

# What a block and its parts have in common while they are measured. `ends` are the numbers of the points at the left, the right, the lower and the upper end.
struct Measured
    box::Box
    ends::NTuple{4, Int32}
    # Whether a point is missing, which cuts the line.
    has_gap::Bool
end
const NOTHING_YET = Measured(Box((Inf32, Inf32), (-Inf32, -Inf32)), (Int32(0), Int32(0), Int32(0), Int32(0)), false)
@inline function join(a::Measured, b::Measured)
    (al, ab), (ar, at), (bl, bb), (br, bt) = a.box.low, a.box.high, b.box.low, b.box.high
    ends = (ifelse(bl < al, b.ends[1], a.ends[1]), ifelse(br > ar, b.ends[2], a.ends[2]), ifelse(bb < ab, b.ends[3], a.ends[3]), ifelse(bt > at, b.ends[4], a.ends[4]))
    return Measured(Box((ifelse(bl < al, bl, al), ifelse(bb < ab, bb, ab)), (ifelse(br > ar, br, ar), ifelse(bt > at, bt, at))), ends, a.has_gap | b.has_gap)
end
function measure_block!(array::At{ArrayPart}, place::Address, from::Int, level::Int, i::Int)
    count, all = length(array), NOTHING_YET
    if level == 1
        for k in 16i:(min(16i + 16, count) - 1)
            p = load(NTuple{2, Float32}, after(place, 4array.source.width * (k - from)))
            is_missing, end_ = !(abs(p[1]) < Inf32 && abs(p[2]) < Inf32), k % Int32
            all = join(all, is_missing ? Measured(NOTHING_YET.box, NOTHING_YET.ends, true) : Measured(Box(p, p), (end_, end_, end_, end_), false))
        end
    else
        for k in 4i:min(4i + 3, cld(count, points_in_block(level - 1)) - 1)
            all = join(all, measure_block!(array, place, from, level - 1, k))
        end
    end
    n = first_block(count, level) + i + 1
    ## A line with a gap needs the points beside it, so the block never counts as narrow.
    sides = all.has_gap ? (Inf32, Inf32) : (all.box.high[1] - all.box.low[1], all.box.high[2] - all.box.low[2])
    isempty(array.blocks) || (array.blocks[n] = Block(map(shortened, sides), map(e -> (e & Int32(4095)) % UInt16, all.ends)))
    level >= FIRST_WITH_BOX && (array.boxes[n - first_block(count, FIRST_WITH_BOX)] = all.box)
    return all
end
# The first 16 bits of a decimal number, rounded up. A width needs no more.
shortened(x::Float32) = ((reinterpret(UInt32, x) + 0x0000ffff) >> 16) % UInt16
widened(x::UInt16) = reinterpret(Float32, UInt32(x) << 16)

# Whether all points of a line have the same color and width, and no dashes. The color between two of the points that are drawn would be wrong
# if those that are left out had other colors.
has_one_look(plot::At{Plot}) = (roles = KINDS[plot.kind].roles; !(has_array(plot, roles.color) || has_array(plot, roles.width) || has_array(plot, roles.pattern) || has_array(plot, roles.presence)))

# ## What the computations need

# Pieces are tested in groups of 1024, as in `lists.wgsl`.
const TESTED = 1024
const TILE, TILE_DEPTHS = 64, 1365   # as in `farthest.wgsl`
const CELLS = 64                     # as in `sorted.wgsl`

tiles(core::At{Core}) = (cld(core.size[1], TILE), cld(core.size[2], TILE))
# The size of the buffer for the depths of the squares of the picture, with or without the nearest marker at each place.
farthest_bytes(core::At{Core}, has_places::Bool) = 4 * (2 + (TILE_DEPTHS + (has_places ? 4 * TILE^2 : 0)) * prod(tiles(core)))

# The buffer takes up to 90 MB for a window of 3000 x 1700 pixels, so a figure has it only while it draws a plot in parts.
function needs_farthest(core::At{Core}, figure::At{Figure})
    for plot in figure.plots
        plot.exists && plot.way == IN_PARTS && is_drawn(core, figure.scenes[plot.scene], plot) && return true
    end
    return false
end
function drop_farthest!(core::At{Core})
    core.farthest_size == (0, 0) && return nothing
    drop_buffer!(core.commands, core.farthest)
    drop_group!(core.commands, core.farthest_group)
    core.farthest_size, core.has_farthest_group, core.has_places, core.nearest_of = (0, 0), false, false, NOTHING
    return nothing
end

function group_farthest!(core::At{Core})
    core.has_farthest_group || group!(core.commands, core.farthest_group, farthest_pipeline!(core), Level(PICTURE_DEPTHS, 0), core.farthest)
    core.has_farthest_group = true
    return nothing
end

# Make the buffer for the depths of the squares of the picture. The plots in parts need new groups after that.
function make_farthest!(core::At{Core}, figure::At{Figure}, plots::List{Int})
    has_places = core.farthest_size == core.size && core.has_places
    for k in plots
        has_places |= figure.plots[k].keeps_nearest
    end
    core.farthest_size == core.size && core.has_places == has_places && return nothing
    core.farthest_size, core.has_farthest_group, core.has_places, core.nearest_of = core.size, false, has_places, NOTHING
    list = core.commands
    buffer!(list, core.farthest, farthest_bytes(core, has_places), STORAGE)
    for state in core.states, plot in state.plots
        plot.changed |= plot.way == IN_PARTS
    end
    for plot in figure.plots
        plot.changed |= plot.way == IN_PARTS
    end
    return nothing
end

# A pipeline for a computation that knows nothing of the kinds of plots.
function shared_pipeline!(core::At{Core}, code::Constants{UInt8}, features::Features, bindings::Tuple)
    key = mixed(reinterpret(UInt64, code), UInt64(features))
    known = find(core.pipelines, key)
    known == 0 || return known % UInt32
    id = new_id!(core)
    put!(core.pipelines, key, Int(id))
    text!(empty!(core.shader), code, features)
    compute_pipeline!(core.commands, id, core.shader, bindings)
    return id
end
const LIST_BINDINGS = ntuple(_ -> Binding(WRITES_BUFFER, COMPUTING), 4)
list_pipeline!(core::At{Core}) = shared_pipeline!(core, LISTS, Features(0), LIST_BINDINGS)
farthest_pipeline!(core::At{Core}) = shared_pipeline!(core, FARTHEST, sampled(core), (Binding(core.samples > 1 ? READS_DEPTH_SAMPLES : READS_DEPTH, COMPUTING), Binding(WRITES_BUFFER, COMPUTING)))

# Give the plot the buffers that decide which of its pieces are drawn, and return whether they are new.
has_selection(plot::At{Plot}) = plot.way != ALL_PIECES && plot.way != NEWEST_FIRST && plot.way != FARTHEST_FIRST
@noinline function make_lists!(core::At{Core}, plot::At{Plot}, selection::At{Selection})
    list, has_chosen = core.commands, plot.way == WITH_FEWER_POINTS
    count = has_chosen ? length(array_of(core, plot, KINDS[plot.kind].roles.position)) : count_pieces(core, plot)
    scene = core.figure.scenes[plot.scene]
    pixels = is_as_pixels(plot) ? shape_of(pixels_of(core, scene)) : 0
    is_sorted_now = plot.way == IN_PARTS && is_sorted(plot)
    count == selection.count && pixels == selection.pixels && selection.is_sorted == is_sorted_now && !selection.is_outdated && return false
    ## A new buffer is full of zeros. So nothing counts as visible in the last frame, and the next one draws all that is visible.
    selection.count, selection.pixels, selection.is_outdated, selection.is_sorted = count, pixels, false, is_sorted_now
    if has_chosen
        ## Markers may have had longer lists in the last frame.
        KINDS[plot.kind].pieces == EACH_POINT && foreach(id -> buffer!(list, id, 4, STORAGE), (selection.bits, selection.lists[2]))
        selection.room = plot.chosen.items.room
        buffer!(list, selection.lists[1], 4 * selection.room, STORAGE | TAKES_TURNS)
        return true
    end
    has_list = pixels == 0 || plot.way == SMALL_AS_PIXELS
    has_pixels = pixels > 0 && core.figure.plots[plot.holder].selection.blocks == selection.blocks
    numbers = has_pixels ? numbers_as_pixels(core, scene, plot) : 1
    buffer!(list, selection.bits, has_list ? 4 * 66 * cld(count, TESTED) : 4, STORAGE)
    buffer!(list, selection.lists[1], has_list ? 4 * (1 + count + (is_sorted_now ? 4 * CELLS^2 : 0)) : 4, STORAGE)
    buffer!(list, selection.lists[2], plot.way == IN_PARTS && !is_sorted_now ? 4 * (count + 1) : 12, STORAGE | INDIRECT)
    buffer!(list, selection.draws, 40, STORAGE | INDIRECT | READ_BACK)
    buffer!(list, selection.blocks, 4 * numbers, STORAGE | READ_BACK)
    has_pixels && write_whole!(list, selection.blocks, 4 * (numbers - 2), (1, 1))
    return true
end

# Bring the groups up to date that decide which of its pieces are drawn.
@noinline function update_selection!(core::At{Core}, plot::At{Plot}, kind::At{<:Kind}, features::Features)
    list, selection = core.commands, plot.selection
    plot.way == WITH_FEWER_POINTS && return nothing
    corners = corners_of(core, plot, kind)
    write_whole!(list, selection.draws, 0, (corners,))
    write_whole!(list, selection.draws, 20, (corners,))
    group!(list, selection.list_group, list_pipeline!(core), selection.bits, selection.lists..., selection.draws)
    if is_as_pixels(plot)
        step = pixel_features(core, plot) | FIRST
        group!(list, selection.test, pipeline_for!(core, plot, kind, PIXELS_SHADER, step), resources!(core, plot, kind, step))
        rectangles = features_of(core, plot) | LISTED
        plot.way == SMALL_AS_PIXELS && group!(list, selection.rest, pipeline_for!(core, plot, kind, kind.shader, rectangles), resources!(core, plot, kind, rectangles))
    else
        tests = test_features(plot, features)
        group!(list, selection.test, pipeline_for!(core, plot, kind, kind.shader, tests), resources!(core, plot, kind, tests))
        plot.keeps_nearest && group!(list, selection.block_group, pipeline_for!(core, plot, kind, kind.shader, find_features(core, plot, tests)), resources!(core, plot, kind, find_features(core, plot, tests)))
        plot.keeps_nearest && group!(list, selection.drop_group, pipeline_for!(core, plot, kind, kind.shader, tests | DROPS), resources!(core, plot, kind, tests | DROPS))
        is_sorted(plot) && group!(list, selection.sort_group, pipeline_for!(core, plot, kind, kind.shader, tests | SORTS), resources!(core, plot, kind, tests | SORTS))
        group!(list, selection.rest, plot.pipeline, resources!(core, plot, kind, features, 2))
    end
    return nothing
end
test_features(plot::At{Plot}, features::Features) = TESTS | features & (CUT | TRANSPARENCY) | (plot.keeps_nearest ? NEAREST : Features(0))
find_features(core::At{Core}, plot::At{Plot}, tests::Features) = tests | FINDS | features_of(core, plot) & VALUES

# Whether only the nearest marker with its center in a place is drawn. The markers have to look the same but for their colors. A stroke is
# all that shows of many markers in a row, so each of them counts. Without layers, the shader can't compare the colors.
function can_keep_nearest(core::At{Core}, plot::At{Plot})
    kind = KINDS[plot.kind]
    roles = kind.roles
    kind.pieces == EACH_POINT && count_pieces(core, plot) >= LARGE && can_hide(core, plot) && features_of(core, plot) & (RIM | PICTURE) == 0 || return false
    has_array(plot, roles.color) && !plot.has_layers && return false
    (has_array(plot, roles.size) || has_array(plot, roles.rotation) || has_array(plot, roles.outline)) && return false
    ## A picture of 4000 x 2500 pixels needs 180 MB, and some graphics cards allow only 128 in a buffer.
    farthest_bytes(core, true) <= core.largest_buffer || return false
    ## In most plots the size of the markers is in pixels of the figure. If all are tiny, the shader would keep each of them.
    space_of(plot, roles.markerspace) == PIXELS && value_of(plot, kind, roles.transform_marker) == 0 || return true
    first = 4 * place(kind, roles.size)
    return min(abs(plot.values[first + 1]), abs(plot.values[first + 2])) * value_of(plot, kind, roles.filled) * core.px >= 2
end
const PIXELS = 1   # as in `Scene` in `common.wgsl`

@noinline function drop_selection!(list, selection::At{Selection})
    foreach(id -> drop_buffer!(list, id), (selection.bits, selection.blocks, selection.lists..., selection.draws))
    foreach(id -> drop_group!(list, id), (selection.test, selection.block_group, selection.list_group, selection.sort_group, selection.drop_group, selection.rest))
    selection.count = 0
    return nothing
end

# The buffers of a large plot that is hidden would take as much memory as its points. The graphics card fills them anew when the plot shows again.
is_hidden_and_large(plot::At{Plot}) = !plot.visible && has_selection(plot)
function forget_selection!(core::At{Core}, plot::At{Plot})
    plot.selection.count == 0 && return nothing
    drop_selection!(core.commands, plot.selection)
    core.nearest_of == plot.selection.bits && (core.nearest_of = NOTHING)
    plot.changed = true
    return nothing
end

# ## The computations

# Turn the bits of a plot into its lists.
function dispatch_lists!(core::At{Core}, selection::At{Selection})
    groups = cld(selection.count, TESTED)
    for (step, count) in enumerate((cld(groups, 32), 1, groups))
        ## `sort_visible!` writes the list.
        step == 3 && selection.is_sorted && break
        dispatch!(core.commands, list_pipeline!(core), selection.list_group, count, step)
    end
    return nothing
end

# Send the chosen points of each plot that changed or moved on the screen.
@noinline function send_points!(core::At{Core})
    figure = core.figure
    for i in figure.order, k in figure.scenes[i].plots
        scene, plot = figure.scenes[i], figure.plots[k]
        plot.way == WITH_FEWER_POINTS && (scene.changed || plot.changed) && is_drawn(core, scene, plot) || continue
        write_words!(core.commands, plot.selection.lists[1], plot.chosen)
    end
    return nothing
end

# ### Plots from the newest piece on

# Whether a plot is a large line, or has many markers that something shows through. The nearer one of two pieces has to be the newer one, so its scene
# can have no depth: see `choose_ways!`.
can_go_under(core::At{Core}, plot::At{Plot}) = has_shader_for_under(plot) && count_pieces(core, plot) + 1 >= (core.fewest_pieces > 0 ? core.fewest_pieces : LARGE_LINE) &&
    (KINDS[plot.kind].pieces == EACH_SEGMENT || !plot.opaque)
has_shader_for_under(plot::At{Plot}) = KINDS[plot.kind].pieces in (EACH_SEGMENT, EACH_POINT) && !plot.overdraw

# Find the lines and markers that lie between two such plots of an axis. On the frame, they would cost another round: see `plan_rounds!`.
function find_between!(core::At{Core}, group::Group)
    figure = core.figure
    for i in figure.order
        scene = figure.scenes[i]
        scene.group == group.scene || continue
        ## The place of the last such plot.
        last = 0
        for n in 1:length(scene.plots)
            plot = figure.plots[scene.plots[n]]
            is_in(group, scene, plot) && is_drawn(core, scene, plot) || continue
            plot.is_between = false
            can_go_under(core, plot) && !is_thinned(plot) || continue
            for k in (last == 0 ? n : last + 1):(n - 1)
                lower, between = figure.plots[scene.plots[last]], figure.plots[scene.plots[k]]
                is_in(group, scene, between) && is_drawn(core, scene, between) || continue
                between.is_between = has_shader_for_under(between) && way_as_pixels(core, scene, between) == ALL_PIECES && !is_thinned(between) &&
                    lower.depth >= between.depth >= plot.depth && (most_layers(core, lower) <= 255) == (most_layers(core, between) <= 255)
            end
            last = n
        end
    end
    return nothing
end

# After how many pieces a pixel takes no more of them. A faint plot needs more until nothing shows through, and so does a thin line or a small marker,
# which covers only a part of most pixels. A counter goes only to 255, so a plot that needs more, or whose opacity isn't known, has none.
function most_layers(core::At{Core}, plot::At{Plot})
    kind = KINDS[plot.kind]
    roles = kind.roles
    has_array(plot, roles.presence) || has_painter(plot) ? (return typemax(Int)) : nothing
    width = kind.pieces == EACH_SEGMENT ? core.px * value_of(plot, kind, roles.largest) * value_of(plot, kind, roles.share_of_width) :
        kind.pieces == EACH_PLACE || has_array(plot, roles.size) ? 1.0f0 : minimum(Float32, sides_of(core, core.figure.scenes[plot.scene], plot))
    if features_of(core, plot) & COUNTS != 0
        ## If n markers with the opacity a cover a pixel, they leave (1 - a)ⁿ of what is behind them. `darkness` is a little less than -log(1 - a), so with this
        ## n, not more than exp(-OPACITIES) is left, which is 1 of 400.
        opacity = value_of(plot, kind, roles.faintest) * value_of(plot, kind, roles.presence)
        darkness = opacity + opacity^2 / 2 + opacity^3 / 3
        return SQUARE_AFTER * darkness * 253 > OPACITIES ? 2 + unsafe_trunc(Int, OPACITIES / (SQUARE_AFTER * darkness)) : typemax(Int)
    end
    opacity = value_of(plot, kind, roles.faintest) * value_of(plot, kind, roles.presence) * (kind.pieces == EACH_PLACE ? 1 : width / (width + 1))
    return opacity * (255 - FEWEST_LAYERS) > OPACITIES ? FEWEST_LAYERS + unsafe_trunc(Int, OPACITIES / opacity) : typemax(Int)
end

# Find the round in which each such plot is drawn: see "Plots from the newest piece on".
@noinline function plan_rounds!(core::At{Core})
    figure, list = core.figure, core.commands
    core.rounds = core.round = 0
    foreach(plot -> (plot.round = 0), figure.plots)
    foreach(i -> (figure.scenes[i].round = 0), figure.order)
    counted = false
    for group in figure.groups, i in figure.order
        scene = figure.scenes[i]
        scene.group == group.scene || continue
        ## The last plot of the scene, if it goes into a round.
        before = 0
        for k in scene.plots
            plot = figure.plots[k]
            is_in(group, scene, plot) && is_in(MIXING_PASS, core, plot) && is_drawn(core, scene, plot) || continue
            if plot.way != NEWEST_FIRST
                before = 0
                continue
            end
            counts = most_layers(core, plot) <= 255
            joins = core.rounds > 0 && counts == counted && (before > 0 ? is_next(core, group, figure.plots[before], plot) : is_free(core, scene))
            joins || (core.rounds += 1)
            plot.round = scene.round = core.rounds
            counted, before = counts, k
        end
    end
    for i in figure.order
        scene, drawn = figure.scenes[i], UInt64(0)
        for k in scene.plots
            plot = figure.plots[k]
            plot.round > 0 || continue
            drawn = mixed(drawn, k % UInt64)
            scene.is_outdated |= plot.changed || has_painter(plot)
        end
        scene.is_outdated |= scene.changed || drawn != scene.newest
        scene.newest = drawn
    end
    size = core.rounds > 0 ? core.size : (0, 0)
    size == core.newest_size && return nothing
    core.newest_size, core.newest_figure = size, At{Figure}(0)
    if core.rounds == 0
        drop_texture!(list, NEWEST_COLORS)
        drop_texture!(list, NEWEST_COUNTERS)
        drop_group!(list, NEWEST_GROUP)
        return nothing
    end
    texture!(list, NEWEST_COLORS, size..., RGBA16; usage = ATTACHMENT | TEXTURE_BINDING)
    texture!(list, NEWEST_COUNTERS, size..., STENCIL8)
    group!(list, NEWEST_GROUP, newest_pipeline!(core), Level(NEWEST_COLORS, 0))
    return nothing
end
shown_part(core::At{Core}, scene::At{Scene}) = on_screen(core, place(core, scene.shown))
# Whether no plot of the last round lies in the place of the scene.
function is_free(core::At{Core}, scene::At{Scene})
    for i in core.figure.order
        other = core.figure.scenes[i]
        other.round == core.rounds && !is_empty(overlap(shown_part(core, other), shown_part(core, scene))) && return false
    end
    return true
end
# Whether no other plot has a depth between those of two plots of a scene.
function is_next(core::At{Core}, group::Group, one::At{Plot}, other::At{Plot})
    figure = core.figure
    own = figure.scenes[one.scene]
    first, last = minmax(layer_of(one), layer_of(other))
    for i in figure.order
        scene = figure.scenes[i]
        scene.group == group.scene || continue
        for k in scene.plots
            plot = figure.plots[k]
            plot.way != NEWEST_FIRST && is_in(group, scene, plot) && is_drawn(core, scene, plot) && first < layer_of(plot) < last &&
                !is_empty(overlap(shown_part(core, scene), shown_part(core, own))) && return false
        end
    end
    return true
end
# Draw the plots of a round on their texture, the last plot first. If the frame has only one round, the texture keeps the plots of all scenes that
# look the same as in the last frame.
@noinline function draw_round!(core::At{Core}, round::Int)
    figure, list = core.figure, core.commands
    core.round = round
    keeps, counts, outdated, scenes = core.rounds == 1 && core.newest_figure == figure, false, false, 0
    for i in figure.order
        scene, count = figure.scenes[i], 0
        for k in scene.plots
            figure.plots[k].round == round || continue
            counts = most_layers(core, figure.plots[k]) <= 255
            count += 1
        end
        count > 0 && (scenes += 1; outdated |= scene.is_outdated)
    end
    keeps && !outdated && return nothing
    ## A triangle empties the place of one scene. A browser takes some time to compile its shader, so it begins before a scene needs it.
    if counts && scenes > 1
        marking_pipeline!(core, true)
    else
        keeps = false
    end
    core.newest_figure = core.rounds == 1 ? figure : At{Figure}(0)
    empties, before, pieces = !keeps, 0, 0
    for i in figure.order
        scene, most = figure.scenes[i], 0
        keeps && !scene.is_outdated && continue
        for k in scene.plots
            figure.plots[k].round == round && (most = max(most, most_layers(core, figure.plots[k])))
        end
        most > 0 || continue
        ## The counters start again for each axis, unless they start at the same number.
        starts, first = !counts || most == before ? nothing : most, true
        for n in length(scene.plots):-1:1
            plot = figure.plots[scene.plots[n]]
            plot.round == round || continue
            count = count_pieces(core, plot)
            if before == 0 || starts !== nothing || pieces + count > MOST_AT_ONCE
                colors = Attachment(NEWEST_COLORS, empties, (0.0f0, 0.0f0, 0.0f0, 0.0f0))
                if starts !== nothing
                    render!(list, colors; depth = NEWEST_COUNTERS, far = starts)
                else
                    counts ? render!(list, colors; depth = NEWEST_COUNTERS) : render!(list, colors)
                end
                viewport!(core, scene)
                starts, empties, before, pieces = nothing, false, most, 0
            elseif first
                viewport!(core, scene)
            end
            first && keeps && draw!(list, marking_pipeline!(core, true), NO_GROUP, 3)
            ## Some markers have a square that counts: see `shapes.wgsl`.
            draw!(list, plot.pipeline, plot.group, 4, features_of(core, plot) & COUNTS != 0 ? count + count ÷ SQUARE_AFTER : count)
            first, pieces = false, pieces + count
        end
        counts && draw!(list, marking_pipeline!(core, false), NO_GROUP, 3)
        scene.is_outdated = false
    end
    return nothing
end
value_at(plot::At{Plot}, attribute, i::Int) = plot.values[4 * place(KINDS[plot.kind], attribute) + i]
# The layer of the first piece of a plot.
layer_of(plot::At{Plot}) = (layers = KINDS[plot.kind].roles.layers; (unsafe_trunc(UInt32, value_at(plot, layers, 1)) << 16) + unsafe_trunc(UInt32, value_at(plot, layers, 2)))

function newest_pipeline!(core::At{Core})
    known = find(core.pipelines, UInt64(UNDER | sampled(core)))
    known == 0 || return known % UInt32
    id = new_id!(core)
    put!(core.pipelines, UInt64(UNDER | sampled(core)), Int(id))
    text!(empty!(core.shader), NEWEST, Features(0))
    pipeline!(core.commands, id, core.shader, (Binding(READS_TEXTURE, FRAGMENT),);
        targets = (Target(SCREEN_FORMAT, LEAVE_ALONE),), topology = TRIANGLES, samples = core.samples, depth = Depth(DEPTH32, AS_NEAR, false))
    return id
end
# Draws a triangle that empties a scene if `empties`, or else marks the pixels whose counter is at 0. `format` is that of the counters.
function marking_pipeline!(core::At{Core}, empties::Bool, format::Format = STENCIL8)
    key = UInt64(UNDER | (empties ? SECOND : FIRST) | (format == STENCIL8 ? Features(0) : DEPTH))
    known = find(core.pipelines, key)
    known == 0 || return known % UInt32
    id = new_id!(core)
    put!(core.pipelines, key, Int(id))
    text!(empty!(core.shader), NEWEST, FIRST)
    pipeline!(core.commands, id, core.shader, (); targets = (Target(RGBA16, empties ? EMPTY : ADD),), topology = TRIANGLES, depth = Depth(format, empties ? ALWAYS : COUNTED, false))
    group!(core.commands, NO_GROUP, id)
    return id
end

# The features of the computations of `pixels.wgsl`, without the step, and of the rectangle that shows the pixels, without its `DEPTH`.
function pixel_features(core::At{Core}, plot::At{Plot})
    features = DOTS | features_of(core, plot) & (VALUES | CUT)
    plot.way == SMALL_AS_PIXELS && return features | SOME_LARGE
    plot.way == GATHERED_AS_PIXELS && return features | ONE_PIXEL
    return features | ONE_PIXEL | SPREADS
end

# Start to compute for each tile in the list of `pixels.wgsl`.
function count_tiles!(core::At{Core}, scene::At{Scene}, holder::At{Plot})
    copy!(core.commands, holder.selection.blocks, 4 * (numbers_as_pixels(core, scene, holder) - 3), holder.selection.lists[2], 12)
    compute!(core.commands)
end
# Write the markers `FastPixel()` into their pixels, if one of the plots that share them changed or moved on the screen.
@noinline function write_pixels!(core::At{Core})
    figure, list = core.figure, core.commands
    for i in figure.order, k in figure.scenes[i].plots
        scene, holder = figure.scenes[i], figure.plots[k]
        shares_with(core, scene, holder, k) || continue
        changed = scene.changed
        for m in scene.plots
            changed |= figure.plots[m].changed && shares_with(core, scene, figure.plots[m], k)
        end
        changed || continue
        for m in scene.plots
            shares_with(core, scene, figure.plots[m], k) && clear!(list, figure.plots[m].selection.bits)
        end
        count_tiles!(core, scene, holder)
        dispatch_indirect!(list, pipeline_for!(core, holder, KINDS[holder.kind], PIXELS_SHADER, pixel_features(core, holder) | SECOND), holder.selection.test, holder.selection.lists[2])
        for step in (FIRST, FIRST | SECOND), m in scene.plots
            plot = figure.plots[m]
            shares_with(core, scene, plot, k) || continue
            groups = cld(plot.selection.count, 64)
            dispatch!(list, pipeline_for!(core, plot, KINDS[plot.kind], PIXELS_SHADER, pixel_features(core, plot) | step), plot.selection.test, min(groups, 65535), cld(groups, 65535))
        end
        if holder.way == SPREAD_AS_PIXELS
            kind, features = KINDS[holder.kind], pixel_features(core, holder)
            count_tiles!(core, scene, holder)
            for step in (THIRD, THIRD | DOWN)
                dispatch_indirect!(list, pipeline_for!(core, holder, kind, PIXELS_SHADER, features | step), holder.selection.test, holder.selection.lists[2])
            end
        end
        for m in scene.plots
            plot = figure.plots[m]
            plot.way == SMALL_AS_PIXELS && shares_with(core, scene, plot, k) && dispatch_lists!(core, plot.selection)
        end
    end
    return nothing
end

# Find the nearest marker for each place, and whether a place has several colors.
function find_nearest!(core::At{Core}, plot::At{Plot}, kind::At{<:Kind}, features::Features)
    core.nearest_of = plot.selection.bits
    list, (columns, rows) = core.commands, tiles(core)
    dispatch!(list, farthest_pipeline!(core), core.farthest_group, columns, rows, 2)
    dispatch!(list, pipeline_for!(core, plot, kind, kind.shader, features), plot.selection.block_group, cld(plot.selection.count, TESTED))
    has_array(plot, kind.roles.color) &&
        dispatch!(list, pipeline_for!(core, plot, kind, kind.shader, features | MIXES), plot.selection.block_group, cld(plot.selection.count, TESTED))
    return nothing
end

# After a change, find the nearest markers before the first pass. It then draws only those of the last frame that are still the nearest, so
# that a frame doesn't depend on the one before.
@noinline function drop_covered!(core::At{Core}, group::Group)
    figure, list, started = core.figure, core.commands, false
    for i in figure.order
        scene = figure.scenes[i]
        scene.group == group.scene || continue
        for k in scene.plots
            plot = figure.plots[k]
            plot.keeps_nearest && core.nearest_of != plot.selection.bits && is_in(group, scene, plot) && is_drawn(core, scene, plot) || continue
            started || compute!(list)
            started = true
            kind = KINDS[plot.kind]
            tests = test_features(plot, features_of(core, plot))
            find_nearest!(core, plot, kind, find_features(core, plot, tests))
            dispatch!(list, pipeline_for!(core, plot, kind, kind.shader, tests | DROPS), plot.selection.drop_group, cld(plot.selection.count, TESTED))
        end
    end
    return nothing
end

# Find the hidden pieces of the plots of a group in the picture so far.
@noinline function test_pieces!(core::At{Core}, group::Group)
    figure, list, (columns, rows) = core.figure, core.commands, tiles(core)
    compute!(list)
    dispatch!(list, farthest_pipeline!(core), core.farthest_group, columns, rows)
    for i in figure.order
        scene = figure.scenes[i]
        scene.group == group.scene || continue
        for k in scene.plots
            plot = figure.plots[k]
            plot.way == IN_PARTS && is_in(group, scene, plot) && is_drawn(core, scene, plot) || continue
            kind = KINDS[plot.kind]
            tests = test_features(plot, features_of(core, plot))
            plot.keeps_nearest && core.nearest_of != plot.selection.bits && find_nearest!(core, plot, kind, find_features(core, plot, tests))
            dispatch!(list, pipeline_for!(core, plot, kind, kind.shader, tests), plot.selection.test, cld(plot.selection.count, TESTED))
            dispatch_lists!(core, plot.selection)
            is_sorted(plot) && sort_visible!(core, plot, kind, tests)
        end
    end
    return nothing
end

# Whether the visible markers are drawn in the order of their places on the screen. In 3D two of them can have the same depth, and then the
# later one of the plot has to stay on top. The colors of a plot with `transparency = true` are summed up, and the sum depends a little on the order.
is_sorted(plot::At{Plot}) = plot.has_layers && !plot.transparency && KINDS[plot.kind].pieces == EACH_POINT
function sort_visible!(core::At{Core}, plot::At{Plot}, kind::At{<:Kind}, tests::Features)
    groups = cld(plot.selection.count, TESTED)
    for (step, count) in enumerate((groups, 1, groups))
        dispatch!(core.commands, pipeline_for!(core, plot, kind, kind.shader, tests | SORTS), plot.selection.sort_group, count, step)
    end
    return nothing
end

"""
Draw plots of `pieces` pieces or more in parts, and lines of as many points with fewer of them. This is for tests, which use small plots.
"""
set_fewest_pieces!(core::At{Core}, pieces::Int) = (core.fewest_pieces = pieces; nothing)
