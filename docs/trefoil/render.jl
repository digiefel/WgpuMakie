# # The animation at the top of the README
#
# The coordinates of a trefoil knot, as three curves over time, become samples, then a plot of z over x, then the knot itself. Its 24 strands leave
# one pair after the other and become small knots, then the rings of a tunnel. The name comes out of its far end, and unwinds into the three curves again.
#
#     story 0 to 3    `intro.jl`     four Makie figures; a shader in Julia moves the samples between them
#     story 3 to 4    `lens`         Julia computes each strand for each frame, and `lettering.jl` has the shape of the name
#     story 4 to 5    `unwind`       the strokes of the name become the curves
#     text            `captions.jl`  WgpuMakie writes and melts them
#     when            `timeline.jl`  how long each part takes
#     colors          `colors.jl`
#
# WgpuMakie draws each frame without a window. This writes both files in `docs/pictures`, for the dark and the light theme of GitHub. It needs FFmpeg with libwebp:
#
#     julia --project=examples --threads=auto docs/trefoil/render.jl
#
# The files are WebP, which GitHub shows like a GIF and which is much smaller.
using WgpuMakie, WebGPU
using WgpuMakie: Desktop, Description, describe!, Transition, Shader, Shaders
include("timeline.jl")
include("colors.jl")
include("lettering.jl")
const W,H = 760,320
const STRANDS,STEPS = 24,6000
const OPEN, KNOTS = 2.4, 1.84
const XBOUND, ZBOUND = 3.44, 1.90
const PICTURES = joinpath(@__DIR__, "..", "pictures")

function smooth(a,b,t)
    u=clamp((t-a)/(b-a),0,1)
    u*u*(3-2u)
end
pulse(a,b,c,d,t)=smooth(a,b,t)*(1-smooth(c,d,t))
turn(x,y,θ) = (cos(θ)*x-sin(θ)*y,sin(θ)*x+cos(θ)*y)

include("intro.jl")
include("captions.jl")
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
        (;t,h,q,m,X,Y,Z,dx,dy,dz,lx=ax,ly=ay,bx,by,wide=0.075q)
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
# ## The tunnel
#
# Each strand is a ring of the tunnel. Its *lane* says how near it is: the ring grows by the same factor with each step of the lane, and at `PASSED` all of it is
# outside of the frame. Then it comes from the far end once more, as one of the lines that fill the strokes of the name:
#
#     far end  ·  ○  ◯  ◯  passed ──▶ name, from the far end to its full size
const PASSED, LANES = 2.4, 5.1       # LANES is the way from the first strand to the last one
const ENTRY, FASTER = 7.52, 0.20     # from this moment on, the flight gets faster and faster
lane(q,r) = LANES*q-0.40+(r<ENTRY ? 1.92*(smooth(6.24,8.80,r)-0.5) : 1.125*(r-ENTRY)+FASTER*(r-ENTRY)^2)
# When a strand leaves the far end as a part of the name, which is after its ring has passed, and how long it takes to arrive.
returns(q) = 9.50+1.10*(0.5-q)
const ARRIVAL = 1.5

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
    flight=smooth(5.83,7.40,r)
    phase=0.52+1.34smooth(5.58,8.92,r)+0.87*(r-6.88)
    # The clock of the colors of the name.
    w=min(2.42+0.53*(r-10.56),3.83)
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
        near=min(lane(q,r),PASSED)
        radius=mix(0.236+q*0.154,0.395exp(near),flight)
        θ=mix(angle,phase+0.82near+0.44sin(2.51r+near),flight)
        fx,fy=turn(p.X,p.Y,θ)
        fx=1.77radius*fx+flight*0.50sin(2.60r-0.78near)
        fy=radius*fy+flight*0.23cos(2.1r-0.76near)
        # After its ring has passed, the strand is a part of the name.
        arrived=clamp((r-returns(q))/ARRIVAL,0,1)
        named=arrived>0
        if named
            away=(1-arrived)^3
            scale=exp(-4.5away)
            fx=scale*(p.lx+p.wide*p.bx)+away*0.50sin(2.60r+2.3)
            fy=scale*(p.ly+p.wide*p.by)+away*0.23cos(2.1r+2.2)
        end
        fz=named ? mix(-2.0,q,arrived) : mix(2q,0.7near,flight)
        x,y,z=mix(x,fx,fan),mix(y,fy,fan),mix(z,fz,fan)
        # Each filament traces one small trefoil. Alternating strands take
        # opposite sides of the spiral, with the largest loops nearest us.
        if fleet>0
            spin=2.57*(s-6.09)+1.32h+π*isodd(p.m)
            size=0.059+0.020cos(spin)
            # Interpolate camera angles and radii so shrinking strands keep
            # their three lobes while crossing the frame.
            split=s<6.60
            # The strands leave one pair after the other.
            delay=1-2abs(q)
            spread=split ? smooth(4.62+0.98delay,5.20+0.98delay,s) : 1-smooth(7.18+0.54*(0.5-q),8.28+0.57*(0.5-q),s)
            rot=mix(split ? yaw : θ,1.75*(s-6.15)+2.15q,spread)
            pitch=mix(split ? tilt : 0.0,0.65sin(spin),spread)
            ax,ay,az=camera(p,rot,pitch,split ? (1-spread)*roll : 0.0,split ? 1-spread : 0.0)
            sx=mix(split ? kx : 1.77radius,size,1-(1-spread)^2)
            sy=mix(split ? ky : radius,size,1-(1-spread)^2)
            ox=split ? 0.0 : flight*0.50sin(2.60r-0.78near)
            oy=split ? 0.0 : flight*0.23cos(2.1r-0.76near)
            x=mix(ox,4.03q+0.12cos(spin),spread)+sx*ax
            y=mix(oy,0.59sin(spin),spread)+sy*ay
            z=mix(split ? az : 2q,cos(spin)+0.12az,spread)
        end
        base=dye(ink,0.50+0.125p.X+0.11p.Z+0.055width*cos(3h))
        color=dye(prism,0.51+0.41sin(t+1.67r)+0.08cos(5h))
        spiral=dye(prism,0.5+0.38sin(near-1.93r)+0.12sin(3t+0.5near))
        color=blend(color,spiral,fan)
        named && (color=dye(prism,0.5+0.4sin(0.94p.lx-3.8w)+0.10cos(4h)))
        miniature=dye(blues,0.56+0.26sin(1.7s+2h)+0.16cos(t+h))
        color=blend(color,miniature,fleet)
        shine=named*exp(-12*(p.lx-7.6*(w-3.60))^2)
        tint=0.86+(0.19+0.17*(1-fan))*tanh(z)+0.11sin(h+3t-2w)+0.36shine+0.14flight*(1-arrived)
        col=dark ? color*Float32(tint) : mix(WHITE,color,Float32(tint))
        base=dark ? base*Float32(1+width*(-0.06+0.26tanh(Z))) : mix(WHITE,base,Float32(1+width*(-0.11+0.22tanh(Z))))
        col=blend(base,col,smooth(2.67,4.90,r))
        Point2f(x,y),Float32(z),RGBAf(shown(col)...,0.72)
    end
end

# The strokes of the name become the curves of the first figure, from left to right. Of the 24 strands that fill a stroke, 8 go to each curve. `place` gives the
# point of the picture for a point of the first figure.
const UNWIND = 0.35      # how much later the last letter starts
function unwind(share,dark,place)
    name=lens(POSES[end][2],dark)
    palette=traces(dark)
    function shot(p)
        point,depth,color=name(p)
        k=p.m÷8+1
        u=ease(share*(1+UNWIND)-UNWIND*p.t/2π)
        goal=place(Point2f(p.t,center(p.t)[k]))
        own=swatch(color.r,color.g,color.b)
        Point2f(mix(point[1],goal[1],u),mix(point[2],goal[2],u)),Float32(mix(depth,k,u)),RGBAf(shown(blend(own,palette[k],u))...,mix(0.72,1,u))
    end
end
function compute!(f,points,depth,colors,cloud)
    Threads.@threads for i in eachindex(cloud)
        points[i],depth[i],colors[i]=f(cloud[i])
    end
end
function project(f,cloud)
    pts=Vector{Point2f}(undef,length(cloud))
    colors=Vector{RGBAf}(undef,length(cloud))
    depth=Vector{Float32}(undef,length(cloud))
    compute!(f,pts,depth,colors,cloud)
    order=sortperm(depth)
    pts[order],colors[order]
end

# A figure with the axis of the x–z plot or of the three curves, and over it a scene for the strands, whose places are in units of the figure. `fade` gives the axis
# the opacity `share` of what it had.
function stage(dark,n;signals=false)
    fig,ax=graph(dark;signals)
    labels=signals ? coordinate_labels!(fig,tracecolors(dark)) : []
    over=Scene(fig.scene;camera=campixel!)
    p=scatter!(over,fill(Point2f(0),n);color=fill(RGBAf(0,0,0,1),n),markersize=1.9)
    names=(:xgridcolor,:ygridcolor,:leftspinecolor,:bottomspinecolor,:xtickcolor,:ytickcolor,:xticklabelcolor,:yticklabelcolor,:xlabelcolor,:ylabelcolor)
    colors=[[getproperty(ax,name) for name in names];[label.color for label in labels]]
    full=[Makie.to_color(color[]) for color in colors]
    function fade(share)
        for (color,own) in zip(colors,full)
            color[]=RGBAf(own.r,own.g,own.b,share*own.alpha)
        end
    end
    (;fig,ax,p,fade)
end

# The size of the markers with which the strands look like the line of the x–z plot before.
const AS_LINE = 4.27
const AS_CURVE = 4.0      # the same for the three curves
# A function that draws the animation at any moment of the story.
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
    # Four plot figures. The scatter shader only controls marker positions.
    points=samples(dark)
    for i in 1:4
        send(intro(dark,i,points),i)
    end
    flight,curves=stage(dark,length(cloud)),stage(dark,length(cloud);signals=true)
    plotted,whole=Rect2f(flight.ax.scene.viewport[]),Rect2f(0,0,W,H)
    limits,drawn=Rect2f(curves.ax.finallimits[]),Rect2f(curves.ax.scene.viewport[])
    place(point)=drawn.origin+drawn.widths.*(point-limits.origin)./limits.widths
    in_picture((a,b),low=whole.origin,size=whole.widths)=Point2f(low[1]+size[1]*(a*H/W+1)/2,low[2]+size[2]*(b+1)/2)
    from_picture((x,y))=Point2f((2x/W-1)*W/H,2y/H-1)
    function show(state,stage,f,size,low=whole.origin,widths=whole.widths)
        points,colors=project(f,cloud)
        stage.p[1]=[in_picture(point,low,widths) for point in points]
        stage.p.markersize=size
        stage.p.color=colors
        send(stage.fig,state)
        Desktop.draw_between!(drawing,pic,state,state,0,2)
    end
    Desktop.draw_between!(drawing,pic,1,2,0,2)
    start=copy(reinterpret(UInt8,Desktop.pixels(pic)))
    function draw(story)
        if story<3
            move=clamp(floor(Int,story),0,2)
            Desktop.draw_between!(drawing,pic,move+1,move+2,story-move,2)
        elseif story<4
            s=pose(story-3)
            t=artclock(s)
            # While the camera leaves the plot, the axis fades and the strands spread from it to the whole figure.
            left=smooth(OPEN,4.46,t)
            flight.fade(1-left)
            size=mix(mix(AS_LINE,1.52,smooth(OPEN,3.36,t)),1.90+1.10pulse(4.74,5.09,10.2,11.6,t),left)
            show(5,flight,lens(s,dark),size,mix(plotted.origin,whole.origin,left),mix(plotted.widths,whole.widths,left))
        else
            share=story-4
            curves.fade(smooth(0.45,1,share))
            show(6,curves,unwind(share,dark,from_picture∘place),mix(1.90,AS_CURVE,smooth(0.3,0.9,share)))
            # The strands pass over into the lines of the first figure.
            new=smooth(0.85,0.98,share)
            new>0 && return round.(UInt8,mix.(reinterpret(UInt8,Desktop.pixels(pic)),start,new))
        end
        reinterpret(UInt8,Desktop.pixels(pic))
    end
end

# Draw the frames at `times` and give them to FFmpeg, which writes `file`.
function film(file,dark,cloud,times,options)
    draw,caption=renderer(cloud,dark),captioner(dark)
    open(`ffmpeg -y -v error -f rawvideo -pixel_format rgba -s $(2W)x$(2H) -framerate $FPS -i - $options $file`,"w") do io
        for seconds in times
            frame=reshape(draw(story(seconds)),4,2W,2H)
            write(io,caption(frame,seconds))
        end
    end
end

# The quality is from 0 to 100. Above 25 these thin lines look the same, and the file grows.
# `libwebp` saves each frame whole. `libwebp_anim` skips pixels that change little from one frame to the next, so remains of a text that fades out would stay.
const WEBP = `-vf scale=$W:$H:flags=lanczos -c:v libwebp -quality 25 -compression_level 4 -loop 0`
function batch()
    cloud=particles()
    times=(0:round(Int,SECONDS*FPS)-1)./FPS
    for (name,dark) in ("dark"=>true,"light"=>false)
        film(joinpath(PICTURES,"hero-morph-$name.webp"),dark,cloud,times,WEBP)
    end
end
abspath(PROGRAM_FILE)==(@__FILE__) && batch()
