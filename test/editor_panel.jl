# Tests of the plot editor's panel. They click and type in it as a user does, and check the figure.
# The module keeps the names of the helper functions, such as `lines`, apart from those of Makie.

module EditorPanelTests

using GeometryBasics
using Grafico
using Test
using WgpuMakie
using WgpuMakie.EditorPanel: AxesTab, CodeTab, ColorButton, InspectorTab, LayersTab, MarksTab, Plate, StyleTab, show_tab!, update!

"A figure with its panel, and the states of the editor that the panel gets after each edit."
struct PanelUser
    figure::Any
    panel::WgpuMakie.EditorPanel.PlotEditor
    states::Channel{Any}
end
function PanelUser(figure)
    Grafico.editor(figure)
    Makie.colorbuffer(figure)
    panel = WgpuMakie.plot_editor(figure)
    states = Channel{Any}(Inf)
    ## The panel sends each edit to the task of the figure's screen, which then sends the new state.
    on(state -> put!(states, state), panel.editor.state)
    return PanelUser(figure, panel, states)
end
function new_state(user)
    timedwait(() -> isready(user.states), 60) === :ok || error("The edit did not reach the figure.")
    return take!(user.states)
end

lines(user) = [row.line for card in user.panel.page.cards for row in card.rows]
rows(user) = [row for card in user.panel.page.cards for row in card.rows]
controls(user) = WgpuMakie.EditorPanel.blocks(user.panel)
"The blocks of the setting with the given name in the panel, such as `X Label`."
setting(user, name) = only(row for row in rows(user) if any(b -> b isa Makie.Label && b.text[] == name, row.blocks)).blocks
control(user, label) = first(b for b in controls(user) if b isa Union{Plate, WgpuMakie.EditorPanel.Dropdown} && b.label[] == label)
shows(user, label) = any(b -> b isa Union{Plate, WgpuMakie.EditorPanel.Dropdown} && b.label[] == label, controls(user))

events(user) = Makie.events(user.panel.page.area.scene)
box(block) = block.layoutobservables.computedbbox[]
button(user, action) = events(user).mousebutton[] = Makie.MouseButtonEvent(Mouse.left, action)
function click_at(user, position)
    events(user).mouseposition[] = Tuple(Float64.(position))
    button(user, Mouse.press)
    button(user, Mouse.release)
end
click(user, block; below = nothing) = click_at(user, (minimum(box(block))[1] + min(20, widths(box(block))[1] / 2),
    below === nothing ? minimum(box(block))[2] + widths(box(block))[2] / 2 : minimum(box(block))[2] - below))
function type_code(user, field, text)
    click(user, field)
    field.displayed_string[] = text
    events(user).keyboardbutton[] = Makie.KeyEvent(Keyboard.enter, Keyboard.press)
    return new_state(user)
end
field(blocks) = only(b for b in blocks if b isa Makie.Textbox)

# `lines(ys)` takes its only column as y, so the panel shows the column as y and offers to add x.
@testset "The panel adds x to a mapping of one column" begin
    user = PanelUser(Grafico.figure(@plot data((; a = 1:5, b = 5:-1:1)) * mapping(:b) * visual(Lines)))
    source = Grafico.graphic(user.figure)
    @test any(b -> b isa Makie.Label && b.text[] == "y", controls(user))
    new = first(row for row in rows(user) if row.line isa WgpuMakie.EditorPanel.NewMapping)
    click(user, only(b for b in new.blocks if b isa Plate && b.label[] == "+"))
    new_state(user)
    @test occursin("x = :a", repr(source[]))
    axis = only(b for b in user.figure.content if b isa Makie.Axis)
    line = only(p for p in Makie.collect_atomic_plots(axis.scene) if p isa Lines)
    @test line[1][] == Point2f.(1:5, 5:-1:1)
    close(user.panel.screen)
end

@testset "The panel edits the layers of a Grafico plot and shows its changes" begin
    table = [(x = Float64(i), y = Float64(i)^2) for i in 1:5]
    user = PanelUser(Grafico.figure(@plot data(table) * mapping(:x, :y) begin
        visual(Scatter; marker = :circle, markersize = 9, rotation = 0.1)
        visual(Lines)
    end))
    (; panel) = user
    source = Grafico.graphic(user.figure)
    code() = repr(source[])

    ## The second option of the open list is `:rect`.
    click(user, control(user, ":circle"))
    click(user, control(user, ":circle"); below = 40)
    new_state(user)
    @test occursin("marker = :rect", code())

    type_code(user, field(setting(user, "rotation")), "1 / 4")
    @test occursin("rotation = 0.25", code())

    ## Code that fails leaves the plot as it is.
    @test type_code(user, field(setting(user, "rotation")), "no_such_name")["error"] !== nothing
    @test occursin("rotation = 0.25", code())

    ## A change from the code shows in the panel.
    source[] = Grafico.set_visual(source[], 1, :markersize, 21)
    new_state(user)
    @test shows(user, "21")

    ## The controls of the first layer move to the second one when it opens, and edit that layer.
    ## `update!` stands for the task that opens a layer after a click on its title.
    source[] = Grafico.set_visual(source[], 2, :overdraw, false)
    new_state(user)
    before = controls(user)
    panel.open_item = WgpuMakie.EditorPanel.LayerItem(panel.state["layers"][2]["id"])
    update!(panel)
    @test issubset(controls(user), before)
    type_code(user, field(setting(user, "overdraw")), "1 > 0")
    @test occursin("rotation = 0.25", code())
    @test occursin("overdraw = true", code())

    click(user, control(user, "+ Add Layer"))
    new_state(user)
    @test length(source[].lines) == 3
    @test count(card -> card.key isa WgpuMakie.EditorPanel.LayerItem, panel.page.cards) == 3
    close(panel.screen)
end

@testset "The other tabs edit a Grafico plot" begin
    user = PanelUser(Grafico.figure(@plot data((; x = 1:5, y = 1:5, c = ["a", "b", "a", "b", "a"])) * mapping(:x, :y; color = binned(:c)) * visual(Scatter)))
    (; panel) = user
    source = Grafico.graphic(user.figure)
    code() = repr(source[])
    axis = only(b for b in user.figure.content if b isa Makie.Axis)

    show_tab!(panel, AxesTab())
    type_code(user, field(setting(user, "Title")), "Rain")
    type_code(user, field(setting(user, "X Label")), "Day")
    type_code(user, field(setting(user, "Y Limits")), "(0, 8)")
    ## The second scale is `log10`.
    dropdown = only(b for b in setting(user, "X Scale") if b isa WgpuMakie.EditorPanel.Dropdown)
    click(user, dropdown)
    click(user, dropdown; below = 40)
    new_state(user)
    click(user, control(user, "Reverse Y"))
    new_state(user)
    axis = only(b for b in user.figure.content if b isa Makie.Axis)
    @test (axis.title[], axis.xlabel[], axis.xscale[], axis.yreversed[]) == ("Rain", "Day", log10, true)
    @test extrema(axis.finallimits[])[2][2] == 8

    ## Each edit has an entry in the history of the figure, and the buttons go through it.
    before = code()
    click_at_bar(name) = (panel.bar[name].clicks[] += 1; new_state(user))
    click_at_bar(:undo)
    @test !only(b for b in user.figure.content if b isa Makie.Axis).yreversed[]
    click_at_bar(:redo)
    @test code() == before

    show_tab!(panel, MarksTab())
    click(user, control(user, "+"))
    new_state(user)
    @test occursin("Makie.Text", code())
    click(user, control(user, "×"))
    new_state(user)
    @test !occursin("Makie.Text", code())
    ## The second kind of mark is a horizontal line, here in the middle of the limits from 0 to 8.
    kinds = control(user, "Text")
    click(user, kinds)
    click(user, kinds; below = 40)
    click(user, control(user, "+"))
    new_state(user)
    @test occursin("visual(HLines, 4)", code())
    type_code(user, field(only(row for row in rows(user) if row.line isa WgpuMakie.EditorPanel.Mark).blocks), "visual(HLines, 5)")
    @test occursin("visual(HLines, 5)", code())

    show_tab!(panel, StyleTab())
    click(user, control(user, "dark"))
    new_state(user)
    @test source[].theme.base === :dark
    click(user, control(user, "T"))
    new_state(user)
    @test occursin("position = :top", code())
    ## The chosen side has a button that removes the setting.
    click(user, only(b for b in setting(user, "Position") if b isa Plate && b.label[] == "×"))
    new_state(user)
    @test !occursin("position", code())

    ## The first color gives the setting a value that the user can remove. The picker stays open, so
    ## the user can go on.
    swatch = only(b for b in setting(user, "Fill") if b isa ColorButton)
    click(user, swatch)
    for x in (0.2, 0.8)
        click_at(user, minimum(box(swatch)) .+ (8 + 180x, 150 - WgpuMakie.EditorPanel.PICKER_SIZE[2] - 3))
        new_state(user)
        @test swatch.is_open[]
    end
    @test occursin("backgroundcolor", code())
    events(user).keyboardbutton[] = Makie.KeyEvent(Keyboard.escape, Keyboard.press)
    @test !swatch.is_open[]

    show_tab!(panel, InspectorTab())
    type_code(user, field(setting(user, "Columns")), "x, c")
    @test source[].inspector.fields == [:x, :c]

    show_tab!(panel, CodeTab())
    click(user, control(user, "Imports"))
    @test occursin("using", new_state(user)["code"])
    @test any(line -> line isa WgpuMakie.EditorPanel.CodeText && occursin("using", line.text), lines(user))

    ## The user comes back to a tab, and finds its controls.
    show_tab!(panel, AxesTab())
    @test field(setting(user, "Title")).displayed_string[] == "Rain"
    @test all(block -> minimum(box(block))[1] >= 0, controls(user))
    @test all(row -> all(block -> maximum(box(block))[1] < 0, row.blocks), panel.page.spare)
    ## They are the same ones, and the user finds the tab scrolled as before. The controls of the other
    ## tab do not react meanwhile.
    before = controls(user)
    resize!(panel.figure, 300, 200)
    WgpuMakie.scroll!(panel.page.area, 20)
    show_tab!(panel, StyleTab())
    @test panel.page.area.scrolled == 0
    @test !any(block -> events(user).mouseposition[] in box(block), before)
    show_tab!(panel, AxesTab())
    @test controls(user) == before
    @test panel.page.area.scrolled == 20

    ## The panel makes the tabs that the user has not opened when it has nothing else to do.
    other = WgpuMakie.plot_editor(user.panel.screen.figure)
    WgpuMakie.EditorPanel.make_pages!(() -> true, other)
    @test length(other.pages) == length(WgpuMakie.EditorPanel.available_tabs(other.state))
    @test all(page -> !isempty(WgpuMakie.EditorPanel.rows(page)), values(other.pages))
    close(panel.screen)
end

@testset "The panel edits a plain Makie figure" begin
    figure = Figure(size = (300, 300))
    axis = Axis(figure[1, 1]; title = "Wind")
    line = lines!(axis, 1:5; color = :red, linewidth = 2, label = "north")
    dots = scatter!(axis, 1:5; color = 1:5)
    user = PanelUser(figure)
    (; panel) = user
    @test shows(user, "Axis 1: Wind") && shows(user, "Lines: north") && shows(user, "Scatter")
    @test !any(tab -> tab isa StyleTab, keys(panel.bar))

    ## The user picks a color: the middle of the square, then the start of the strip of the opacity.
    swatch = only(b for b in setting(user, "color") if b isa ColorButton)
    click(user, swatch)
    @test swatch.is_open[]
    corner = minimum(box(swatch)) .- (0, WgpuMakie.EditorPanel.PICKER_SIZE[2] + 3)
    click_at(user, corner .+ (98, 112))
    new_state(user)
    @test line.color[] ≈ RGBAf(0.5, 0.25, 0.25, 1) atol = 0.01
    click_at(user, corner .+ (98, 15))
    new_state(user)
    @test Makie.to_color(line.color[]).alpha ≈ 0.5 atol = 0.01
    ## A click beside the picker closes it.
    click_at(user, (1, 1))
    @test !swatch.is_open[]

    ## The code changes an attribute, and the panel shows it at the next update of the window.
    line.linewidth = 7
    WgpuMakie.flush_updates!(panel.screen)
    timedwait(() -> shows(user, "7"), 5)
    @test shows(user, "7")

    show_tab!(panel, AxesTab())
    type_code(user, field(setting(user, "Title")), "Rain")
    type_code(user, field(setting(user, "X Limits")), "(-1, 9)")
    @test axis.title[] == "Rain"
    @test axis.limits[] == ((-1, 9), nothing)

    show_tab!(panel, InspectorTab())
    panel.editor.selection[] = (dots, 3)
    timedwait(() -> shows(user, "Copy Point"), 5)
    @test shows(user, "3")
    close(panel.screen)
end

end
