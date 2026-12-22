"""
The plot editor made of Makie blocks. It runs in Julia and WgpuMakie draws it as any other figure.
[`plot_editor`](@ref) makes its panel. The viewer also draws an editor, with egui, and both work with
the same two messages:

```text
┌───────────────────────────────┐  state: Dict("layers" => [Dict("id" => 1,       ┌──────────────┐
│ Screen of the figure          │  "plottype_expr" => "Scatter", …)], …)          │ PlotEditor   │
│ sync_editor_state! ───────────┼────────────────────────────────────────────────▶│ update!      │
│                               │  command: Dict("cmd" => "set_visual",           │              │
│ _handle_editor_command! ◀─────┼─────────────────────────────────────────────────┤ send!        │
└───────────────────────────────┘  "layer_id" => 1, "key" => "alpha", …)          └──────────────┘
```

| file | what it holds |
|---|---|
| `blocks.jl`, `color_picker.jl`, `icons.jl` | the blocks that Makie lacks, and the drawings of the buttons |
| `settings.jl` | what the user can set, and the command for each setting |
| `panel.jl` | the panel: its cards, its lines and its bar |
| `controls.jl`, `lines.jl` | the controls of a setting, and the kinds of lines |
| `layers_tab.jl`, `axes_tab.jl`, … | what each tab shows |
"""
module EditorPanel

using Colors
using GeometryBasics
using InteractiveUtils: clipboard
using LinearAlgebra: normalize
using Makie
using Makie: Fixed, Keyboard, Mouse, Outside, campixel!, make_block_docstring
using Observables
using ..WgpuMakie: FIGURE_LOCK, Screen, ScrollArea, _active_gridlayout, _build_editor_snapshot, _enqueue_viewer_event!,
    _eval_wgpu_expr, _extract_inspector_meta, content_height!, flush_updates!, rgbaf, scroll!, set_visible!, take_scroll!, undo!,
    visible_area, written_value

export plot_editor

include("blocks.jl")
include("color_picker.jl")
include("icons.jl")
include("settings.jl")
include("panel.jl")
include("controls.jl")
include("lines.jl")
include("layers_tab.jl")
include("axes_tab.jl")
include("marks_tab.jl")
include("style_tab.jl")
include("inspector_tab.jl")
include("code_tab.jl")
include("precompile.jl")

end
