using WgpuMakie, Random; const M=WgpuMakie.Makie; using .M
r=Xoshiro(1); N=2000
dist(x,y,a,b)=(d=b.-a; t=clamp(((x-a[1])*d[1]+(y-a[2])*d[2])/max(sum(abs2,d),1e-12),0,1); hypot(x-a[1]-t*d[1],y-a[2]-t*d[2]))
function run(name, tilt, h1, h2; lw=3)
  fig=Figure(size=(1000,800)); s=Scene(fig.scene; viewport=Rect2i(0,0,1000,800), camera=campixel!)
  P=Point2f[]; T=NTuple{3,NTuple{2,Float64}}[]
  for k in 0:N-1; x=10+(k%100)*9.8+rand(r); y=(k÷100)*40+34.0+rand(r); a=(x-tilt*rand(r),y-h1*rand(r)-1); c=(x+tilt*rand(r),y-h2*rand(r)-1)
    q=Point2f.((a,(x,y),c)); append!(P,q); push!(P,Point2f(NaN)); push!(T,Tuple(Float64.(Tuple(t)) for t in q)); end
  lines!(s,P;color=:black,linewidth=lw); im=M.colorbuffer(fig;px_per_unit=1); im=permutedims(im)[:,end:-1:1]
  holes=0;bad=0; first=nothing; hw=lw/2-0.7
  for (a,b,c) in T; h=0
    for y in floor(Int,min(a[2],b[2],c[2])-1):ceil(Int,b[2]+1), x in floor(Int,min(a[1],b[1],c[1])-2):ceil(Int,max(a[1],b[1],c[1])+2)
      (1<=x<=1000&&1<=y<=800)||continue
      min(dist(x-.5,y-.5,a,b),dist(x-.5,y-.5,b,c))<hw && y-.5>max(a[2],c[2])+1 && Float64(M.red(im[x,y]))>.4 && (h+=1); end
    h>0 && (bad+=1; holes+=h; first===nothing && (first=(a,b,c))); end
  println(name," lw$lw: ",bad," of $N peaks, ",holes," pixels ",first); 
end
for lw in (3,6); run("tight",1,30,30;lw); run("very tight",0.2,30,30;lw); run("open",8,30,30;lw); run("vertical",0,30,30;lw); end
