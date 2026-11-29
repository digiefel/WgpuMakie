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
    screen = Screen(nothing, ScreenConfig("offline", false, 1.0f0, Tuple(size)))
    screen.scene = fig.scene
    screen.figure = fig
    screen.open = true
    return screen
end

"""
    drawn_messages(screen) -> Vector{Dict{String,Any}}

The messages that draw the figure of an [`offline_screen`](@ref) as it is now: every scene, plot,
axis and the layout, whether or not they changed since the last call. Glyphs are the exception: a
glyph atlas message adds only the glyphs that no earlier call sent, so a viewer needs all of them,
in order.
"""
function drawn_messages(screen::Screen)
    msgs = Dict{String,Any}[]
    _collect_figure_axes_msgs!(screen, screen.figure, msgs)
    _collect_layout_meta_msg!(screen, screen.figure, msgs)
    _collect_subtree_msgs!(screen, screen.scene, nothing, msgs)
    append!(msgs, _collect_flush_msgs!(screen; include_axes = true, include_layout = true))
    return msgs
end

"""
    hello_message(screen)

The first message a viewer needs: the protocol version, and the size and pixel density of the figure.
"""
hello_message(screen::Screen) = Dict{String,Any}("op" => "hello", "protocol_version" => PROTOCOL_VERSION,
    "title" => screen.config.title, "size" => UInt32[screen.config.size...], "px_per_unit" => screen.config.px_per_unit)

"""
    find_web_viewer() -> (; script, wasm)

The paths of the WebAssembly viewer, built for pages that load it with a plain `<script>`: the
JavaScript that defines `wasm_bindgen`, and the module it loads. Build them with
`lib/WgpuMakie/web/build.sh`.
"""
function find_web_viewer()
    dir = joinpath(@__DIR__, "..", "crates", "target", "web")
    script, wasm = joinpath(dir, "wgpu_makie_web.js"), joinpath(dir, "wgpu_makie_web_bg.wasm")
    isfile(script) && isfile(wasm) && return (; script, wasm)
    error("Could not find the WebAssembly viewer under $(abspath(dir)). Build it with `lib/WgpuMakie/web/build.sh`.")
end
