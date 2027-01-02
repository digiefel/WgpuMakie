# Turn the results of scaling.jl into the data and pictures of the webpage: python3 build.py <folder for the results>
import sys, json, glob, os
from PIL import Image
src=sys.argv[1]; here=os.path.dirname(os.path.dirname(os.path.abspath(__file__))); rows=[]
for l in open(src+'/times.txt'):
    p,g,v,s,m,f,mb=[x.strip() for x in l.split('|')]
    if p=='warm up': continue
    v=float(v); rows.append(dict(plot=p,grows=g,value=int(v) if v==int(v) else v,setting=s,ms=float(m),fastest=float(f),mb=int(mb)))
open(here+'/data.json','w').write('[\n'+',\n'.join(json.dumps(r) for r in rows)+'\n]\n')
# One sheet for each plot, with a row for each value: w<number of the plot on the page>.webp the whole plot, c<number>.webp the close-ups.
import re
order=re.findall(r'plot: "([^"]*)", grows: "([^"]*)"',open(here+'/plots.js').read())
for i,(p,g) in enumerate(order):
    if not any((r['plot'],r['grows'])==(p,g) for r in rows): continue
    values=sorted({r['value'] for r in rows if (r['plot'],r['grows'])==(p,g)})
    for kind,(w,h) in (('whole',(504,286)),('close',(120*len({r['setting'] for r in rows if (r['plot'],r['grows'])==(p,g)}),90))):
        sheet=Image.new('RGB',(w,h*len(values)))
        for k,v in enumerate(values):
            one=Image.open(f"{src}/{kind}-{re.sub('[^A-Za-z0-9]+','-',f'{p}-{g}-{v}')}.png").convert('RGB')
            sheet.paste(one if one.size==(w,h) else one.resize((w,h),Image.LANCZOS),(0,h*k))
        sheet.save(f'{here}/{kind[0]}{i}.webp',**(dict(lossless=True) if kind=='close' else dict(quality=82)))
print(len(rows),'rows')
