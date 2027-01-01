# Times are frame numbers at 50 fps. All edit points are also on 25 fps frames.
const FPS = 50
const START, DOTS, FLY, PROJECTED, CONNECT, LINE = 48,94,150,258,310,356
const LIFT, NAME, REWIND = 376,966,1036
const REVERSE_SPEED = 5
const MOTION = vcat(START:DOTS-1, FLY:PROJECTED-1, CONNECT:LINE-1, LIFT:NAME)
const FRAMES = REWIND + (length(MOTION)-1)÷REVERSE_SPEED

# Keep the visual motion continuous from the camera lift to the last color sweep.
# Limit the influence of fast, offscreen coils and smooth the speed over ~0.4 s.
function motion_path(cloud)
    probes=cloud[1:163:end]
    time=range(OPEN,LAST_POSE,length=801)
    speed=zeros(length(time))
    prev=fill(Point2f(0),length(probes))
    for (i,s) in enumerate(time)
        f=lens(s,true)
        for (j,p) in enumerate(probes)
            xy=first(f(p))
            x,y=xy
            if abs(x)<2.6 && abs(y)<1.2
                speed[i]+=min(sum(abs2,xy-prev[j]),0.010)
            end
            prev[j]=xy
        end
    end
    speed[1]=speed[2]
    speed=sqrt.(speed./length(probes))./step(time)
    mass=zeros(length(time))
    for i in 2:length(time)
        region=max(1,i-14):min(length(time),i+14)
        v=sum(@view speed[region])/length(region)
        mass[i]=mass[i-1]+sqrt(0.65+min(v,3.6))
    end
    mass./=mass[end]
    map(range(0,1,length=NAME-LIFT+1)) do u
        i=clamp(searchsortedlast(mass,u),1,length(mass)-1)
        mix(time[i],time[i+1],(u-mass[i])/(mass[i+1]-mass[i]))
    end
end

# Reverse the exact same motion at 5x without replaying the reading holds.
# Odd stride and even edit points keep the 25 fps version on the same frames.
function reverse_frames()
    out=MOTION[end:-REVERSE_SPEED:2]
    @assert length(out)==FRAMES-REWIND && all(diff(out).<0)
    @assert all(iseven,out[1:2:end])
    out
end

function record(io,draw)
    bytes=2W*2H*4
    buf=Vector{UInt8}(undef,bytes)
    for i in 0:REWIND-1
        if !(START>=i>0 || FLY>=i>DOTS || CONNECT>=i>PROJECTED || LIFT>i>LINE || i>NAME)
            copyto!(buf,vec(reinterpret(UInt8,draw(i))))
        end
        write(io,buf)
    end
    for i in reverse_frames()
        seek(io,i*bytes)
        read!(io,buf)
        seekend(io)
        write(io,buf)
    end
    @assert position(io)==FRAMES*bytes
end
