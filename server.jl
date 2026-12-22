using WasmCodegen
while true
    while !isfile("/tmp/go"); sleep(0.2); end
    rm("/tmp/go"); out = open("/tmp/build.out", "w")
    try
        m = Module(); Core.eval(m, :(using Base; include(p) = Base.include($m, p)))
        Base.include(m, "/home/user/check/app/$(readchomp("/tmp/which")).jl")
        redirect_stdio(stdout = out, stderr = out) do
            t = @elapsed c = Base.invokelatest() do
                WasmCodegen.compile([WasmCodegen.Entry(f, at) for (f, at) in Base.invokelatest(getglobal, m, :ENTRIES)]; config = WasmCodegen.Config(import_libraries = ["gpu"]))
            end
            write("/home/user/check/app/$(readchomp("/tmp/which")).wasm", c.bytes)
            println(length(c.bytes), " bytes; ", length(c.cgm.funcs), " functions; ", round(t, digits = 1), " s")
        end
    catch e; println(out, first(sprint(showerror, e), 3000)) end
    close(out); touch("/tmp/done")
end
