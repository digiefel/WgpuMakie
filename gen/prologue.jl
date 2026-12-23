# gen/generator.jl writes this file from the headers of wgpu's C library. Do not edit it by hand.

# The constants of the headers use these names of C.
UINT32_C(value) = UInt32(value)
const UINT32_MAX, UINT64_MAX, NAN = typemax(UInt32), typemax(UInt64), NaN32
