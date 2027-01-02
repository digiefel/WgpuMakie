import sys; sys.path.insert(0,'..'); from read import rows; from collections import Counter,defaultdict; from bisect import bisect_left as bl, bisect_right as br; from statistics import median
ns=lambda r,k:int(r[k][0])/1e6
H=rows('ca-client-presented-handler.xml'); P=rows('ca-client-present-request.xml'); W=rows('ca-client-buffer-wait-interval.xml'); G=rows('metal-gpu-intervals.xml'); S=rows('metal-application-command-buffer-submissions.xml')
at=[int(r['at-time'][0])/1e6/(125/3) for r in H]; ts=[ns(r,'timestamp') for r in H]; off=min(t-a for t,a in zip(ts,at)); show=[a+off for a in at]
PS=[(ns(r,'start'),ns(r,'start')+ns(r,'duration'),r['gpu-performance-state'][1]) for r in rows('gpu-performance-state-intervals.xml')]
iv=[(ns(r,'start'),ns(r,'start')+ns(r,'duration'),r['process'][1] or '?',r['cmdbuffer-id'][0],r['channel-name'][1]) for r in G]; iv.sort()
end=defaultdict(float); beg={}
for a,b,p,c,_ in iv: end[c]=max(end[c],b); beg[c]=min(beg.get(c,1e18),a)
def union(L):
    t=0;e=-1
    for a,b in sorted(L):
        if b>e: t+=b-max(a,e); e=b
    return t
def busy(a,b,f): return union([(max(x,a),min(y,b)) for x,y,p,_,_ in iv if x<b and y>a and f(p)])
def clock(a,b):
    d=Counter()
    for x,y,n in PS:
        if x<b and y>a: d[n]+=min(y,b)-max(x,a)
    return {n:round(100*v/(b-a)) for n,v in d.items()}
pid=lambda r:r['cmdbuffer-id'][0]; pend=[end.get(pid(r),0) for r in P]; print('present buffers with card times',sum(e>0 for e in pend),'of',len(P))
j='julia'; sb=defaultdict(list)
for r in S:
    if j in (r['process'][1] or ''): sb[ns(r,'start')].append(r['cmdbuffer-id'][0])
pt=[ns(r,'timestamp') for r in P]; wt=[(ns(r,'start'),ns(r,'start')+ns(r,'duration')) for r in W]
# A frame: its wait, what was handed in until the next wait, and the card's times of that.
subs=sorted((t,c) for t,v in sb.items() for c in v); F=[]
for i,(a,b) in enumerate(wt):
    n=wt[i+1][0] if i+1<len(wt) else b+5; cs=[(t,c) for t,c in subs[bl(subs,(b,'')):bl(subs,(n,''))] if c in beg]
    if cs: F.append([a,b,cs[-1][0],min(beg[c] for _,c in cs),max(end[c] for _,c in cs),None])
# Picture k+1 is the one that was handed over k-th: so at both ends of the recording. The frame's wait is the last one that ended before.
F=[f for f in F]; byget=[f[1] for f in F]; N=[]
for k,t in enumerate(pt[:-1]):
    i=br(byget,t)-1
    if i>=0 and t-F[i][1]<40 and k+1<len(show): N.append(F[i][:5]+[show[k+1]])
print('frames',len(N),'shown before the card ended',sum(f[5]<f[4]-1.2 for f in N)); F=N
print('end->shown',[round(x,2) for x in sorted(f[5]-f[4] for f in F)[::len(F)//10]]); print('got->shown',[round(x,2) for x in sorted(f[5]-f[1] for f in F)[::len(F)//10]])
rows_=[]
for p,f in zip(F,F[1:]):
    g=f[5]-p[5]
    if g<12: continue
    a,b=p[5],f[5]; z=p[1]
    print(f"{a/1000:.3f} s gap {g:.1f} | prev got 0 end {p[4]-z:.1f} show {p[5]-z:.1f} | ask {f[0]-z:.1f} got {f[1]-z:.1f} in {f[2]-z:.1f} begin {f[3]-z:.1f} end {f[4]-z:.1f} show {f[5]-z:.1f} | wait {f[1]-f[0]:.1f} | ours {busy(f[3],f[4],lambda q:j in q):.1f} | in the gap: server {busy(a,b,lambda q:'Window' in q):.1f} others {sorted({q for x,y,q,_,_ in iv if x<b and y>a and 'Window' not in q and j not in q})} clock {clock(a,b)}")
print('work by clock'); B=defaultdict(list)
for f in F:
    c=clock(f[3],f[4]); n=max(c,key=c.get) if c else 'none'; B[n].append(f[4]-f[3])
print({n:(len(v),round(median(v),2)) for n,v in B.items()}); 
U=[f for p,f in zip(F,F[1:]) if f[5]-p[5]<12]; print('on time: wait',median(f[1]-f[0] for f in U),'room',median(f[5]-f[4] for f in U))

from itertools import groupby
L=[(p,f) for p,f in zip(F,F[1:]) if f[5]-p[5]>=12]; why=defaultdict(list)
for p,f in L:
    w='thread handed in late' if f[2]-f[1]>6 else 'card needed longer than a refresh' if f[4]-f[3]>8.4 and f[1]-f[0]<9 else 'waited for texture' if f[1]-f[0]>9 else 'ready in time, shown later' if f[5]-f[4]>12 else 'else'
    why[w].append(round(f[5]/1000,2))
print({k:(len(v),v) for k,v in why.items()}); print('asked later than 3 ms after the one before was handed in',sum(f[0]-p[2]>3 for p,f in L))
U=[]
if U:
    c=Counter()
    for t in (0.995,5.975,10.965): 
        q=Counter()
        for r in U:
            a=ns(r,'start')/1000
            if a<=t+.03 and a+ns(r,'duration')/1000>t-.03: q[r['process'][1]]+=float(r['cpu-usage'][0])
        print(t,q.most_common(6))
    for t in (2.6,4.6,6.6,8.6,3.6,5.3):
        q=Counter()
        for r in U:
            a=ns(r,'start')/1000
            if a<=t+.02 and a+ns(r,'duration')/1000>t-.02: q[r['process'][1]]+=float(r['cpu-usage'][0])
        print(t,q.most_common(6))
