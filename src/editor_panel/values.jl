# The values that the panel reads from a figure of Makie alone.
# TODO: Grafico's editor has these three functions too. Take them from there once the panel is in Grafico.

# The value of a setting of a plot as the user wrote it, such as `:red`. Makie keeps the color itself
# in the plot's output.
function written_value(plot::AbstractPlot, key::Symbol)
    input = get(plot.attributes.inputs, key, nothing)
    value = input === nothing ? nothing : Makie.to_value(input.value)
    return value === nothing || value === :cycled || value isa Makie.Automatic ? getproperty(plot, key)[] : value
end

# The value of code such as `:red` or `log10`, with the names of Makie.
function evaluate_attribute(expr_text::AbstractString)
    parsed = Meta.parse(expr_text)
    if parsed isa Symbol
        parsed === :nothing && return nothing
        parsed === :true && return true
        parsed === :false && return false
        isdefined(Makie, parsed) && return getfield(Makie, parsed)
        isdefined(Colors, parsed) && return getfield(Colors, parsed)
        isdefined(Base, parsed) && return getfield(Base, parsed)
    elseif parsed isa QuoteNode
        return parsed.value
    end
    return Base.invokelatest(Core.eval, Makie, parsed)
end

# The grid of the figure that `layout` settings of a plot made by `@plot` change: the first one that
# holds more than another grid.
function _active_gridlayout(figure::Makie.Figure)
    gl = figure.layout
    while length(gl.content) == 1 && gl.content[1].content isa Makie.GridLayout
        gl = gl.content[1].content
    end
    return gl
end
