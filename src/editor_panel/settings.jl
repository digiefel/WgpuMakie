# What the user can set in the plot editor. A *setting* is one value of the figure with its own
# commands, such as the title of an axis. The value is Julia code, such as `"Rainfall"` or `:red`.

abstract type Setting end

command(cmd; settings...) = Dict{String, Any}("cmd" => cmd, (string(k) => v for (k, v) in settings)...)

"The command that gives the setting the value `code`."
function change end

"The command that removes the setting, or `nothing` if it always has a value."
removal(::Setting) = nothing

"What tells the setting from the others of the figure, whatever its value."
name(setting::Setting) = setting

title(setting::Setting) = setting.key

## Settings of a Grafico plot. `layer` is the id of a layer, or `nothing` for the header.

struct Mapped <: Setting
    layer::Union{Nothing, UInt32}
    role::String
    label::Union{Nothing, String}
    transform::Union{Nothing, String}
end
const POSITIONAL_ROLES = ["x", "y", "z"]
change(s::Mapped, code) = command("set_mapping"; layer_id = s.layer, role = s.role, value_expr = code,
    label = nothing, transform_expr = s.transform)
removal(s::Mapped) = command("remove_mapping"; layer_id = s.layer, role = s.role)
name(s::Mapped) = (:mapping, s.layer, s.role)
title(s::Mapped) = (i = findfirst(==(s.role), POSITIONAL_ROLES); i === nothing ? s.role : string(i))

struct Visual <: Setting
    layer::UInt32
    key::String
end
change(s::Visual, code) = command("set_visual"; layer_id = s.layer, key = s.key, expr = code)
removal(s::Visual) = command("remove_visual"; layer_id = s.layer, key = s.key)

struct PlotType <: Setting
    layer::UInt32
end
change(s::PlotType, code) = command("set_layer_plottype"; layer_id = s.layer, plottype_expr = code)
title(::PlotType) = "Plot Type"

struct Analysis <: Setting
    layer::UInt32
end
change(s::Analysis, code) = command("set_analysis"; layer_id = s.layer, analysis_expr = code == "none" ? nothing : code)
title(::Analysis) = "Analysis"

"A setting of `Axes`, such as `:xscale` or `:title`."
struct AxesSetting <: Setting
    key::String
end
change(s::AxesSetting, code) = command("set_coord"; key = s.key, expr = code)
removal(s::AxesSetting) = command("set_coord"; key = s.key, expr = "nothing")

"A setting of the scale of a role, such as the colormap of `color`, or the label of `x`."
struct ScaleSetting <: Setting
    role::String
    key::String
end
change(s::ScaleSetting, code) = command("set_scale"; role = s.role, key = s.key, expr = code)
removal(s::ScaleSetting) = command("remove_scale"; role = s.role, key = s.key)

"A setting of the plot's `Theme`, which starts from the theme `base`, such as `:dark`."
struct ThemeSetting <: Setting
    base::Union{Nothing, String}
    key::String
end
change(s::ThemeSetting, code) = command("set_theme"; base = s.base, key = s.key, expr = code)
removal(s::ThemeSetting) = command("set_theme"; base = s.base, key = s.key, expr = nothing)
name(s::ThemeSetting) = (:theme, s.key)

struct LegendSetting <: Setting
    key::String
end
change(s::LegendSetting, code) = code == "auto" ? removal(s) : command("set_legend"; key = s.key, expr = code)
removal(s::LegendSetting) = command("remove_legend"; key = s.key)

struct ColorbarSetting <: Setting
    key::String
end
change(s::ColorbarSetting, code) = command("set_colorbar_attr"; key = s.key, expr = code)
removal(s::ColorbarSetting) = command("set_colorbar_attr"; key = s.key, expr = "nothing")

"A setting of what the figure shows about the point under the pointer. `spec` holds all of them."
struct InspectorSetting <: Setting
    spec::Dict{String, Any}
    key::String
end
function change(s::InspectorSetting, code)
    value = Meta.parse(code)
    s.key == "fields" && (value = filter(!isempty, [strip(part, [' ', ':']) for part in split(value, ',')]))
    s.key == "title" && isempty(value) && (value = nothing)
    (; show, title, fields, show_coords, digits) = (; (Symbol(k) => v for (k, v) in s.spec)..., Symbol(s.key) => value)
    return command("set_inspector"; show, title, fields, show_coords, digits)
end
name(s::InspectorSetting) = (:inspector, s.key)

"Whether the code of the plot starts with `using`, or ends with the call that draws the figure."
struct CodeSetting <: Setting
    imports::Bool
    figure::Bool
    key::Symbol
end
change(s::CodeSetting, code) = command("request_code"; include_imports = s.key === :imports ? code == "true" : s.imports,
    include_figure = s.key === :figure ? code == "true" : s.figure)
name(s::CodeSetting) = (:code, s.key)

## Settings of any figure.

"An attribute of the axis with the id `axis`."
struct AxisSetting <: Setting
    axis::UInt64
    key::String
end
change(s::AxisSetting, code) = command("set_axis_attr"; axis_id = s.axis, key = s.key, expr = code)

"The limits of an axis along x (1) or y (2). `other` is the code of the limits along the other one."
struct LimitsSetting <: Setting
    axis::UInt64
    dim::Int
    other::String
end
change(s::LimitsSetting, code) =
    command("set_axis_attr"; axis_id = s.axis, key = "limits", expr = s.dim == 1 ? "($code, $(s.other))" : "($(s.other), $code)")
name(s::LimitsSetting) = (:limits, s.axis, s.dim)

"An attribute of the plot with the id `plot`."
struct PlotSetting <: Setting
    plot::UInt64
    key::String
end
change(s::PlotSetting, code) = command("set_plot_attr"; plot_id = s.plot, key = s.key, expr = code)

"The distance between the columns or the rows of the figure."
struct GapSetting <: Setting
    key::String
end
change(s::GapSetting, code) = command("set_layout_attr"; key = s.key, expr = code)

"The setting `setting` with another title in the panel, such as `X Label`."
struct Titled <: Setting
    setting::Setting
    title::String
end
change(s::Titled, code) = change(s.setting, code)
removal(s::Titled) = removal(s.setting)
name(s::Titled) = name(s.setting)
title(s::Titled) = s.title

## Items: what a title with a checkbox stands for.

"A layer of a Grafico plot."
struct LayerItem
    id::UInt32
end
visibility(item::LayerItem, visible) = command("set_layer_visible"; layer_id = item.id, visible)
removal(item::LayerItem) = command("remove_layer"; layer_id = item.id)

"A plot of a figure that Grafico did not draw."
struct PlotItem
    id::UInt64
end
visibility(item::PlotItem, visible) = change(PlotSetting(item.id, "visible"), string(visible))

## The code of the values that Makie holds.

setting_code(value) = repr(value)
setting_code(value::AbstractString) = repr(String(value))
setting_code(value::AbstractFloat) = (v = round(Float64(value); sigdigits = 5); isinteger(v) && abs(v) < 1e15 ? string(Int(v)) : string(v))
setting_code(value::Function) = string(nameof(value))
setting_code(value::Colorant) = color_code(RGBAf(value))
setting_code(value::AbstractArray) = "$(length(value)) values"
setting_code(value::Tuple) = "(" * join(map(setting_code, value), ", ") * (length(value) == 1 ? ",)" : ")")

"The code of a color: `\"#1f77b4\"`, or `RGBAf(0.12, 0.47, 0.71, 0.5)` for a transparent one."
function color_code(color::RGBAf)
    color.alpha >= 1 && return repr("#" * lowercase(hex(RGB(color))))
    return "RGBAf(" * join((round(Float64(c); digits = 3) for c in (color.r, color.g, color.b, color.alpha)), ", ") * ")"
end
