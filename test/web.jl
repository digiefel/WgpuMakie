# The WebAssembly viewer in a web page: the size of the viewer, and how long a page takes to show a
# figure in Chrome for Testing, with and without the GPU programs that an earlier page compiled.
#
# Needs Chrome for Testing as Playwright installs it:
# `npx playwright install chromium`. Runs on macOS only, where the cache of compiled GPU programs
# (Metal's) is known, so the test can empty it for a cold start. Run it from the folder of the package:
#
#     julia --project=. test/web.jl

using Test, WgpuMakie, Makie, Base64

# The limits that the viewer should meet. TODO: the size and the cold start fail today.
const MAX_WASM_BYTES = 500_000
const MAX_WARM_MS = 300
const MAX_COLD_MS = 500
const STARTS = 3  # page loads of each kind; the test checks their median

const WEB = WgpuMakie.web_viewer_folder(; viewer = :rust)
const BUILT = joinpath(WEB, "module")

# The newest Chrome for Testing that Playwright installed.
function chrome_for_testing()
    dir = joinpath(homedir(), "Library", "Caches", "ms-playwright")
    builds = filter(startswith("chromium-"), isdir(dir) ? readdir(dir) : String[])
    isempty(builds) && error("Chrome for Testing is missing. Install it with `npx playwright install chromium`.")
    newest = argmax(b -> parse(Int, split(b, '-')[2]), builds)
    return joinpath(dir, newest, "chrome-mac-arm64", "Google Chrome for Testing.app", "Contents", "MacOS",
        "Google Chrome for Testing")
end

# One HTML page that shows `fig` with the WebAssembly viewer, with no other file and no server.
# When the figure is on screen, the page logs a line with the time of each step, in milliseconds
# since the browser started to load it. `then` is JavaScript that runs after that, with the
# viewer as `viewer` and the first messages as `first`.
# WIP: a saved figure would come from `save("x.html", fig)`, which does not exist yet.
function web_page(fig; size, then = "")
    messages = Vector{UInt8}[]
    screen = WgpuMakie.display_in_client(b -> push!(messages, copy(b)), fig; size, viewer = :rust)
    n = -1
    while n != length(messages)  # wait until the figure is complete
        n = length(messages)
        sleep(1.0)
    end
    close(screen)

    gzip(data) = base64encode(read(pipeline(`gzip -9c`; stdin = IOBuffer(data))))
    # The page holds JavaScript as text, so a script must not contain the tag that would end it.
    function code(path)
        text = read(path, String)
        occursin("</script", text) && error("$path contains </script")
        return text
    end
    return """
    <!doctype html>
    <meta charset="utf-8">
    <script>window.pageStart = performance.now()</script>
    <div id="figure" style="width: $(size[1])px; height: $(size[2])px"></div>
    <script type="text/plain" id="wasm">$(gzip(read(joinpath(BUILT, "wgpu_makie_web_bg.wasm"))))</script>
    <script type="text/plain" id="messages">$(gzip(reduce(vcat, messages)))</script>
    <script type="module">
    const times = { script: window.pageStart }
    // Unpack the base64 text of a gzip file that the page holds.
    const unpack = async id => {
      const zipped = Uint8Array.from(atob(document.getElementById(id).textContent), c => c.charCodeAt(0))
      const stream = new Blob([zipped]).stream().pipeThrough(new DecompressionStream('gzip'))
      return new Uint8Array(await new Response(stream).arrayBuffer())
    }

    // The JavaScript of the viewer, from three files, in this one script: viewer.js imports the
    // other two, so here it uses their functions directly.
    $(code(joinpath(BUILT, "wgpu_makie_web.js")))
    $(code(joinpath(WEB, "pixels.js")))
    const init = __wbg_init
    $(replace(code(joinpath(WEB, "viewer.js")), r"^import .*$"m => ""))

    await init({ module_or_path: await unpack('wasm') })
    times.wasm = performance.now()
    // Each message starts with its length, so all of them together are one batch for the viewer.
    const first = [await unpack('messages')]
    times.messages = performance.now()
    // The devices that the viewers ask for, in order.
    const devices = []
    const requestDevice = GPUAdapter.prototype.requestDevice
    GPUAdapter.prototype.requestDevice = async function (...args) {
      const device = await requestDevice.apply(this, args)
      devices.push(device)
      return device
    }
    // The number of shader modules that the viewers make.
    let modules = 0
    const createShaderModule = GPUDevice.prototype.createShaderModule
    GPUDevice.prototype.createShaderModule = function (...args) {
      modules++
      return createShaderModule.apply(this, args)
    }
    // The textures that the viewers made and have not destroyed.
    const live = new Set()
    const createTexture = GPUDevice.prototype.createTexture
    GPUDevice.prototype.createTexture = function (...args) {
      const texture = createTexture.apply(this, args)
      live.add(texture)
      return texture
    }
    const destroyTexture = GPUTexture.prototype.destroy
    GPUTexture.prototype.destroy = function () {
      live.delete(this)
      return destroyTexture.apply(this)
    }
    const viewer = await openViewer(document.getElementById('figure'), first, () => {})
    await new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))
    times.shown = performance.now()
    console.log('WGPUMAKIE_TIMES ' + JSON.stringify(times))
    $then
    </script>
    """
end

# Open `page` in headless Chrome for Testing and give the numbers of the line that it logs after
# `marker`. `cold` first deletes the GPU programs that earlier pages compiled, so the page compiles
# all of its own.
function open_page(chrome, page; cold, marker = "WGPUMAKIE_TIMES")
    if cold
        cache = joinpath(readchomp(`getconf DARWIN_USER_CACHE_DIR`), "com.google.chrome.for.testing.helper",
            "com.apple.metal")
        rm(cache; recursive = true, force = true)
    end
    mktempdir() do dir
        log = joinpath(dir, "chrome.log")
        cmd = `$chrome --headless=new --user-data-dir=$(joinpath(dir, "profile")) --enable-unsafe-webgpu
            --no-first-run --enable-logging=stderr --v=0 file://$page`
        process = run(pipeline(cmd; stdout = devnull, stderr = log); wait = false)
        line = nothing
        for _ in 1:300  # 30 seconds
            line = findfirst(contains(marker), readlines(log))
            line === nothing || break
            sleep(0.1)
        end
        kill(process)
        wait(process)
        line === nothing && error("The page logged no line '$marker' in 30 seconds; see $log")
        text = readlines(log)[line]
        return Dict(k => parse(Float64, v) for (k, v) in eachmatch(r"\"(\w+)\":([\d.]+)", text))
    end
end

# A plot window draws each new figure in its viewer, so a viewer that keeps the graphics memory of
# the old figure until the garbage collector runs fills the memory of the graphics card.
@testset "New figures and viewers make no new graphics objects" begin
    Sys.isapple() || error("The test of the web viewer runs only on macOS.")
    fig = Figure(size = (300, 200))
    lines!(Axis(fig[1, 1]), 1:10, rand(10))
    page = joinpath(mktempdir(), "close.html")
    # WebKit keeps part of the memory of each device, shader module and pipeline until the page
    # closes, so the viewers of a page share them, and a new figure in a viewer makes none.
    # The drawing buffers of a canvas stay until the garbage collector collects it, so a closed
    # viewer leaves its canvas with 0 by 0 pixels.
    write(page, web_page(fig; size = (300, 200), then = """
        const once = modules
        const textures = live.size
        for (let i = 0; i < 3; i++) {
          viewer.restart(first)
          await new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))
        }
        const restarted = modules
        const restartedTextures = live.size
        const canvas = document.querySelector('#figure canvas')
        viewer.close()
        const second = await openViewer(document.getElementById('figure'), first, () => {})
        second.close()
        console.log('WGPUMAKIE_CLOSED ' + JSON.stringify({ devices: devices.length, once, restarted, after: modules, pixels: canvas.width * canvas.height, textures, restartedTextures }))
        """))
    closed = open_page(chrome_for_testing(), page; cold = false, marker = "WGPUMAKIE_CLOSED")
    @test closed["devices"] == 1
    @test closed["once"] > 0
    @test closed["restarted"] == closed["once"]
    @test closed["pixels"] == 0
    # A new figure frees the textures of the old one at once, such as its atlas of glyphs.
    @test closed["restartedTextures"] <= closed["textures"]
    # A new viewer makes only the shader module of its panels.
    @test closed["after"] == closed["restarted"] + 1
end

@testset "WebAssembly viewer in a web page" begin
    # The test empties Metal's cache, which exists only on macOS.
    Sys.isapple() || error("The test of the web viewer runs only on macOS.")
    wasm = joinpath(BUILT, "wgpu_makie_web_bg.wasm")
    isfile(wasm) || error("The WebAssembly viewer is missing from $WEB.")
    chrome = chrome_for_testing()

    x = range(0, 4π, 200)
    fig = Figure(size = (600, 350))
    ax = Axis(fig[1, 1], title = "Wave")
    lines!(ax, x, sin.(x); linewidth = 3)
    scatter!(ax, [Point2f(0, 0)]; markersize = 15, color = :red)
    text!(ax, 0.5, 1.2; text = "t = 0.00 s")
    page = joinpath(mktempdir(), "wave.html")
    write(page, web_page(fig; size = (600, 350)))

    cold = [open_page(chrome, page; cold = true) for _ in 1:STARTS]
    # The first page after a cold one can still compile some programs, so it does not count.
    open_page(chrome, page; cold = false)
    warm = [open_page(chrome, page; cold = false) for _ in 1:STARTS]
    median(v) = sort(v)[(length(v) + 1) ÷ 2]
    cold_ms = median([t["shown"] for t in cold])
    warm_ms = median([t["shown"] for t in warm])

    println("""
        WebAssembly viewer: $(filesize(wasm)) bytes (limit $MAX_WASM_BYTES)
        Page shows the figure, cold: $(round.(Int, [t["shown"] for t in cold])) ms, median $(round(Int, cold_ms)) (limit $MAX_COLD_MS)
        Page shows the figure, warm: $(round.(Int, [t["shown"] for t in warm])) ms, median $(round(Int, warm_ms)) (limit $MAX_WARM_MS)""")
    @test filesize(wasm) <= MAX_WASM_BYTES
    @test warm_ms <= MAX_WARM_MS
    @test cold_ms <= MAX_COLD_MS
end
