import xml.etree.ElementTree as E
def rows(f):
    seen={}; r=E.parse(f).getroot(); out=[]
    for e in r.iter():
        if 'id' in e.attrib: seen[e.attrib['id']]=e
    names=[m.text for m in r.iter('mnemonic')]
    for row in r.iter('row'):
        d={}
        for n,c in zip(names,row):
            c=seen[c.attrib['ref']] if 'ref' in c.attrib else c
            d[n]=(c.text if c.text and c.text.strip() else None, c.attrib.get('fmt'))
        out.append(d)
    return out
