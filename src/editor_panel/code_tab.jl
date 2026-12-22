# The Code tab: the code of a Grafico plot, with all the edits.

struct CodeTab <: Tab end
title(::CodeTab) = "Code"
icon(::CodeTab) = CODE_ICON

function cards(panel, ::CodeTab)
    (; include_imports, include_figure) = panel.editor
    setting(key) = CodeSetting(include_imports, include_figure, key)
    (; code) = (; code = panel.state["code"])
    return [CardLines(:code, [
        Toggles([("Imports", setting(:imports), include_imports), ("Figure", setting(:figure), include_figure)]),
        Buttons(["Copy Code" => CopyText(code)]),
        CodeText(code),
    ])]
end

"The tabs that have something to show for the figure."
available_tabs(state) = state["has_grafico"] ? [LayersTab(), AxesTab(), MarksTab(), StyleTab(), InspectorTab(), CodeTab()] :
    isempty(state["code"]) ? [LayersTab(), AxesTab(), MarksTab(), InspectorTab()] :
    [LayersTab(), AxesTab(), MarksTab(), InspectorTab(), CodeTab()]
