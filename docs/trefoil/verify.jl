# Independent of the renderer and of any graphics device.
include("timeline.jl")
function check_sequence(path)
    bytes=1520*640*4
    @assert filesize(path)==FRAMES*bytes
    forward=Vector{UInt8}(undef,bytes)
    reverse=similar(forward)
    open(path,"r") do io
        seek(io,LIFT*bytes)
        read!(io,forward)
        for i in LIFT+1:NAME
            read!(io,reverse)
            @assert reverse!=forward "Unexpected hold at frame $i"
            forward,reverse=reverse,forward
        end
        for (i,f) in enumerate(reverse_frames())
            seek(io,f*bytes)
            read!(io,forward)
            seek(io,(REWIND+i-1)*bytes)
            read!(io,reverse)
            @assert reverse==forward "Rewind mismatch at frame $i"
        end
    end
    println(basename(path)," passed (",FRAMES," frames, ",FRAMES-REWIND," exact rewind frames)")
end
for theme in ("light","dark")
    check_sequence(joinpath(ENV["TREFOIL_FRAMES"],"rewind-"*theme*".raw"))
end
