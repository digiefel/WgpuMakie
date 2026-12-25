# # Colors from a function
#
# A function of Julia can change the color of each pixel of a plot:
#
#     glow(now, i) = …                          a function of Julia
#          │ WebGPU.jl: Julia ──▶ LLVM ──▶ WGSL
#          ▼
#     text of a function                        a part of the plot in the description of the figure
#          │ window, picture or web page
#          ▼
#     color of the plot ──▶ other color         on the graphics card, for each pixel and each picture
#
# The core puts the text into the shader of the plot: see `paint.jl` there. A *painter* is such a text with its parameters.
struct Painter
    text::String
    parameters::Parameters
end

# The painter of a function for this plot. `time` is the name of what changes from one picture to the next: `:time`, the seconds since the first
# picture, or `:moment`, how far a transition has come from 0 to 1. Only markers, letters and lines have a place `within` each of them.
function Painter(plot::AbstractPlot, f, time::Symbol, parameters::Parameters)
    drawn_by_viewer(plot) || throw(ArgumentError("The viewer draws a $(kind_name(plot)) plot as other plots. Choose one of `plot.plots`."))
    both = intersect(keys(parameters.values), (:color, :place, :within, :time))
    isempty(both) || throw(ArgumentError("`$(first(both))` can't be the name of a parameter of a function for pixels."))
    has_within = plot isa Union{Scatter, Makie.Text, Lines, LineSegments}
    return Painter(Base.invokelatest(compiler().pixel_shader, f, time, has_within, typeof(parameters.values)), parameters)
end

put_painter!(batch::Batch, name, ::Nothing) = nothing
# The core reads the fields in this order.
function put_painter!(batch::Batch, name, painter::Painter)
    map = open!(batch, name)
    list_field!(batch, "parameters", words(painter.parameters.values))
    field!(batch, "text", painter.text)
    close!(batch, map)
    return
end
