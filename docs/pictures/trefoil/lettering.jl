# A geometric monoline alphabet for the ribbon. The curves are centerlines,
# sampled by arc length so their density is independent of the pen speed.
function lettering(count)
    segments = Tuple{Point2d,Point2d}[]
    cuts=Dict{Int,Tuple{Bool,Bool}}()
    pos=0.0
    function poly(points...)
        for i in 1:(length(points)-1)
            a,b=points[i],points[i+1]
            push!(segments,(Point2d(a[1]+pos,a[2]),Point2d(b[1]+pos,b[2])))
        end
    end
    function arc(x,y,rx,ry,a,b)
        poly([(x+rx*cospi(t),y+ry*sinpi(t)) for t in range(a,b,length=100)]...)
    end
    # W
    poly((0,1.0),(0.22,0),(0.485,0.87),(0.75,0),(0.97,1.0))
    for i in 1:4
        cuts[i]=(i>1,i<4)
    end
    pos+=1.38
    # g
    arc(0,0.335,0.302,0.337,0,2)
    poly((0.3,0.675),(0.3,-0.05))
    arc(0,-0.05,0.3,0.29,0,-0.8)
    pos+=0.57
    # p
    poly((0,-0.34),(0,0.67))
    arc(0.309,0.335,0.31,0.338,1,-1)
    pos+=0.83
    # u
    poly((0,0.678),(0,0.263))
    arc(0.27,0.263,0.27,0.268,1,2)
    poly((0.54,0.26),(0.54,0.677))
    pos+=0.82
    # M
    poly((0,0),(0,0.995),(0.425,0.295),(0.85,0.995),(0.85,0))
    for i in 1:4
        cuts[length(segments)-4+i]=(i>1,i<4)
    end
    pos+=1.375
    # a
    arc(0,0.335,0.295,0.337,0,2)
    poly((0.295,0),(0.295,0.675))
    pos+=0.55
    # k
    poly((0,1.04),(0,0))
    poly((0,0.205),(0.49,0.68))
    poly((0.197,0.39),(0.525,-0.015))
    pos+=0.72
    # i
    poly((0,0),(0,0.68))
    arc(0,0.946,0.038,0.038,0,2)
    pos+=0.515
    # e
    arc(0,0.335,0.306,0.337,-0.225,-2)
    poly((0.360,0.335),(-0.299,0.335))
    width=pos+0.306
    lengths=cumsum([hypot((b-a)...) for (a,b) in segments])
    return map(1:count) do i
        dist=(i-0.5)*lengths[end]/count
        j=searchsortedfirst(lengths,dist)
        a,b=segments[j]
        dx,dy=(b-a)/hypot((b-a)...)
        x,y=b-(lengths[j]-dist)*Point2d(dx,dy)
        c,d=get(cuts,j,(false,false))
        u=(dist-lengths[j])/hypot((b-a)...)+1
        # Flat cuts where two strokes meet at a peak or valley.
        v=(1-u)*c+u*d
        k=4.11/width
        (k*(x-width/2),k*(y-0.35),v>0 ? -dy*(1-v)-v/dy : -dy,dx*(1-v))
    end
end
