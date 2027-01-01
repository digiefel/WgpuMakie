using WgpuMakie, WebGPU
using WgpuMakie: Desktop, Description, describe!, Transition, Shader
include("lettering.jl")
const W,H = 760,320
const STRANDS,STEPS = 24,6000
const OPEN, KNOTS = 2.4, 1.84
const LAST_POSE = KNOTS + 10.56 + (3.83-2.42)/0.53
const XBOUND, ZBOUND = 3.44, 1.90
const DIR = ENV["TREFOIL_FRAMES"]

function swatch(s)
    n=parse(UInt32,s;base=16)
    Vec3f(n>>16,(n>>8)&255,n&255)/255f0
end
mix(a,b,t)=(1-t)*a+t*b
function dye(colors,t)
    v=clamp(t,0,1)*(length(colors)-1)
    i=min(floor(Int,v)+1,length(colors)-1)
    mix(colors[i],colors[i+1],Float32(v-i+1))
end
function smooth(a,b,t)
    u=clamp((t-a)/(b-a),0,1)
    u*u*(3-2u)
end
pulse(a,b,c,d,t)=smooth(a,b,t)*(1-smooth(c,d,t))
turn(x,y,θ) = (cos(θ)*x-sin(θ)*y,sin(θ)*x+cos(θ)*y)

include("intro.jl")
function particles()
    letters=lettering(STEPS)
    map(1:STRANDS*STEPS) do i
        j,m=divrem(i-1,STRANDS)
        h = 2π*m/STRANDS
        t = 2π*j/STEPS
        u=h+3t+0.54sin(3t)
        r=0.385+0.035sin(4h)
        X,Y,Z=center(t)
        dx,dy,dz=4cos(2t)+cos(t),4sin(2t)-sin(t),-3cos(3t)
        l=hypot(dx,dy)
        v,w=l/hypot(l,dz),dz/hypot(l,dz)
        nx,ny,nz=-dy/l*cos(u)-dx/l*w*sin(u),dx/l*cos(u)-dy/l*w*sin(u),v*sin(u)
        dx,dy,dz=r*nx,r*ny,r*nz
        # The same cross section runs through the plotting strokes and letters.
        ax,ay,bx,by=letters[j+1]
        q=m/(STRANDS-1)-0.5
        lx,ly=ax+0.075q*bx,ay+0.075q*by
        (;t,h,q,m,X,Y,Z,dx,dy,dz,lx,ly)
    end
end

# Orthographic camera. With tilt = π/2 and zero yaw and roll, the screen
# coordinates are exactly (X,Z) and the depth is -Y.
function camera(p,yaw,tilt,roll,width)
    X,Y,Z=p.X+width*p.dx,p.Y+width*p.dy,p.Z+width*p.dz
    tilt==π/2 && yaw==0 && roll==0 && return (X,Z,-Y)
    x,y=turn(X,Y,yaw)
    y,z=turn(y,Z,-tilt)
    x,y=turn(x,y,roll)
    x,y,z
end

# Slow the rotation as the strands separate, then resume the same orbit.
function artclock(s)
    # Round off both changes of angular velocity over a short interval.
    ramp(x) = x<=-0.18 ? 0.0 : x>=0.18 ? x : (x+0.18)^2/0.72
    u=(s-4.58)*0.63
    s-ramp(u)+ramp(u-KNOTS)
end
function lens(s,dark)
    r=artclock(s)
    width=smooth(OPEN,4.52,r)
    fleet=pulse(4.62,6.15,7.18,8.85,s)
    blues = swatch.(dark ? ("6055ef","368cff","46e2ed","b5ffe1") : ("3420a4","2151ce","007fbb","0b9e91"))
    prism = swatch.(dark ? ("12b7de","5beed5","4771ff","9752f2","ff4889","ff8c43","ffe89d") :
                         ("068979","038dbc","2551cf","692ec1","bc236f","ec4b24","ed9610"))
    ink=swatch.(dark ? ("6c49ff","4f8dff","2adedc","aff6ec") : ("3420af","274fe2","1484c7","049983"))
    # Rise from the XZ plot. The camera keeps moving as the threads fan out.
    rise=smooth(OPEN,5.50,r)
    swing=smooth(4.01,7.19,r)
    yaw=-0.59rise+1.93swing
    tilt=π/2-1.10rise+0.18sin(π*swing)
    roll=0.16sin(π*rise)-0.07swing
    fan=smooth(4.99,6.90,r)
    flight=pulse(5.83,7.40,7.75,9.42,r)
    phase=0.52+1.34smooth(5.58,8.92,r)+0.87*(r-6.88)
    # The propeller keeps turning as its strands open into the wave.
    w=clamp(2.42+0.53*(r-10.56),1.48,3.83)
    # Match the labeled view as the camera rises and then the full viewport.
    zoom=ZBOUND/(ZBOUND+2.26rise-0.85rise^2)
    full=smooth(OPEN,4.46,r)
    field=1.64/(1.64+2.52rise-0.85rise^2)
    kx=(W/H)*mix(zoom*(1-0.15rise)/XBOUND,field/3.60,full)
    ky=mix(zoom/ZBOUND,field/1.64,full)
    function shot(p)
        t,h,q=p.t,p.h,p.q
        a=t/π-1
        X,Y,Z=camera(p,yaw,tilt,roll,width)
        # Present exactly the same projected samples on the graph and in 3D.
        x,y,z=kx*X,ky*Y,Z
        # Each strand sweeps into its own rotating copy of the trefoil.
        angle=phase+q*(2.49+0.93sin(1.86r))
        lane=5.1q-0.40+1.92*(smooth(6.24,8.80,r)-0.5)
        radius=mix(0.236+q*0.154,0.395exp(lane),flight)
        θ=mix(angle,phase+0.82lane+0.44sin(2.51r+lane),flight)
        fx,fy=turn(p.X,p.Y,θ)
        fx=1.77radius*fx+flight*0.50sin(2.60r-0.78lane)
        fy=radius*fy+flight*0.23cos(2.1r-0.76lane)
        # The wave starts at the left before the last loop has opened.
        u=smooth(9.14+0.17a,10.48+0.17a,r)
        layer=sin(h+2t+4w)
        amp=0.66+0.34cos(π*a)
        wx=2.19a+0.051cos(h+3t-4w)
        wy=(0.44sin(3t-7w+0.25layer)+0.34cos(t+6w)+0.42q+0.15layer)*amp
        m=smooth(10.90+0.55a,12.13+0.55a,r)
        fx,fy=mix(mix(fx,wx,u),p.lx,m),mix(mix(fy,wy,u),p.ly,m)
        fz=mix(mix(2q,1.4q,u),q,m)
        x,y,z=mix(x,fx,fan),mix(y,fy,fan),mix(z,fz,fan)
        # Each filament traces one small trefoil. Alternating strands take
        # opposite sides of the spiral, with the largest loops nearest us.
        if fleet>0
            spin=2.57*(s-6.09)+1.32h+π*isodd(p.m)
            size=0.059+0.020cos(spin)
            # Interpolate camera angles and radii so shrinking strands keep
            # their three lobes while crossing the frame.
            split=s<6.60
            delay=1-2abs(q)
            spread=split ? smooth(4.62+0.63delay,5.54+0.61delay,s) : 1-smooth(7.18+0.54*(0.5-q),8.28+0.57*(0.5-q),s)
            k=split ? spread : 1-smooth(7.38+0.54*(0.5-q),8.28+0.57*(0.5-q),s)
            rot=mix(split ? yaw : θ,1.75*(s-6.15)+2.15q,k)
            pitch=mix(split ? tilt : 0.0,0.65sin(spin),k)
            ax,ay,az=camera(p,rot,pitch,split ? (1-k)*roll : 0.0,split ? 1-k : 0.0)
            sx=mix(split ? kx : 1.77radius,size,1-(1-k)^2)
            sy=mix(split ? ky : radius,size,1-(1-k)^2)
            ox=split ? 0.0 : flight*0.50sin(2.60r-0.78lane)
            oy=split ? 0.0 : flight*0.23cos(2.1r-0.76lane)
            x=mix(ox,4.03q+0.12cos(spin),spread)+sx*ax
            y=mix(oy,0.59sin(spin),spread)+sy*ay
            z=mix(split ? az : 2q,cos(spin)+0.12az,spread)
        end
        base=dye(ink,0.50+0.125p.X+0.11p.Z+0.055width*cos(3h))
        color=dye(prism,0.51+0.41sin(t+1.67r)+0.08cos(5h))
        spiral=dye(prism,0.5+0.38sin(lane-1.93r)+0.12sin(3t+0.5lane))
        color=mix(color,spiral,Float32(fan))
        blue=dye(blues,0.46+0.28layer+0.23sin(2t-4w))
        color=mix(color,blue,Float32(smooth(8.02,9.56,r)))
        val=0.5+0.4sin(0.94x-3.8w)+0.10cos(4h)
        color=mix(color,dye(prism,val),Float32(m))
        miniature=dye(blues,0.56+0.26sin(1.7s+2h)+0.16cos(t+h))
        color=mix(color,miniature,Float32(fleet))
        shine=exp(-12*(x-7.6*(w-3.60))^2)*m
        tint=0.86+(0.19+0.17*(1-fan))*tanh(z)+0.11sin(h+3t-2w)+0.36shine+0.14flight
        col=dark ? color*Float32(tint) : mix(Vec3f(1,1,1),color,Float32(tint))
        base=dark ? base*Float32(1+width*(-0.06+0.26tanh(Z))) : mix(Vec3f(1,1,1),base,Float32(1+width*(-0.11+0.22tanh(Z))))
        col=mix(base,col,Float32(smooth(2.67,4.90,r)))
        Point2f(x,y),Float32(z),RGBAf(clamp.(col,0,1)...,0.72)
    end
end
function compute!(f,points,depth,colors,cloud)
    Threads.@threads for i in eachindex(cloud)
        points[i],depth[i],colors[i]=f(cloud[i])
    end
end
function project(cloud,t,dark)
    pts=Vector{Point2f}(undef,length(cloud))
    colors=Vector{RGBAf}(undef,length(cloud))
    depth=Vector{Float32}(undef,length(cloud))
    compute!(lens(t,dark),pts,depth,colors,cloud)
    order=sortperm(depth)
    pts[order],colors[order],order
end

# Both scenes have the same camera. Only the axes and their margins fade.
function register(before,after,moment,i)
    return (;positions=(1-moment)*before.positions[i]+moment*after.positions[i])
end

function scene(dark,chart,n)
    if chart
        fig,ax=graph(dark)
    else
        bg=dark ? "#0d1117" : "#ffffff"
        fig=Figure(size=(W,H),backgroundcolor=bg,figure_padding=0)
        ax=Axis(fig[1,1];backgroundcolor=bg,limits=(-W/H,W/H,-1,1))
        hidespines!(ax)
        hidedecorations!(ax)
    end
    p=scatter!(ax,fill(Point2f(0),n); color=fill(RGBAf(0,0,0,1),n),markersize=chart ? 1.52 : 1.90)
    shader=Shader(Scatter=>Transition(elements=register))
    WgpuMakie.set_transitions!(fig,shader)
    fig,p
end

include("timeline.jl")

function renderer(cloud,dark)
    device=Desktop.device()
    pic=Desktop.Picture(device,2W,2H)
    drawing=Desktop.Figure(device,pic)
    descs=[Description(;transitions=true) for _ in 1:6]
    function send(fig,state)
        d=descs[state]
        bytes=copy(describe!(d,fig))
        Desktop.tell!(drawing,bytes,d.new_arrays;state)
    end
    art,p=scene(dark,false,length(cloud))
    chart,q=scene(dark,true,length(cloud))
    points=samples(dark)
    # Four plot figures. The scatter shader only controls marker positions.
    for i in 1:4
        send(intro(dark,i,points),i+2)
    end
    path=motion_path(cloud)
    function draw(frame)
        if frame<LIFT
            if frame<=DOTS
                a,b,v=3,4,clamp((frame-START)/(DOTS-START),0,1)
            elseif frame<PROJECTED
                a,b,v=4,5,clamp((frame-FLY)/(PROJECTED-FLY),0,1)
            else
                a,b,v=5,6,clamp((frame-CONNECT)/(LINE-CONNECT),0,1)
            end
            Desktop.draw_between!(drawing,pic,a,b,v,2)
        else
            s=path[frame-LIFT+1]
            t=artclock(s)
            exposure=smooth(OPEN,4.46,t)
            pts,cols,_=project(cloud,s,dark)
            if exposure<1
                q[1]=[Point2f(a*(XBOUND*H/W),b*ZBOUND) for (a,b) in pts]
                q.markersize=1.52+2.12*(1-smooth(OPEN,3.36,t))
                q.color=cols
                send(chart,1)
            end
            p[1]=pts
            p.markersize=1.90+1.10pulse(4.74,5.09,8.0,9.51,t)
            p.color=cols
            send(art,2)
            Desktop.draw_between!(drawing,pic,exposure==1 ? 2 : 1,2,exposure,2)
        end
        Desktop.pixels(pic)
    end
end

function batch()
    mkpath(DIR)
    @show Desktop.device()
    for dark in (true,false)
        name=dark ? "rewind-dark" : "rewind-light"
        draw=renderer(particles(),dark)
        open(joinpath(DIR,name*".raw"),"w+") do io
            record(io,draw)
        end
    end
end
abspath(PROGRAM_FILE)==(@__FILE__) && batch()
