# # Colors from a function
#
# A plot can have a *painter*: a function that gives each of its pixels another color. WgpuMakie turns such a function of Julia into a part of a
# shader, see `shaders.jl` there, and the core puts it into the shader of the plot:
#
#     shader of a scatter plot                       text of the painter
#
#     color of the marker at the pixel ───────────▶  fn painted(color, place, within, piece) -> vec4f
#     color * how much the marker covers  ◀────────  the other color
#
# A painter also gets numbers from a buffer of its own. The first is the time in seconds since its first picture, or the moment of a transition from 0
# to 1, and then come the parameters that its writer gave it.

# The fields come in this order: `parameters` and `text`.
function read_painter!(painter::At{Painter}, r::At{Reader})
    empty!(painter.parameters)
    map!(r)
    skip!(r)
    for _ in 1:list!(r)
        push!(painter.parameters, whole!(r) % UInt32)
    end
    skip!(r)
    count = bytes!(r)
    text = r.at
    pass!(r, count)
    set_length!(painter.text, count)
    copy_bytes!(place_of(painter.text, 1), text, count)
    key = NO_LETTERS
    for letter in painter.text
        key = add_letter(key, letter)
    end
    painter.key = key
    return nothing
end
function copy_painter!(to::At{Painter}, from::At{Painter})
    to.key, to.began = from.key, from.began
    copy_list!(to.text, from.text)
    copy_list!(to.parameters, from.parameters)
    return nothing
end

# Let the plot between two figures have the colors of `from`.
# TODO: A painter that only the first figure has stops at once when the transition begins.
function take_painter!(plot::At{Plot}, from::At{Plot})
    is_passing = from.passing.key != 0
    copy_painter!(plot.painter, is_passing ? from.passing : from.painter)
    plot.moment = is_passing ? 0 : -1
    return nothing
end

has_painter(plot::At{Plot}) = plot.painter.key != 0
"Whether a painter changes the colors of a plot all the time."
function has_painter(figure::At{Figure})
    for plot in figure.plots
        plot.exists && plot.visible && has_painter(plot) && return true
    end
    return false
end

# Begin the time of the painters of a figure with its first picture.
function start_painters!(figure::At{Figure}, now::Float64)
    for plot in figure.plots
        plot.exists && has_painter(plot) && plot.painter.began < 0 && (plot.painter.began = now)
    end
    return nothing
end

# Send the numbers of the painter for this picture. The buffer is made anew if it has another size.
function send_painter!(core::At{Core}, plot::At{Plot})
    painter, numbers = plot.painter, empty!(core.numbers)
    push!(numbers, plot.moment >= 0 ? plot.moment : painter.began < 0 ? 0.0f0 : Float32(core.now - painter.began))
    foreach(word -> push!(numbers, reinterpret(Float32, word)), painter.parameters)
    ## A uniform buffer has rows of 4 words.
    while length(numbers) & 3 != 0
        push!(numbers, 0.0f0)
    end
    bytes = 4 * length(numbers)
    if plot.paint_bytes != bytes
        plot.paint_bytes = bytes
        ## The group of the plot has the old buffer.
        plot.changed, plot.drawn_with = true, -1
        buffer!(core.commands, plot.paint, bytes, UNIFORM)
    end
    write!(core.commands, plot.paint, 0, numbers)
    return nothing
end
