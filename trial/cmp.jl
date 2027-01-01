using Serialization
d, ref = ARGS[1], ARGS[2]; vs = ARGS[3:end]
names = sort([split(f, " | ")[2] for f in readdir(d) if startswith(f, ref * " | ")])
println(rpad("case", 36), join(rpad.(vs, 28)))
for n in names
    a = deserialize(joinpath(d, "$ref | $n")); ink = count(!=(a[1]), a)
    print(rpad(n, 36))
    for v in vs
        f = joinpath(d, "$v | $n"); isfile(f) || (print(rpad("-", 28)); continue)
        b = deserialize(f); D = [maximum(abs.(Int.(x[1:3]) .- Int.(y[1:3]))) for (x, y) in zip(a, b)]
        print(rpad("$(count(>(30), D)) >30, $(count(>(100), D)) >100 max $(maximum(D))", 28))
    end
    println(" ink $ink")
end
