"""
The plot editor made of Makie blocks. It runs in Julia and WgpuMakie draws it as any other figure.
[`layers_panel`](@ref) makes its first panel, the Layers panel.
"""
module EditorPanel

using Colors
using GeometryBasics
using Makie
using Makie: Fixed, Keyboard, Mouse, Outside, campixel!, make_block_docstring
using Observables
using ..WgpuMakie: FIGURE_LOCK, Screen, _build_editor_snapshot, _editable_graphic, _enqueue_viewer_event!, _eval_wgpu_expr,
    flush_updates!

export layers_panel

include("blocks.jl")
include("layers_panel.jl")

end
