# Run the viewer natively, without a page: the messages of both figures are in one array of bytes.
s = read("viewer4.jl", String)
s = replace(s, r"@inline byte\(i\) = .*" => "@inline byte(i) = MEM[i + 1]", r"\nsend\(plot, slot, bytes\) = .*" => "\nsend(plot, slot, bytes) = nothing")
name = ARGS[1]
const A, B = read(name * "_1.bin"), read(name * "_2.bin")
const MEM = [A; B]
write("/tmp/native_viewer.jl", s); include("/tmp/native_viewer.jl")
Timer(15) do _; ccall(:jl_exit, Cvoid, (Cint,), 9); end
receive(Int32(1), Int32(0), Int32(length(A)))
@time receive(Int32(2), Int32(length(A)), Int32(length(MEM)))
send_letters()
for (i, p) in enumerate(PAIRS); isempty(p.parts) || println(i, " ", p.a.kind, " ", length(p.parts), " parts, ", p.kind); end
for t in (0f0, 0.3f0, 0.6f0, 1f0), (i, p) in enumerate(PAIRS)
    isempty(p.parts) && continue
    send_parts(Int32(i), p, t); 
end
let p = filter(p -> !isempty(p.parts), PAIRS); f() = for (i, q) in enumerate(p); send_parts(Int32(i), q, 0.5f0); end; f(); @time f(); end
