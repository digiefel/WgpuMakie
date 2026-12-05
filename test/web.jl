# The WebAssembly viewer in a web page: the size of the viewer, and how long a page takes to show a
# figure in Chrome for Testing, with and without the GPU programs that an earlier page compiled.
#
# The test builds the viewer with `web/build.sh`, which needs the Rust tools that the script names,
# and it needs Chrome for Testing as Playwright installs it: `npx playwright install chromium`.
# Only on macOS does the test open pages. There it knows the cache of compiled GPU programs (Metal's),
# so it can empty that cache and measure a cold start. Elsewhere it checks only the size: with no GPU,
# headless Chrome destroys the WebGPU device right after a page first draws on a canvas, so the page
# shows nothing, and its times would mean nothing. Run it alone from lib/WgpuMakie:
#
#     julia --project=. -e 'using Pkg; Pkg.test(test_args = ["web.jl"])'

using Test, WgpuMakie, Makie, Base64

# The limits that the viewer should meet. TODO: the size and the cold start fail today.
const MAX_WASM_BYTES = 500_000
const MAX_WARM_MS = 300
const MAX_COLD_MS = 500
const STARTS = 3  # page loads of each kind; the test checks their median

const BUILT = joinpath(pkgdir(WgpuMakie), "crates", "target", "web-module")
const WASM = joinpath(BUILT, "wgpu_makie_web_bg.wasm")
const WEB = joinpath(pkgdir(WgpuMakie), "web")

# The newest Chrome for Testing that Playwright installed, in its folder on macOS or Linux, or in
# the folder that PLAYWRIGHT_BROWSERS_PATH names.
function chrome_for_testing()
    dir = get(ENV, "PLAYWRIGHT_BROWSERS_PATH",
        Sys.isapple() ? joinpath(homedir(), "Library", "Caches", "ms-playwright") :
        joinpath(homedir(), ".cache", "ms-playwright"))
    builds = filter(b -> occursin(r"^chromium-\d+$", b), isdir(dir) ? readdir(dir) : String[])
    isempty(builds) && error("Chrome for Testing is missing. Install it with `npx playwright install chromium`.")
    newest = joinpath(dir, argmax(b -> parse(Int, split(b, '-')[2]), builds))
    Sys.isapple() && return joinpath(newest, "chrome-mac-arm64", "Google Chrome for Testing.app", "Contents",
        "MacOS", "Google Chrome for Testing")
    return joinpath(newest, only(filter(startswith("chrome-linux"), readdir(newest))), "chrome")
end

# One HTML page that shows `fig` with the WebAssembly viewer, with no other file and no server.
# When the figure is on screen, the page logs a line with the time of each step, in milliseconds
# since the browser started to load it.
# WIP: a saved figure would come from `save("x.html", fig)`, which does not exist yet.
function web_page(fig; size)
    messages = Vector{UInt8}[]
    screen = WgpuMakie.display_in_client(b -> push!(messages, copy(b)), fig; size)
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
    <script type="text/plain" id="wasm">$(gzip(read(WASM)))</script>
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
    await openViewer(document.getElementById('figure'), first, () => {})
    await new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))
    times.shown = performance.now()
    console.log('WGPUMAKIE_TIMES ' + JSON.stringify(times))
    </script>
    """
end

# Open `page` in headless Chrome for Testing and give the times that it logs. `cold` first deletes
# the GPU programs that earlier pages compiled, so the page compiles all of its own.
function open_page(chrome, page; cold)
    if cold
        cache = joinpath(readchomp(`getconf DARWIN_USER_CACHE_DIR`), "com.google.chrome.for.testing.helper",
            "com.apple.metal")
        rm(cache; recursive = true, force = true)
    end
    # Chrome refuses to start its sandbox as root, which is the user in a container.
    sandbox = Sys.islinux() && ccall(:getuid, Cuint, ()) == 0 ? `--no-sandbox` : ``
    mktempdir() do dir
        log = joinpath(dir, "chrome.log")
        cmd = `$chrome --headless=new --user-data-dir=$(joinpath(dir, "profile")) --enable-unsafe-webgpu
            --enable-unsafe-swiftshader $sandbox
            --no-first-run --enable-logging=stderr --v=0 file://$page`
        process = run(pipeline(cmd; stdout = devnull, stderr = log); wait = false)
        line = nothing
        for _ in 1:300  # 30 seconds
            line = findfirst(contains("WGPUMAKIE_TIMES"), readlines(log))
            line === nothing || break
            sleep(0.1)
        end
        kill(process)
        wait(process)
        line === nothing && error("The page showed no figure in 30 seconds; see $log")
        text = readlines(log)[line]
        return Dict(k => parse(Float64, v) for (k, v) in eachmatch(r"\"(\w+)\":([\d.]+)", text))
    end
end

@testset "WebAssembly viewer" begin
    @testset "Size" begin
        run(`sh $(joinpath(WEB, "build.sh"))`)
        println("WebAssembly viewer: $(filesize(WASM)) bytes (limit $MAX_WASM_BYTES)")
        @test filesize(WASM) <= MAX_WASM_BYTES
        Sys.isapple() ||
            println("Pages are skipped: off macOS, the test cannot measure a cold start, and without a GPU, Chrome draws nothing.")
    end

    Sys.isapple() && @testset "Times in a web page" begin
        chrome = chrome_for_testing()

        x = range(0, 4π, 200)
        fig = Figure(size = (600, 350))
        ax = Axis(fig[1, 1], title = "Wave")
        lines!(ax, x, sin.(x); linewidth = 3)
        scatter!(ax, [Point2f(0, 0)]; markersize = 15, color = :red)
        text!(ax, 0.5, 1.2; text = "t = 0.00 s")
        page = joinpath(mktempdir(), "wave.html")
        write(page, web_page(fig; size = (600, 350)))

        median(v) = sort(v)[(length(v) + 1) ÷ 2]
        cold = [open_page(chrome, page; cold = true) for _ in 1:STARTS]
        cold_ms = median([t["shown"] for t in cold])
        println("Page shows the figure, cold: $(round.(Int, [t["shown"] for t in cold])) ms, median $(round(Int, cold_ms)) (limit $MAX_COLD_MS)")
        # The first page after a cold one can still compile some programs, so it does not count.
        open_page(chrome, page; cold = false)
        warm = [open_page(chrome, page; cold = false) for _ in 1:STARTS]
        warm_ms = median([t["shown"] for t in warm])
        println("Page shows the figure, warm: $(round.(Int, [t["shown"] for t in warm])) ms, median $(round(Int, warm_ms)) (limit $MAX_WARM_MS)")
        # The steps of the page, in milliseconds since it started to load, from the median warm start.
        println("Steps of a warm start: ", sort(warm; by = t -> t["shown"])[(STARTS + 1) ÷ 2])

        @test warm_ms <= MAX_WARM_MS
        @test cold_ms <= MAX_COLD_MS
    end
end
