module Proto
struct At{T} <: Any; address::UInt; end
@inline load(::Type{T}, a::UInt) where T = unsafe_load(Ptr{T}(a))
@inline store!(a::UInt, x::T) where T = (unsafe_store!(Ptr{T}(a), x); nothing)
take(bytes::Int) = UInt(ccall(:malloc, Ptr{Cvoid}, (Csize_t,), bytes))
fault() = throw(BoundsError())

const BLOB = let io = IOBuffer(); foreach(i -> write(io, UInt8(i % 251)), 0:4999); take!(io); end
const IR = """
@tables = private unnamed_addr constant [$(length(BLOB)) x i8] c"$(join("\\" * uppercase(string(b; base = 16, pad = 2)) for b in BLOB))", align 16
define i64 @entry() #0 {
  %a = ptrtoint ptr @tables to i64
  ret i64 %a
}
attributes #0 = { alwaysinline }
"""
@noinline @generated tables() = :(Base.llvmcall(($IR, "entry"), UInt64, Tuple{}))

struct Items; first::UInt; length::Int; room::Int; end
struct List{T}; at::UInt; end
@inline header(l::List) = load(Items, l.at)
Base.length(l::List) = header(l).length
@inline function Base.getindex(l::List{T}, i::Int) where T
    h = header(l); 1 <= i <= h.length || fault()
    load(T, h.first + (i - 1) * sizeof(T))
end
@noinline function grow!(l::List{T}) where T
    h = header(l); room = max(8, 2h.room); new = take(room * sizeof(T))
    for i in 0:h.length-1; store!(new + i * sizeof(T), load(T, h.first + i * sizeof(T))); end
    store!(l.at, Items(new, h.length, room)); nothing
end
@inline function Base.push!(l::List{T}, x) where T
    h = header(l); h.length == h.room && (grow!(l); h = header(l))
    store!(h.first + h.length * sizeof(T), convert(T, x)::T); store!(l.at, Items(h.first, h.length + 1, h.room)); nothing
end
struct P; a::NTuple{4,Float32}; b::Bool; c::Int; end
start() = (l = List{P}(take(sizeof(Items))); store!(l.at, Items(0, 0, 0)); l.at)
function work(at::UInt, n::Int)
    l = List{P}(at)
    for i in 1:n
        push!(l, P(ntuple(k -> Float32(k * i), Val(4)), isodd(i), Int(load(UInt8, tables() + i % 5000))))
    end
    s = 0.0
    for i in 1:length(l); p = l[i]; s += p.b ? sqrt(Float64(p.a[2])) + p.c : round(p.a[3] / 7); end
    return s
end
end
