# Figures drawn without a viewer process: the messages that a viewer would get, collected so that a
# page can give them to the WebAssembly viewer later, without Julia.

"""
    offline_screen(fig; size = (600, 400))

Lay `fig` out at `size`, in logical pixels, on a screen that collects messages instead of sending
them to a viewer. [`drawn_messages`](@ref) gives the messages that draw it as it is now.
"""
function offline_screen(fig::Makie.Figure; size = (600, 400))
    Makie.resize!(fig.scene, size...)
    Makie.update_state_before_display!(fig)
    screen = make_screen(Val(:rust), nothing, ScreenConfig("offline", false, 1.0f0, Tuple(size), :zoom); shares_window = false)
    screen.scene = fig.scene
    screen.figure = fig
    screen.open = true
    return screen
end

"""
    drawn_messages(screen) -> Batch

The messages that draw the figure of an [`offline_screen`](@ref) as it is now: every scene, plot,
axis and the layout, whether or not they changed since the last call. Glyphs are the exception: a
glyph atlas message adds only the glyphs that no earlier call sent, so a viewer needs all of them,
in order. [`write_frame`](@ref) writes them for a viewer, and [`messages`](@ref) gives them as dictionaries.
"""
function drawn_messages(screen::Screen)
    msgs = Batch(screen)
    _collect_figure_axes_msgs!(screen, screen.figure, msgs)
    _collect_layout_meta_msg!(screen, screen.figure, msgs)
    _collect_subtree_msgs!(screen, screen.scene, nothing, msgs)
    return _collect_flush_msgs!(screen, msgs; include_axes = true, include_layout = true)
end

"""
    hello_message(screen)

The first message a viewer needs: the protocol version, and the size and pixel density of the figure.
"""
hello_message(screen::Screen) = Dict{String,Any}("op" => "hello", "protocol_version" => PROTOCOL_VERSION,
    "title" => screen.config.title, "size" => UInt32[screen.config.size...], "px_per_unit" => Float32(Makie.px_per_unit(screen)))
