# Three sentences that say what the plot shows. WgpuMakie writes the first one, and each one melts into the next.
const CAPTIONS = ["", "Three curves follow a point in space.", "Plot z against x, and the point draws one loop.", "Seen in 3D, the loop is a trefoil knot.", ""]
# When each change to the next caption starts, and when it is over, in seconds.
const CHANGES = [(0.3, 1.5), (4.0, 5.1), (8.7, 9.8), (12.0, 12.9)]

# A function that puts the caption of a time on a copy of a frame. The captions are drawn alone, white on black, so the brightness of a pixel is the share of the text in it.
function captioner(dark)
    device,ink=Desktop.device(),dark ? (0xe6,0xed,0xf3) : (0x1f,0x23,0x28)
    picture=Desktop.Picture(device,2W,2H)
    drawing=Desktop.Figure(device,picture)
    for (state,sentence) in enumerate(CAPTIONS)
        fig=Figure(size=(W,H),backgroundcolor=:black)
        text!(fig.scene,94,H-24;text=sentence,space=:pixel,align=(:left,:center),color=:white,fontsize=21,font=Makie.MathTeXEngine.texfont())
        WgpuMakie.set_transitions!(fig,Shader(Makie.Text=>state in (1,2,5) ? Shaders.Write : Shaders.Melt))
        description=Description(;transitions=true)
        bytes=copy(describe!(description,fig))
        Desktop.tell!(drawing,bytes,description.new_arrays;state)
    end
    return function (frame,seconds)
        CHANGES[1][1]<seconds<CHANGES[end][2] || return frame
        n=findlast(change->change[1]<seconds,CHANGES)
        from,to=CHANGES[n]
        Desktop.draw_between!(drawing,picture,n,n+1,clamp((seconds-from)/(to-from),0,1),2)
        text=reshape(reinterpret(UInt8,Desktop.pixels(picture)),4,2W,2H)
        frame=copy(frame)
        for y in 1:100,x in 1:2W,c in 1:3
            frame[c,x,y]=round(UInt8,mix(frame[c,x,y],ink[c],text[2,x,y]/255))
        end
        return frame
    end
end
