using Random
using .Makie.LaTeXStrings: @L_str
center(t) = (2sin(2t)+sin(t),cos(t)-2cos(2t),-sin(3t))

function translate_samples(before,after,moment,i)
    a,b=before.positions[i],after.positions[i]
    f=moment-0.22f0*sinpi(moment)*a[1]
    group=floor((Float32(i)-1f0)/after.count)
    phase=0.6666667f0*group+0.38f0*f
    travel=after.arc*sinpi(f)
    dx=travel*(0.27f0*cospi(phase)+0.085f0*a[2])
    dy=travel*(0.31f0*sinpi(phase)-0.25f0*a[1]+0.12f0*sinpi(b[1]))
    pt=(1-f)*a+f*b
    return (;positions=pt+Vec3f(dx*(1-pt[1]^2),dy*(1-pt[2]^2),0))
end

function graph(dark;signals=false)
    bg=dark ? "#0d1117" : "#ffffff"
    ink=dark ? "#adb8c7" : "#434f61"
    fig=Figure(size=(W,H),backgroundcolor=bg,figure_padding=(8,20,5,12),fontsize=21,textcolor=ink)
    xt=signals ?
        (0:1.5:6,[L"0",L"1.5",L"3",L"4.5",L"6"]) :
        (-3:1.5:3,[L"-3",L"-1.5",L"0",L"1.5",L"3"])
    yt=signals ?
        (-3:1:3,[L"-3",L"-2",L"-1",L"0",L"1",L"2",L"3"]) :
        (-1.5:0.5:1.5,[L"-1.5",L"-1",L"-0.5",L"0",L"0.5",L"1",L"1.5"])
    box=signals ? (π-π*XBOUND/3,π+π*XBOUND/3,-2ZBOUND,2ZBOUND) : (-XBOUND,XBOUND,-ZBOUND,ZBOUND)
    ax=Axis(fig[1,1];backgroundcolor=bg,xticks=xt,yticks=yt,limits=box,
        xlabel=signals ? L"t" : L"x",ylabel=signals ? L"\mathrm{value}" : L"z",
        xlabelsize=23,ylabelsize=23,xlabelpadding=3,ylabelpadding=3,
        xticklabelsize=21,yticklabelsize=21,xticklabelalign=(:center,:center),xticklabelpad=16,yticklabelpad=5,
        xticklabelspace=19.0,yticklabelspace=44.0,
        xgridcolor=(ink,0.16),ygridcolor=(ink,0.16),xgridwidth=0.85,ygridwidth=0.85,
        leftspinecolor=(ink,0.60),bottomspinecolor=(ink,0.60),topspinevisible=false,rightspinevisible=false,
        xtickcolor=ink,ytickcolor=ink,xticksize=4,yticksize=4,spinewidth=0.9)
    fig,ax
end

traces(dark) = swatch.(dark ? ("52d8ec","ff9e59","ac89ff") : ("007fa5","d55611","7140c7"))
tracecolors(dark) = shown.(traces(dark))
# The names of the curves stand still in the corner while the axis changes.
function coordinate_labels!(fig,palette)
    row=GridLayout(fig[1,1];halign=:right,valign=:top,tellwidth=false,tellheight=false)
    labels=[Label(row[1,k],(L"x(t)",L"y(t)",L"z(t)")[k];color=RGBAf(palette[k]...,1),fontsize=22,tellheight=true) for k in 1:3]
    colgap!(row,18)
    labels
end

# One reproducible cloud shared by all scenes. Markers in the foreground
# stay brighter and larger during the flight so they can be followed.
function samples(dark; n=84)
    rng=Xoshiro(563)
    palette=tracecolors(dark)
    out=map(1:24*3*n) do i
        j,m=divrem(i-1,24)
        k=j%3+1
        t=2π*rand(rng)
        x,y,z=center(t)
        h=2π*m/24+3t+0.54sin(3t)
        dx,dy,dz=4cos(2t)+cos(t),4sin(2t)-sin(t),-3cos(3t)
        l=hypot(dx,dy)
        v,w=l/hypot(l,dz),dz/hypot(l,dz)
        normal=(-dy/l*cos(h)-dx/l*w*sin(h),dx/l*cos(h)-dy/l*w*sin(h),v*sin(h))
        radius=0.45randn(rng)
        offsets=ntuple(a->radius*normal[a]+0.105randn(rng),3)
        signal=(x,y,z)[k]
        wave=Point2f(t,signal)
        start=Point2f(t,signal+0.78tanh(1.65offsets[k]))
        phase=Point2f(x,z)
        finish=phase+Point2f(0.55tanh(1.42offsets[1]),0.55tanh(1.42offsets[3]))
        key=rand(rng)>0.937
        size=key ? 5.9 : 2.0+1.6rand(rng)
        color=RGBAf(palette[k]...,key ? 1 : 0.55+0.28rand(rng))
        (;wave,start,finish,phase,size,color,k)
    end
    sort!(out;by=p->(p.k,p.size))
end

function intro(dark,state,cloud)
    signals=state<=2
    palette=tracecolors(dark)
    fig,ax=graph(dark;signals)
    fine=range(0,2π,length=1001)
    amount=(0.,1.,1.,0.)[state]
    positions=signals ? [mix(p.wave,p.start,amount) for p in cloud] : [mix(p.phase,p.finish,amount) for p in cloud]
    scatter!(ax,positions;color=[p.color for p in cloud],markersize=[Float32(mix(1.6,p.size,amount)) for p in cloud])
    if state==1
        for k=1:3
            lines!(ax,[Point2f(t,center(t)[k]) for t in fine];linewidth=3.1,color=RGBAf(palette[k]...,1))
        end
    elseif state==4
        pts=[Point2f(center(t)[1],center(t)[3]) for t in fine]
        palette2=swatch.(dark ? ("6c49ff","4f8dff","2adedc","aff6ec") : ("3420af","274fe2","1484c7","049983"))
        colors=[RGBAf(shown(dye(palette2,0.50+0.125x+0.11z))...,1) for (x,z) in pts]
        lines!(ax,pts;linewidth=3.6,color=colors)
    end
    signals && coordinate_labels!(fig,palette)
    arc=state==3 ? 1f0 : 0f0
    shader=Shader(Makie.Text=>Shaders.Fade,Scatter=>Transition(elements=translate_samples,parameters=(;arc,count=Float32(length(cloud)÷3))))
    WgpuMakie.set_transitions!(fig,shader)
    fig
end
