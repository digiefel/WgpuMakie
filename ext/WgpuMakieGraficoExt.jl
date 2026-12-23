# Grafico knows which line and which group of a plot each part of a figure draws, so the parts of its figures take their names
# from it: see `names.jl`.
module WgpuMakieGraficoExt

using WgpuMakie, Grafico
using WgpuMakie.Makie: Block, Plot

WgpuMakie.part_name(part::Union{Block, Plot}) = Grafico.part_name(part)

end
