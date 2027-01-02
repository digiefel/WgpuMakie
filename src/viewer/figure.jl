# # The figure
#
# The *figure description* says what a figure is: a tree of parts, each with a number. A message puts one part, which
# replaces the part that had its number, or removes one. In words instead of bytes, these three messages draw 1,000 markers
# in scene 3, and `describe` in WgpuMakie writes them:
#
#     put array     number 7    type f32    width 3    size [1000]    bytes …
#     put plot      number 12   kind shapes    scene 3    order 1
#                   attributes: position = array 7    color = [0.1, 0.4, 0.8, 1]    size = [9, 9]
#     put figure    size [600, 450]    scenes [1, 3]
#
# The parts of a figure are its scenes, each a rectangle with a camera, its plots and its arrays. The bytes of an array go
# straight from the message to the graphics card, and the core keeps only what it says here:

# An array on the graphics card. `size` is the number of its values, the two sides of a picture, or one side of a volume and
# the product of the two others. `made` counts how often
# its buffer was made anew, because the plots that use it then need the new one, and `given` how often it got new values. A `buffer` of 0 means that there is none.
struct ArrayPart <: Record
    buffer::UInt32
    source::Source
    size::NTuple{2, Int}
    dims::Int
    bytes::Int
    made::Int
    given::Int
    # Whether a transition that plays still needs the values, so that new ones go to another buffer: see `play.jl`.
    is_kept::Bool
    # The texture that a volume reads the values from, or 0, its sides, and whether it has the values of the buffer: see `fill_texture!`.
    texture::UInt32
    counts::NTuple{3, Int}
    is_copied::Bool
    # Whether a transition computes the values.
    is_between::Bool
    # Whether it has the values that first came, whether arrays of other figures use the same buffer, and whether the message with these values has
    # yet to come: see `share_array!`.
    is_first::Bool
    is_shared::Bool
    is_waiting::Bool
    # Whether the host has two copies of its buffer: see `TAKES_TURNS`.
    has_copies::Bool
end
ArrayPart(buffer, source, size, dims, bytes, made, is_between = false) =
    ArrayPart(buffer, source, size, dims, bytes, made, 0, false, 0, (0, 0, 0), false, is_between, false, false, false, false)
ArrayPart() = ArrayPart(0, ONE_VALUE, (0, 0), 0, 0, 0)
Base.length(array::At{ArrayPart}) = array.size[1] * array.size[2]

# The distances along a dashed line, and the three computations that find them: see `lengths.wgsl`. `count` is the number of
# points that the buffer has room for.
struct Lengths <: Record
    buffer::UInt32
    count::Int
    groups::NTuple{3, UInt32}
    pipelines::NTuple{3, UInt32}
end

# What decides which pieces of a large plot are drawn, or which points of a large line: see `large.jl`. `count` is the number of pieces or
# points that the buffers have room for, and 0 if they don't exist. `test` and `groups` are the buffers of the
# computations, and `rest` those to draw the pieces that are missing.
struct Selection <: Record
    count::Int
    # How many pixels the scene has, for a plot that is drawn as pixels, and otherwise 0.
    pixels::Int
    # Whether what the graphics card knows of the last frame may be wrong.
    is_outdated::Bool
    # Whether the first list has the visible pieces by their places on the screen, and those that are missing first: see `sorted.wgsl`. Then there is no second list.
    is_sorted::Bool
    bits::UInt32
    blocks::UInt32
    lists::NTuple{2, UInt32}
    draws::UInt32
    test::UInt32
    block_group::UInt32
    list_group::UInt32
    sort_group::UInt32
    drop_group::UInt32
    rest::UInt32
end

# How a plot is drawn: all of its pieces, without the hidden ones, as a line with fewer points, from the newest piece on, from the farthest
# piece on, or as pixels, where the markers that are too
# large for that are drawn as rectangles.
@enum Way::UInt32 ALL_PIECES IN_PARTS WITH_FEWER_POINTS NEWEST_FIRST FARTHEST_FIRST GATHERED_AS_PIXELS SPREAD_AS_PIXELS SMALL_AS_PIXELS

# The ticks of an axis, as `Ticks` in WgpuMakie's `names.jl` explains them.
struct Ticks <: Record
    limits::NTuple{2, Float64}
    place::NTuple{2, Float64}
    across::NTuple{2, Float64}
    vertical::Bool
    scale::Int
    values::Items{Float64}
    counts::Items{Int}
    keys::Items{Int}
    # How much of each tick shows, or empty if all do. Only ticks that a new transition has stopped between two figures have it.
    shares::Items{Float32}
end
Ticks(region::At{Region}) = Ticks((0, 0), (0, 0), (0, 0), false, 0, Items{Float64}(region), Items{Int}(region), Items{Int}(region), Items{Float32}(region))

# How a plot appears, disappears, or turns into one that it can't be mixed with: see `Shaders` in WgpuMakie's `shaders.jl`.
@enum Change::UInt32 FADES SHRINKS MELTS WRITES

# A function that computes arrays of a plot between two figures, as a shader: see `between.jl`. `pipeline` is 0 if the plot has none.
# `attributes` are the numbers of the attributes that it can use. The bits of `first`, `second` and `writes` say which of those it reads in the first
# and in the second figure, and which it computes.
struct Step <: Record
    pipeline::UInt32
    first::UInt32
    second::UInt32
    writes::UInt32
    attributes::Items{Int}
    # The numbers that its writer gave it, as words of 32 bits.
    parameters::Items{UInt32}
end
Step(region::At{Region}) = Step(0, 0, 0, 0, Items{Int}(region), Items{UInt32}(region))

# A function that computes the color of each pixel of a plot, as a part of the plot's shader: see `paint.jl`. `key` is a number made from its
# `text`, or 0 if there is none.
struct Painter <: Record
    key::UInt64
    text::Items{UInt8}
    # The numbers that its writer gave it, as words of 32 bits.
    parameters::Items{UInt32}
    # The time of its first frame, or -1.
    began::Float64
end
Painter(region::At{Region}) = Painter(0, Items{UInt8}(region), Items{UInt32}(region), -1)

# A pipeline for several plots: see `pipeline_for_several!`.
struct SharedPipeline
    coverage::Coverage
    pipeline::UInt32
end

# The order in which the pieces of the `plots` in a group are drawn, by their distance: see `order.jl`. `key` is a number made from the plots and
# how many pieces they have, and `count` is the number of all pieces.
struct Ordering <: Record
    key::UInt64
    scene::Int
    plots::Items{Int}
    count::Int
    is_outdated::Bool
    # The buffers of `order.wgsl`, and their group.
    list::UInt32
    packed::UInt32
    distances::UInt32
    draws::UInt32
    places::UInt32
    group::UInt32
    # After how many pieces a pixel takes no more, if the nearest comes first, or else 0.
    layers::Int
end
Ordering(region::At{Region}) = Ordering(0, 0, Items{Int}(region), 0, true, 0, 0, 0, 0, 0, 0, 0)

# A plot. `values` are its attributes with one value, as the shader gets them, and `arrays` the numbers of the arrays of the
# others, or 0. The rest is what the core made for it on the graphics card: `drawn_with` and `given` are the sums of `made` and `given` of its
# arrays when `group` was made.
struct Plot <: Record
    # These fields go along with a copy of the plot: see `copy_start!`.
    kind::Int
    exists::Bool
    # A number made from its name, or 0.
    name::UInt64
    scene::Int
    order::Int
    visible::Bool
    overdraw::Bool
    opaque::Bool
    # Whether it hides nothing, as Makie's `transparency = true` asks: see `draw_transparent!`.
    transparency::Bool
    # Whether `smooth.wgsl` smooths its edges.
    fxaa::Bool
    # Whether a line or a marker finds its own edges: see `is_soft`.
    saves_edges::Bool
    # Whether the frame has four colors in each pixel.
    msaa::Bool
    # How high the plot lies in its scene.
    height::Float32
    # Whether all of its points have one height, and that height with the one that its markers add.
    is_flat::Bool
    plane::NTuple{2, Float32}
    # A number that changes with the letters or markers of the plot, and its ticks: see `between.jl`.
    letters::Int
    # How many strings a text has.
    strings::Int
    change::Change
    # How it does so if the user chose nothing.
    usual::Change
    # The number of the last choice of the user for how it changes, with `step` and `passing`, or 0. It `is_chosen` while the plot has what that choice says:
    # each choice is for the changes of one transition, and the next message about the plot can still have it.
    choice::Int
    is_chosen::Bool
    # The transition that brings it here, by the number of its clock, or 0: see `play.jl`.
    clock::Int
    # For a plot of the kept figure, the number of the same plot in the figure as it will be, or 0 if that one lacks it.
    partner::Int
    # Whether it fades in turns in its transition: 1 if not, 2 if so, and 0 until that is known.
    turns::Int
    # Whether it was disappearing when a new transition stopped the one before.
    leaves::Bool
    # The moment of the transition if the plot is one between two figures that `passing` colors, and else -1.
    moment::Float32
    # A number made from the values and the ticks that the last message gave it. The core computes some of `values` for its shader.
    told::UInt64
    # Each plot has its own ones of these.
    # `shows_edges` is false for tiles, and `is_level` is true for a plot in a plane across the view.
    shows_edges::Bool
    is_level::Bool
    # Whether something shows through it in a scene with depth, and the number of the ordering of its pieces in the core, or 0: see `order.jl`.
    see_through::Bool
    ordering::Int
    # The depth of a flat plot in the picture, and whether its pieces have layers: see `large.jl`.
    depth::Float64
    has_layers::Bool
    way::Way
    # Whether it is a small plot between two large ones that share a texture, and can be drawn there: see `find_between!`.
    is_between::Bool
    # Whether its pieces are many small spheres, which need no triangles: see `large.jl`.
    are_small_balls::Bool
    # Whether only the nearest marker in each place is drawn.
    keeps_nearest::Bool
    # For markers drawn as pixels, the number of the plot whose buffer has these pixels, and a number made from all plots that share it: see `share_pixels!`.
    holder::Int
    sharing::UInt64
    selection::Selection
    # Whether it fades in turns with a plot in the same place, in the figure between two states: see `find_turns!`.
    takes_turns::Bool
    ticks::Ticks
    step::Step
    # What colors its pixels: `painter` always, and `passing` in its place while a transition brings the plot here.
    painter::Painter
    passing::Painter
    # The buffer with the parameters of the painter, and its size in bytes.
    paint::UInt32
    paint_bytes::Int
    values::Items{Float32}
    arrays::Items{UInt32}
    changed::Bool
    pipeline::UInt32
    # Whether other plots can have the same pipeline: see `pipeline_for_several!`.
    shares::Bool
    # The buffers of its shader, and those of the shader that draws the numbers of its pieces.
    group::UInt32
    numbers_group::UInt32
    drawn_with::Int
    given::Int
    uniform::UInt32
    lengths::Lengths
    # The round in which it is drawn from its newest piece on, or 0: see `plan_rounds!` in `large.jl`.
    round::Int
end

# A scene: `area` is its left and bottom edge, its width and its height, in units of the figure. `shown` is the part of it
# that shows, which is smaller for a scene in a `ScrollArea`. `z` is how high it lies.
struct Scene <: Record
    # The numbers that are mixed between two figures: see `mix_scenes!`.
    area::NTuple{4, Float32}
    shown::NTuple{4, Float32}
    color::NTuple{4, Float32}
    z::Float32
    ambient::NTuple{3, Float32}
    projection::NTuple{16, Float32}
    projectionview::NTuple{16, Float32}
    # These and the numbers go along with a copy of the scene: see `copy_start!`.
    exists::Bool
    clear::Bool
    visible::Bool
    name::UInt64
    parent::Int
    # As in a plot.
    clock::Int
    partner::Int
    # `projection` and `projectionview` as the last message gave them. The user can have moved the scene since: see `move.jl`.
    told::NTuple{2, NTuple{16, Float32}}
    # The same for `area` and `shown`.
    told_places::NTuple{2, NTuple{4, Float32}}
    # Whether the user can shift the scene in x and in y, and zoom it in x and in y: 0 if not. Scenes with the same number move together.
    moves::NTuple{4, UInt32}
    # How the user can scroll the contents of the scene, or nothing: see `scroll_scene!`.
    scrolls::Items{Float32}
    # How far up the user has moved the contents since the last message, in units of the figure.
    scrolled::Float64
    # `LIGHT` numbers for each light, as `put_lights!` in WgpuMakie explains them.
    lights::Items{Float32}
    # The scene that starts its group: see `draw_groups!`.
    group::Int
    changed::Bool
    # Which scene it is in the figure between two states: see `pair_scenes!`.
    place_between::Int
    # Whether the buffer `uniform` exists.
    made::Bool
    uniform::UInt32
    plots::Items{Int}
    # The last round that has one of its plots, a number made from all such plots, and whether they have to be drawn again: see `plan_rounds!`.
    round::Int
    # The last round that is on the frame already.
    drawn_round::Int
    newest::UInt64
    is_outdated::Bool
end
const SCENE_NUMBERS = fieldoffset(Scene, Base.fieldindex(Scene, :exists)) ÷ 4 % Int
numbers_of(scene::At{Scene}) = address(scene)

# Copy the fields of a plot, a scene or the ticks of an axis that come before the field `stop`.
copy_start!(to::At{T}, from::At{T}, ::Val{stop}) where {T, stop} = copy_bytes!(address(to), address(from), Int(fieldoffset(T, Base.fieldindex(T, stop))))
copy_start!(to::At{Plot}, from::At{Plot}) = copy_start!(to, from, Val(:shows_edges))
copy_start!(to::At{Scene}, from::At{Scene}) = copy_start!(to, from, Val(:told))
copy_start!(to::At{Ticks}, from::At{Ticks}) = copy_start!(to, from, Val(:values))
copy_start!(to::At{Step}, from::At{Step}) = copy_start!(to, from, Val(:attributes))

# The scenes that share their depths, by the scene that starts the group, or the plots high above the whole figure: see
# `draw_groups!`.
struct Group
    scene::Int
    raised::Bool
end

# A shader of an animation. The bits of `reads` and `writes` say which arrays of the animation it uses, the lowest bit for the first one.
struct Program
    pipeline::UInt32
    reads::UInt32
    writes::UInt32
    # The arrays to whose entries it adds, and the one that it runs for each entry of, or 0 if that is one that it writes.
    adds::UInt32
    over::Int
end

# An array of an animation: its number in the figure, and the spare buffer with its size.
struct AnimatedArray
    number::Int
    spare::UInt32
    bytes::Int
end

struct Animation <: Record
    exists::Bool
    # How often per second all `steps` run.
    rate::Float64
    arrays::Items{AnimatedArray}
    programs::Items{Program}
    # The numbers of the programs that compute the first values, and of those that compute the next ones, in their order.
    start::Items{Int}
    steps::Items{Int}
    # What all programs read, as words of 32 bits, and its buffer.
    parameters::Items{UInt32}
    uniform::UInt32
    changed::Bool
    group::UInt32
    # The time of the last frame, or -1, how much of the next round has passed since the last one, and the number of rounds so far.
    last::Float64
    due::Float64
    rounds::Int
    # Whether the first values are computed in this list of commands: see `share_start!`.
    starts::Bool
    # Whether the programs of `start` would compute the same values again, because the parameters are still those of the first time.
    can_repeat::Bool
end

"A figure as the core keeps it: its parts, each at the place of its number."
struct Figure <: Record
    # The memory of its parts.
    region::At{Region}
    arrays::Items{At{ArrayPart}}
    plots::Items{At{Plot}}
    scenes::Items{At{Scene}}
    animations::Items{At{Animation}}
    # The scenes in the order in which they are drawn.
    order::Items{Int}
    # In the order in which they are drawn.
    groups::Items{Group}
    size::NTuple{2, Float32}
    # Whether the order of the plots has to be found again.
    sorted::Bool
    # Changes with each message about the figure, except for one that only has new parameters or a new view from a camera. The figure between two others takes those for each moment, and
    # keeps its buffers.
    version::Int
end
Figure(region::At{Region}) = Figure(region, Items{At{ArrayPart}}(region), Items{At{Plot}}(region), Items{At{Scene}}(region), Items{At{Animation}}(region), Items{Int}(region), Items{Group}(region),
    (0, 0), false, 0)

# An array that a shader mixes for each moment between two figures: its `uniform`, the numbers of values and the widths of the
# two arrays and of the mixed one, and the plot whose points it holds, or 0. See `between.jl`.
struct Mix
    uniform::UInt32
    group::UInt32
    pipeline::UInt32
    counts::NTuple{3, Int}
    widths::NTuple{3, Int}
    plot::Int
    # The plot that has the result.
    owner::Int
    # The arrays that it mixes and the one with the result, and how often the first two had another buffer when the group was made.
    arrays::NTuple{3, At{ArrayPart}}
    made::Int
end

# A plot of the figure between, some of whose arrays a function computes. Its arrays are in `parts` of the figure between, from `start` on: for each
# attribute of the function that of the first figure, that of the second one, and the one with the result, or 0 for those that the function does not
# use. `count` is the number of points, and `made` is as in `Mix`.
struct StepBetween
    plot::Int
    uniform::UInt32
    group::UInt32
    start::Int
    count::Int
    made::Int
end

# The ticks of `plot`, which move with their axis, and the buffers for their points and for how much of each shows. `own` is the plot that it shows, and
# `others` are those with the ticks of the axis in the other figure. These are two if a new transition stopped the one before, where some ticks were coming
# and others going, and otherwise the second is 0. `alone` tells that the other figure lacks the axis. A tick that `shrinks` gets shorter when it disappears.
# `takes_turns` is that of its plot.
struct MovingTicks
    plot::Int
    points::UInt32
    presence::UInt32
    own::At{Plot}
    others::NTuple{2, At{Plot}}
    is_first::Bool
    alone::Bool
    shrinks::Bool
    takes_turns::Bool
end

# The figure between two states. `scenes` and `plots` say which part of the first and of the second state each part of `figure`
# comes from, with 0 for none. `versions` are those of the two states when it was made.
struct Between <: Record
    # The memory of all that follows. It is emptied for each new pair of figures.
    region::Region
    figure::At{Figure}
    first::Int
    second::Int
    versions::NTuple{2, Int}
    # How far all parts have gone, if no transition plays.
    moment::Float32
    scenes::Items{NTuple{2, Int}}
    plots::Items{NTuple{2, Int}}
    mixes::Items{Mix}
    steps::Items{StepBetween}
    parts::Items{At{ArrayPart}}
    ticks::Items{MovingTicks}
    # What it has on the graphics card. `arrays` are the buffers with the values of plots, and `buffers` all others.
    arrays::Items{UInt32}
    buffers::Items{UInt32}
    groups::Items{UInt32}
end
Between(own::Region, region::At{Region}, figure::At{Figure}, first::Int, second::Int, versions::NTuple{2, Int}) =
    Between(own, figure, first, second, versions, 0, Items{NTuple{2, Int}}(region), Items{NTuple{2, Int}}(region), Items{Mix}(region),
        Items{StepBetween}(region), Items{At{ArrayPart}}(region), Items{MovingTicks}(region), Items{UInt32}(region), Items{UInt32}(region), Items{UInt32}(region))

# The clock of a transition that the core plays by itself: see `play.jl`.
struct Clock
    number::Int
    seconds::Float64
    # When the time began to run, in seconds, and the number of frames so far, where 2 stands for all more. A video starts with 1, so its time runs from
    # its first frame on.
    began::Float64
    frames::Int
    # The moment of the last frame, or 0 before the first one.
    moment::Float32
    # The entries of `eases` that say how much of the change has happened after equal parts of the time, from 0 to 1: all after the first `before`.
    before::Int
    count::Int
end

# The transitions that play, each with a clock.
struct Play <: Record
    # The memory of all that follows.
    region::Region
    # What the parts that change looked like before, and the buffers that only these still need.
    first::At{Figure}
    buffers::Items{UInt32}
    clocks::Items{Clock}
    eases::Items{Float32}
end

# A movement or a zoom of the user that Makie has not answered yet: see `move.jl`. A place x between -1 and 1 in the scene goes to `x_scale` * x + `x_shift`,
# and y in the same way. `kind` is `SHIFTS`, `ZOOMS`, or `SCROLLS`, which moves the contents of the scene up by `y_shift` units of the figure.
struct Movement
    number::Int
    scene::Int
    kind::Int
    x_scale::Float64
    x_shift::Float64
    y_scale::Float64
    y_shift::Float64
end

# What the functions of `library.jl` return: the address of the commands, the number of their words, and what the next frame will be. `words` is always 8 bytes after the start.
struct Answer <: Record
    commands::Address
    words::Int
    next::Int
end

"""
The core of the viewer: everything that it keeps, at one place in memory. [`Viewer`](@ref) is a core for a Julia session, and
`library.jl` has the functions for programs without Julia and for browsers. A core can hold several figures, its *states*, and
draw any moment between two of them: see [`draw_between!`](@ref).
"""
struct Core <: Record
    # The memory of all lists and parts, but for those of `between`.
    region::Region
    # The figure that is drawn, and all that the core was told about.
    figure::At{Figure}
    states::Items{At{Figure}}
    between::Between
    # The transitions that play, or 0, and the whole figure before the messages that start another one, while the core reads these.
    play::At{Play}
    before::At{Play}
    # Counts the transitions, and how often the kept figure changed.
    plays::Int
    # The time of the last frame, in seconds from any start.
    now::Float64
    commands::Items{UInt32}
    # The pipelines that exist, each by the kind, the features and the arrays that its shader is for.
    pipelines::Index
    shared::Items{SharedPipeline}
    next::UInt32
    # The size of the picture in pixels, and the pixels of a unit of the figure.
    size::NTuple{2, Int}
    px::Float32
    # Where the lower left corner of the figure is in the picture, in pixels.
    corner::NTuple{2, Float32}
    # The size of the textures for plots that `draw_transparent!` draws, which exist once a figure has one.
    sum_size::NTuple{2, Int}
    # The size of the texture for large plots that are drawn from their newest piece on, or (0, 0), the number of rounds of this frame, and the round
    # that the texture has. `newest_figure` is the figure of that round if the next frame can use it again.
    newest_size::NTuple{2, Int}
    rounds::Int
    round::Int
    newest_figure::At{Figure}
    # The size of the texture for plots in space that are drawn from the nearest piece on, or (0, 0), and which of its groups there are.
    deep_size::NTuple{2, Int}
    has_deep_group::Bool
    has_deep_over_group::Bool
    # The size of the last frame of numbers.
    numbers_size::NTuple{2, Int}
    # The buffer and the group of `farthest.wgsl`, and the size of the picture that they are for.
    farthest::UInt32
    farthest_group::UInt32
    farthest_size::NTuple{2, Int}
    has_farthest_group::Bool
    # Whether that buffer has room for the nearest marker at each place, which `find_nearest!` needs.
    has_places::Bool
    # The plot whose nearest markers it has, by the buffer of its bits, or 0. They stay right until the plot or its camera changes.
    nearest_of::UInt32
    # The fewest pieces of a plot that is drawn in parts, or 0 for the limits in `large.jl`. Tests use small plots.
    fewest_pieces::Int
    # The most bytes that a buffer can have on this graphics card.
    largest_buffer::Int
    # Whether this graphics card can mix the values of a texture of decimal numbers.
    mixes_values::Bool
    # Whether its host has no other figure yet, whose shaders this one could need.
    is_first::Bool
    # The parts of the code that this core has: see `parts.jl`.
    parts::UInt32
    # Whether `commands` are complete, so that the next ones start a new list.
    finished::Bool
    # Where the core is in the message that it reads.
    reader::Reader
    # Lists that are written over again and again, so that a picture needs no new memory. `message` is for a program without
    # Julia: see `library.jl`.
    message::Items{UInt8}
    answer::Answer
    shader::Items{UInt8}
    numbers::Items{Float32}
    shares::Items{Float32}
    resources::Items{UInt32}
    sources::Items{Source}
    bindings::Items{Binding}
    ranked::Items{Ranked}
    spare_ranked::Items{Ranked}
    group_plots::Items{Int}
    # How the see-through plots of each scene with depth are sorted: see `order.jl`.
    orderings::Items{At{Ordering}}
    # The buffers that the last commands read for the last time. The next list drops them, because the graphics card gets the commands only at their end.
    unused::Items{UInt32}
    # What the user did since Makie's last answer, oldest first, and the number of the last step that Makie knows: see `move.jl`.
    steps::Items{Movement}
    answered::Int
    # The size of the textures on which each frame is drawn, or (0, 0) while the core has given them back: see `drop_frame!`.
    frame_size::NTuple{2, Int}
    # Whether the whole frame is drawn with one `render!`: see `draw_groups!`.
    is_in_one_pass::Bool
    # Whether the frame has edges for `smooth.wgsl`: see `choose_smoothing!`.
    smooths::Bool
    # How many colors each pixel of the frame has, 1 or 4.
    samples::Int
end

# Every graphics card allows 128 MB in a buffer.
const EVERY_CARD_ALLOWS = 2^27
"""
Make a core in new memory from the host. Its graphics card allows `largest_buffer` bytes in a buffer, and `mixes_values` tells whether it can mix the
values of a texture of decimal numbers. The first figure of a webpage gets the shortest shaders. Those of the others can draw every plot of their class, so that
the webpage soon needs no new ones. `parts` has a bit for each part of the code that this core has.
"""
function open_core(largest_buffer::Int, mixes_values::Bool, is_first::Bool = true, parts::UInt32 = ALL_PARTS)
    core = At{Core}(take(sizeof(Core)))
    address(core) == 0 && fault()
    store!(address(core.region), Region())
    region = core.region
    figure = new!(region, Figure(region))
    store!(address(core), Core(load(Region, address(region)), figure, Items{At{Figure}}(region),
        Between(Region(), core.between.region, figure, 0, 0, (0, 0)), At{Play}(0), At{Play}(0), 0, 0, Items{UInt32}(region), Index(region), Items{SharedPipeline}(region), FIRST_FREE + UInt32(2), (0, 0), 0, (0, 0), (0, 0), (0, 0), 0, 0, At{Figure}(0), (0, 0), false, false, (0, 0), FIRST_FREE, FIRST_FREE + UInt32(1), (0, 0), false, false, NOTHING, 0, largest_buffer, mixes_values, is_first, parts, false,
        Reader(0, 0, 0), Items{UInt8}(region), Answer(0, 0, 0), Items{UInt8}(region), Items{Float32}(region), Items{Float32}(region), Items{UInt32}(region), Items{Source}(region),
        Items{Binding}(region), Items{Ranked}(region), Items{Ranked}(region), Items{Int}(region), Items{At{Ordering}}(region), Items{UInt32}(region), Items{Movement}(region), 0, (0, 0), true, false, 1))
    push!(core.states, figure)
    return core
end
"Give all memory of a core back to the host."
function close_core!(core::At{Core})
    is_playing(core) && forget_play!(core.play)
    let_go!(core.between.region)
    let_go!(core.region)
    let_go(address(core))
    return nothing
end

# The list of commands, empty if the last one was complete.
function open_list!(core::At{Core})
    if core.finished
        empty!(core.commands)
        foreach(id -> drop_buffer!(core.commands, id), core.unused)
        empty!(core.unused)
    end
    core.finished = false
    return core.commands
end

# The ids of the textures that the core draws on, of the buffer and the group in `limits.jl`, of a group without buffers, and the first id for all else.
# `web/core.js` has a copy of `LIMITS_FOUND`.
const PICTURE_COLORS, PICTURE_DEPTHS, PIECE_NUMBERS, PIECE_DEPTHS, LIMITS_FOUND, LIMITS_GROUP, NO_GROUP, NEWEST_COLORS, NEWEST_COUNTERS, NEWEST_GROUP, DEEP_COLORS, DEEP_COUNTERS, DEEP_GROUP, DEEP_OVER_GROUP, DEPTHS_GROUP, SUM_COLORS, SUM_HIDES, TOGETHER_GROUP, SMOOTH_GROUP, FIRST_FREE = ntuple(UInt32, 20)
new_id!(core::At{Core}) = (id = core.next; core.next += UInt32(1); id)

# ## Reading the parts

"""
Read the messages in the `count` bytes at `bytes`, one after the other. They are about the figure `state`, where a new one is the
next number. Returns the commands that fill buffers from the arrays that belong to these messages. Run them before the next call of
`read!` or `draw!`, which starts a new list.
"""
function read!(core::At{Core}, bytes::Address, count::Int, state::Int)
    open_list!(core)
    core.figure = state_part!(core, state)
    r = core.reader
    r.start, r.at, r.stop = bytes, bytes, after(bytes, count)
    while !is_done(r)
        ## A frame starts with its length in bytes.
        pass!(r, 4)
        read_message!(core, r)
    end
    has_part(core, LIVE_PART) && state == 1 && repeat_steps!(core, core.answered)
    core.finished = true
    return core.commands
end

function state_part!(core::At{Core}, state::Int)
    while length(core.states) < state
        push!(core.states, new!(core.region, Figure(core.region)))
    end
    return core.states[state]
end

# A message is a map whose first entry, `op`, says what it does.
function read_message!(core::At{Core}, r::At{Reader})
    count = map!(r)
    skip!(r)
    op = name!(r)
    count -= 1
    op in (name"batch", name"change_plot", name"put_parameters", name"put_scene") || (core.figure.version += 1)
    if op == name"batch"
        skip!(r)
        for _ in 1:list!(r)
            read_message!(core, r)
        end
        has_part(core, LIVE_PART) && address(core.before) != 0 && start_play!(core)
    elseif op == name"put_array"
        read_array!(core, r, true)
    elseif op == name"make_array"
        read_array!(core, r, false)
    elseif op == name"put_animation"
        read_animation!(core, r, count)
    elseif op == name"put_parameters"
        skip!(r)
        animation = core.figure.animations[whole!(r)]
        skip!(r)
        read_parameters!(core, animation, r)
    elseif op == name"remove_animation"
        skip!(r)
        remove_animation!(core, whole!(r))
    elseif op == name"put_plot"
        read_plot!(core, r, count)
    elseif op == name"change_plot"
        read_change!(core, r, count)
    elseif op == name"put_scene"
        read_scene!(core, r, count)
    elseif op == name"put_figure"
        read_figure!(core, r, count)
    elseif has_part(core, LIVE_PART) && op == name"play"
        read_play!(core, r, count)
    elseif has_part(core, LIVE_PART) && op == name"answer"
        skip!(r)
        core.answered = whole!(r)
    elseif op == name"remove_array"
        skip!(r)
        remove_array!(core, whole!(r))
    elseif op == name"remove_plot"
        skip!(r)
        number = whole!(r)
        has_part(core, LIVE_PART) && address(core.before) != 0 && read_way_out!(core, number, r, count - 1)
        remove_plot!(core, number)
    elseif op == name"remove_scene"
        skip!(r)
        scene = core.figure.scenes[whole!(r)]
        scene.exists = false
    else
        for _ in 1:count
            skip!(r)
            skip!(r)
        end
    end
    return nothing
end

function read_figure!(core::At{Core}, r::At{Reader}, count::Int)
    figure = core.figure
    for _ in 1:count
        field = name!(r)
        if field == name"size"
            list!(r)
            figure.size = (Float32(number!(r)), Float32(number!(r)))
        elseif field == name"scenes"
            empty!(figure.order)
            for _ in 1:list!(r)
                push!(figure.order, whole!(r))
            end
        else
            skip!(r)
        end
    end
    figure.sorted = false
    return nothing
end

# New parts have the next numbers, and each takes at least a byte of the message. So a larger number is a mistake, for which there may be no
# memory.
check_number(r::At{Reader}, parts::List, number::Int) = number <= length(parts) + Int(r.stop - r.start) || fault()

# The part with this number. A new number is the next one, or one that was removed.
function array_part!(figure::At{Figure}, r::At{Reader}, number::Int)
    check_number(r, figure.arrays, number)
    return array_part!(figure, number)
end
function array_part!(figure::At{Figure}, number::Int)
    while length(figure.arrays) < number
        push!(figure.arrays, new!(figure.region, ArrayPart()))
    end
    return figure.arrays[number]
end

# The fields of an array come in this order: `number`, `width`, `size` and `dtype`. The host has its values, if it `has_values`. Otherwise a new
# array is full of zeros, until an animation computes its values.
function read_array!(core::At{Core}, r::At{Reader}, has_values::Bool)
    skip!(r)
    number = whole!(r)
    array = array_part!(core.figure, r, number)
    skip!(r)
    width = whole!(r)
    skip!(r)
    array.dims = list!(r)
    first, others = whole!(r), 1
    for _ in 2:array.dims
        others *= whole!(r)
    end
    array.size = (first, others)
    skip!(r)
    type = name!(r)
    element = type == name"f32" ? DECIMAL : type == name"u32" ? WHOLE : BYTES
    array.source = Source(element, width)
    bytes = width * first * others * (element == BYTES ? 1 : 4)
    if array.is_waiting
        array.is_waiting = false
        return nothing
    end
    array.is_first = array.made == 0
    array.given += 1
    if array.buffer == 0 || array.bytes != bytes || array.is_kept || array.is_shared
        leave_buffer!(core, array)
        array.buffer == 0 && (array.buffer = new_id!(core))
        array.has_copies = bytes <= LARGEST_COPIED
        ## A buffer cannot be empty.
        buffer!(core.commands, array.buffer, max(bytes, 4), STORAGE | INDEX | READ_BACK | (array.has_copies ? TAKES_TURNS : 0x0000))
        array.bytes = bytes
        array.made += 1
    end
    has_values && bytes > 0 && fill!(core.commands, array.buffer, number, bytes)
    array.is_copied = false
    return nothing
end

# Small arrays, such as the ticks of an axis, can change in each frame, and a second copy of them needs little memory. TODO: A large array that changes in each
# frame still makes the graphics card finish the frame before.
const LARGEST_COPIED = 2^16

# Figures with equal arrays can use one buffer. Before the message with the array `number` of a new figure comes, let it use the buffer of the array `other` of
# the figure `from`, so that the host needs no values for it. That fails if this one has other values by now, or none. When one of the two gets new values
# later, it leaves the buffer to the other.
function share_array!(core::At{Core}, state::Int, number::Int, from::Int, other::Int)
    source, array = array_part!(state_part!(core, from), other), array_part!(state_part!(core, state), number)
    source.is_first || return false
    source.is_shared = true
    array.buffer, array.bytes, array.made = source.buffer, source.bytes, 1
    array.is_first = array.is_shared = array.is_waiting = true
    array.has_copies = source.has_copies
    return true
end

# The array gets another buffer. The old one stays if others use it. When only one of them is left, the buffer belongs to that one.
function leave_buffer!(core::At{Core}, array::At{ArrayPart})
    array.is_shared || return keep_buffer!(core, array)
    buffer, array.buffer, array.is_shared = array.buffer, UInt32(0), false
    users, last = 0, array
    for figure in core.states, part in figure.arrays
        part.buffer == buffer || continue
        users += 1
        last = part
    end
    users == 1 && (last.is_shared = false)
    return nothing
end

function remove_array!(core::At{Core}, number::Int)
    array = core.figure.arrays[number]
    leave_buffer!(core, array)
    array.buffer == 0 || drop_buffer!(core.commands, array.buffer)
    array.buffer = 0
    drop_texture!(core, array)
    return nothing
end
function drop_texture!(core::At{Core}, array::At{ArrayPart})
    array.texture == 0 || drop_texture!(core.commands, array.texture)
    array.texture, array.counts, array.is_copied = 0, (0, 0, 0), false
    return nothing
end

function find_kind(name::UInt64)
    for (i, kind) in enumerate(KINDS)
        kind.key == name && return i
    end
    return 0
end

function new_plot!(core::At{Core}, region::At{Region}, kind::Int)
    lengths = Lengths(new_id!(core), 0, (new_id!(core), new_id!(core), new_id!(core)), (0, 0, 0))
    selection = Selection(0, 0, false, false, new_id!(core), new_id!(core), (new_id!(core), new_id!(core)), new_id!(core), new_id!(core), new_id!(core), new_id!(core), new_id!(core), new_id!(core),
        new_id!(core))
    plot = new!(region, Plot(kind, true, 0, 0, 0, true, false, false, false, false, false, false, 0, false, (0, 0), 0, 0, FADES, FADES, 0, false, 0, 0, 0, false, -1, 0,
        false, false, false, 0, 0, false, ALL_PIECES, false, false, false, 0, 0, selection, false, Ticks(region), Step(region), Painter(region), Painter(region), new_id!(core), 0, Items{Float32}(region), Items{UInt32}(region), true, 0, false, new_id!(core), new_id!(core), 0, 0, new_id!(core), lengths, 0))
    set_all!(plot.values, 0, 4 * KINDS[kind].rows)
    set_all!(plot.arrays, 0, length(KINDS[kind].attributes))
    return plot
end
function set_all!(list::List, value, count::Int)
    set_length!(list, count)
    for i in 1:count
        list[i] = value
    end
    return nothing
end
function forget_plot!(region::At{Region}, plot::At{Plot})
    foreach(give_back!, (plot.values, plot.arrays, plot.ticks.values, plot.ticks.counts, plot.ticks.keys, plot.ticks.shares, plot.step.attributes, plot.step.parameters,
        plot.painter.text, plot.painter.parameters, plot.passing.text, plot.passing.parameters))
    give_back!(region, plot)
    return nothing
end

# The fields of a plot. `number` and `kind` come first, and `attributes` last.
function read_plot!(core::At{Core}, r::At{Reader}, count::Int)
    figure = core.figure
    skip!(r)
    number = whole!(r)
    skip!(r)
    kind = find_kind(name!(r))
    check_number(r, figure.plots, number)
    while length(figure.plots) < number
        push!(figure.plots, new_plot!(core, figure.region, kind))
        figure.plots[end].exists = length(figure.plots) == number
    end
    plot = figure.plots[number]
    if !plot.exists || plot.kind != kind
        forget_plot!(figure.region, plot)
        plot = figure.plots[number] = new_plot!(core, figure.region, kind)
    end
    forget_ticks!(plot.ticks)
    choice, plot.choice = plot.choice, 0
    ## A painter without a change goes on from its time.
    before = plot.painter.key
    plot.painter.key = 0
    plot.strings = 0
    plot.is_flat = false
    plot.told = 0
    for _ in 3:count
        field = name!(r)
        read_choice!(core, plot, r, field, choice) && continue
        if field == name"scene"
            plot.scene = whole!(r)
        elseif field == name"name"
            plot.name = name!(r)
        elseif field == name"letters"
            plot.letters = whole!(r)
        elseif field == name"strings"
            plot.strings = whole!(r)
        elseif field == name"ticks"
            start = r.at
            has_part(core, MOMENTS_PART) ? read_ticks!(plot.ticks, r) : skip!(r)
            for at in start:(r.at - Address(1))
                plot.told = mixed(plot.told, load(UInt8, at) % UInt64)
            end
        elseif field == name"painter"
            read_painter!(plot.painter, r)
        elseif field == name"order"
            plot.order = whole!(r)
        elseif field == name"plane"
            plot.is_flat = true
            plot.plane = floats!(r, Val(2))
        elseif field == name"visible"
            plot.visible = is_true!(r)
        elseif field == name"overdraw"
            plot.overdraw = is_true!(r)
        elseif field == name"opaque"
            plot.opaque = is_true!(r)
        elseif field == name"fxaa"
            plot.fxaa = is_true!(r)
        elseif field == name"msaa"
            plot.msaa = is_true!(r)
        elseif field == name"gbaa"
            plot.saves_edges = is_true!(r)
        elseif field == name"transparency"
            plot.transparency = is_true!(r)
        elseif field == name"attributes"
            read_attributes!(plot, KINDS[kind], r)
        else
            skip!(r)
        end
    end
    plot.values[4 * place(KINDS[kind], KINDS[kind].roles.number) + 1] = Float32(number)
    plot.values[4 * place(KINDS[kind], KINDS[kind].roles.overdraw) + 1] = Float32(plot.overdraw)
    for value in plot.values
        plot.told = mixed(plot.told, reinterpret(UInt32, value) % UInt64)
    end
    plot.height = plot.values[4 * place(KINDS[kind], KINDS[kind].roles.model) + 15]
    plot.painter.key == before || (plot.painter.began = -1)
    plot.choice == 0 && forget_choice!(plot)
    plot.changed = true
    figure.sorted = false
    return nothing
end
function forget_choice!(plot::At{Plot})
    plot.step.pipeline, plot.passing.key, plot.change, plot.is_chosen = 0, 0, plot.usual, false
    return nothing
end

# Read a field that says how a plot changes. They come in this order: `change`, and if the user chose something, `choice`, `chosen`, `step` and `passing`.
# `last` is the choice that the plot had. Returns whether it was such a field.
function read_choice!(core::At{Core}, plot::At{Plot}, r::At{Reader}, field::UInt64, last::Int)
    if field == name"change"
        plot.usual = change!(r)
    elseif field == name"choice"
        plot.choice = whole!(r)
        if plot.choice != last
            forget_choice!(plot)
            plot.is_chosen = true
        end
    elseif !(field in (name"chosen", name"step", name"passing"))
        return false
    elseif !plot.is_chosen
        skip!(r)
    elseif field == name"chosen"
        plot.change = change!(r)
    elseif field == name"passing"
        read_painter!(plot.passing, r)
    else
        has_part(core, MOMENTS_PART) ? read_step!(core, plot, KINDS[plot.kind], r) : skip!(r)
    end
    return true
end

# What changes in a plot that the figure has: `number` comes first, and then any of `visible`, `opaque`, `attributes` and `parameters`. All else stays.
function read_change!(core::At{Core}, r::At{Reader}, count::Int)
    skip!(r)
    plot = core.figure.plots[whole!(r)]
    plot.exists || fault()
    for _ in 2:count
        field = name!(r)
        if field != name"parameters"
            plot.changed = true
            core.figure.version += 1
        end
        if field == name"visible"
            plot.visible = is_true!(r)
        elseif field == name"opaque"
            plot.opaque = is_true!(r)
        elseif field == name"attributes"
            for _ in 1:map!(r)
                name = name!(r)
                ## The new points can have several heights.
                name == name"position" && (plot.is_flat = false)
                read_attribute!(plot, KINDS[plot.kind], r, name)
            end
        elseif field == name"parameters"
            ## The step and the painters of a plot all have the same parameters. The buffers get them with the next frame.
            for i in 1:list!(r)
                word = whole!(r) % UInt32
                for own in (plot.step.parameters, plot.passing.parameters, plot.painter.parameters)
                    i <= length(own) && (own[i] = word)
                end
            end
        else
            skip!(r)
        end
    end
    return nothing
end

# Where attribute `i` begins in the values of a plot of this kind, as a number of rows of 4 values.
@noinline place(kind::At{<:Kind}, i::Int) = kind.attributes[i].place

function change!(r::At{Reader})
    name = name!(r)
    return name == name"shrink" ? SHRINKS : name == name"melt" ? MELTS : name == name"write" ? WRITES : FADES
end

# The fields of the ticks come in the order of `Ticks`.
@noinline function read_ticks!(ticks::At{Ticks}, r::At{Reader})
    map!(r)
    ticks.limits, ticks.place, ticks.across = pair!(r), pair!(r), pair!(r)
    skip!(r)
    ticks.vertical = is_true!(r)
    skip!(r)
    ticks.scale = whole!(r)
    skip!(r)
    for _ in 1:list!(r)
        push!(ticks.values, number!(r))
    end
    skip!(r)
    for _ in 1:list!(r)
        push!(ticks.counts, whole!(r))
    end
    skip!(r)
    for _ in 1:list!(r)
        push!(ticks.keys, whole!(r))
    end
    return nothing
end
pair!(r::At{Reader}) = (skip!(r); list!(r); (number!(r), number!(r)))
forget_ticks!(ticks::At{Ticks}) = (empty!(ticks.values); empty!(ticks.counts); empty!(ticks.keys); nothing)

function read_attributes!(plot::At{Plot}, kind::At{<:Kind}, r::At{Reader})
    for i in 1:length(kind.attributes)
        plot.arrays[i] = 0
        first = 4 * place(kind, i)
        for k in 1:4
            plot.values[first + k] = kind.attributes[i].value[k]
        end
    end
    for _ in 1:map!(r)
        read_attribute!(plot, kind, r, name!(r))
    end
    return nothing
end
# The number of the attribute with this name in a kind, or 0.
@noinline function find_attribute(kind::At{<:Kind}, name::UInt64)
    number = 0
    for (i, known) in enumerate(NAMES)
        known.key == name && (number = i)
    end
    for (i, attribute) in enumerate(kind.attributes)
        attribute.name == number && return i
    end
    return 0
end
function read_attribute!(plot::At{Plot}, kind::At{<:Kind}, r::At{Reader}, name::UInt64)
    i = find_attribute(kind, name)
    if i != 0
        attribute = kind.attributes[i]
        if is_map(peek(r))
            map!(r)
            skip!(r)
            plot.arrays[i] = whole!(r)
        else
            plot.arrays[i] = 0
            numbers!(r, plot.values, 4 * attribute.place + 1, attribute.width)
        end
        return nothing
    end
    skip!(r)
    return nothing
end

function remove_plot!(core::At{Core}, number::Int)
    plot = core.figure.plots[number]
    plot.exists || return nothing
    plot.exists = false
    drop_group!(core.commands, plot.group)
    drop_group!(core.commands, plot.numbers_group)
    drop_buffer!(core.commands, plot.uniform)
    plot.paint_bytes > 0 && drop_buffer!(core.commands, plot.paint)
    if plot.lengths.count > 0
        foreach(group -> drop_group!(core.commands, group), plot.lengths.groups)
        drop_buffer!(core.commands, plot.lengths.buffer)
    end
    plot.selection.count > 0 && drop_selection!(core.commands, plot.selection)
    plot.ordering > 0 && drop_group!(core.commands, plot.selection.test)
    core.figure.sorted = false
    return nothing
end

function floats!(r::At{Reader}, ::Val{N}) where {N}
    list!(r)
    return ntuple(_ -> Float32(number!(r)), Val(N))
end
const NO_MATRIX = ntuple(_ -> 0.0f0, 16)
new_scene!(core::At{Core}, region::At{Region}) = new!(region, Scene((0, 0, 0, 0), (0, 0, 0, 0), (0, 0, 0, 0), 0, (0, 0, 0), NO_MATRIX, NO_MATRIX,
    false, false, true, 0, 0, 0, 0, (NO_MATRIX, NO_MATRIX), ((0, 0, 0, 0), (0, 0, 0, 0)), (0, 0, 0, 0), Items{Float32}(region), 0, Items{Float32}(region), 0, true, 0, false, new_id!(core), Items{Int}(region), 0, 0, 0, true))

function read_scene!(core::At{Core}, r::At{Reader}, count::Int)
    figure = core.figure
    skip!(r)
    number = whole!(r)
    check_number(r, figure.scenes, number)
    while length(figure.scenes) < number
        push!(figure.scenes, new_scene!(core, figure.region))
    end
    scene = figure.scenes[number]
    scene.exists = true
    ## The message has no `moves` if the user can't move the scene, for example while a tool waits for a drag.
    scene.moves = (0, 0, 0, 0)
    empty!(scene.scrolls)
    scene.scrolled = 0
    for _ in 2:count
        field = name!(r)
        field in (name"projection", name"projectionview") || (figure.version += 1)
        if field == name"name"
            scene.name = name!(r)
        elseif field == name"parent"
            scene.parent = whole!(r)
        elseif field == name"area"
            scene.area = floats!(r, Val(4))
        elseif field == name"shown"
            scene.shown = floats!(r, Val(4))
        elseif field == name"color"
            scene.color = floats!(r, Val(4))
        elseif field == name"clear"
            scene.clear = is_true!(r)
        elseif field == name"visible"
            scene.visible = is_true!(r)
        elseif field == name"z"
            scene.z = Float32(number!(r))
        elseif field == name"projection"
            had_perspective = has_perspective(scene.projection)
            scene.projection = floats!(r, Val(16))
            has_perspective(scene.projection) == had_perspective || (figure.version += 1)
        elseif field == name"projectionview"
            had_perspective = has_perspective(scene.projectionview)
            scene.projectionview = floats!(r, Val(16))
            has_perspective(scene.projectionview) == had_perspective || (figure.version += 1)
        elseif field == name"moves"
            list!(r)
            scene.moves = ntuple(_ -> whole!(r) % UInt32, Val(4))
        elseif field == name"scrolls"
            for _ in 1:list!(r)
                push!(scene.scrolls, Float32(number!(r)))
            end
        elseif field == name"ambient"
            scene.ambient = floats!(r, Val(3))
        elseif field == name"lights"
            empty!(scene.lights)
            for _ in 1:list!(r)
                push!(scene.lights, Float32(number!(r)))
            end
        else
            skip!(r)
        end
    end
    scene.told = (scene.projection, scene.projectionview)
    scene.told_places = (scene.area, scene.shown)
    scene.changed = true
    return nothing
end
