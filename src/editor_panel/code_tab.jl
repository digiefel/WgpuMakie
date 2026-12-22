# The Code tab: the code of a Grafico plot, with all the edits.

struct CodeTab <: Tab end
title(::CodeTab) = "Code"
icon(::CodeTab) = CODE_ICON

function cards(panel, ::CodeTab)
    (; editor_include_imports, editor_include_figure) = panel.screen
    setting(key) = CodeSetting(editor_include_imports, editor_include_figure, key)
    (; code) = (; code = panel.state["code"])
    return [CardLines(:code, [
        Toggles([("Imports", setting(:imports), editor_include_imports), ("Figure", setting(:figure), editor_include_figure)]),
        Buttons(["Copy Code" => CopyText(code)]),
        CodeText(code),
    ])]
end

"The tabs that have something to show for the figure."
available_tabs(state) = state["has_grafico"] ? [LayersTab(), AxesTab(), MarksTab(), StyleTab(), InspectorTab(), CodeTab()] :
    isempty(state["code"]) ? [LayersTab(), AxesTab(), MarksTab(), InspectorTab()] :
    [LayersTab(), AxesTab(), MarksTab(), InspectorTab(), CodeTab()]
