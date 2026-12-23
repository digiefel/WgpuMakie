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

end
