# Compile a piece of code that manages its own memory with StaticCompiler.jl, and call it from Julia.
include("proto.jl")
using StaticCompiler, StaticTools, Libdl
at = Proto.start(); Proto.work(at, 10); expected = Proto.work(Proto.start(), 1000)
@override Proto.fault() = Base.llvmcall(("declare void @llvm.trap() noreturn\ndefine void @entry() #0 {\n call void @llvm.trap()\n unreachable\n}\nattributes #0 = { alwaysinline noreturn }", "entry"), Union{}, Tuple{})
@override Proto.take(bytes::Int) = UInt(StaticTools.malloc(bytes))
lib = compile_shlib([(Proto.start, ()), (Proto.work, (UInt, Int))], mktempdir(), "proto")
println(VERSION, " ", Sys.MACHINE, " ", filesize(lib), " bytes")
dlopen(lib) do h
    got = ccall(dlsym(h, :work), Float64, (UInt, Int), ccall(dlsym(h, :start), UInt, ()), 1000)
    println(got, " ", expected); got == expected || error("the results differ")
end
