# Grafico knows which line and which group of a plot each part of a figure draws, so the parts of its figures take their names
# from it: see `names.jl`.
module WgpuMakieGraficoExt

using WgpuMakie, Grafico
using WgpuMakie.Makie: Block, Plot

WgpuMakie.part_name(part::Union{Block, Plot}) = Grafico.part_name(part)

# The button for the plot editor in the bar of a figure: see `tools.jl`. Older versions of Grafico have no such editor.
WgpuMakie.has_plot_editor(figure::WgpuMakie.Makie.Figure) = isdefined(Grafico, :plot_editor)
WgpuMakie.can_add(figure::WgpuMakie.Makie.Figure) = isdefined(Grafico, :editor)
WgpuMakie.start_editor(figure::WgpuMakie.Makie.Figure) = Grafico.editor(figure)
WgpuMakie.open_plot_editor(figure::WgpuMakie.Makie.Figure) = display(Grafico.plot_editor(figure))

# When a timeline of Grafico plays the change of a whole plot, the window of the Julia viewer plays it by itself: see `play!`.
function play_change!(change!, plot, seconds, ease)
    screens = filter(screen -> isopen(screen) && !isnothing(screen.window) && screen.figure isa WgpuMakie.Makie.Figure, WgpuMakie.JULIA_SCREENS)
    figures = filter(figure -> Grafico.shows_plot(figure, plot), unique(screen.figure for screen in screens))
    ## Each other figure with this plot would show the end of the change at once.
    length(figures) == 1 || return nothing
    figure = only(figures)
    WgpuMakie.play!(change!, figure; duration = seconds, ease)
    ## If the user stops the timeline, the window shows the figure of that time at once.
    return change! -> WgpuMakie.play!(change!, figure; duration = 0)
end
precompile(Tuple{typeof(play_change!), Function, WgpuMakie.Makie.Observable{Any}, Float64, Function})

# Older versions of Grafico can't play a timeline.
__init__() = isdefined(Grafico, :VIEWER) && (Grafico.VIEWER[] = play_change!; nothing)

end
