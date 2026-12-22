# Puts the viewer, the shaders and the two figures into page.html, and writes axes.html.
import gzip, base64, io
from PIL import Image
z = lambda f: base64.b64encode(gzip.compress(open(f, 'rb').read(), 9)).decode()
o = io.BytesIO(); Image.open('jl_0.png').convert('RGB').save(o, 'webp', quality=85, method=6)
page = open('page.html').read()
for name, text in {'PIC': base64.b64encode(o.getvalue()).decode(), 'GPUJS': open('gpu3.js').read().replace('export async', 'async'), 'FIG1': z('plot_1.bin'), 'FIG2': z('plot_2.bin'), 'TEXT1': z('text_1.bin'), 'TEXT2': z('text_2.bin'), 'WASM': z('viewer4.wasm')}.items():
    assert page.count(name) == 1, name
    page = page.replace(name, text)
open('axes.html', 'w').write(page)
w = open('viewer4.wasm', 'rb').read(); print(len(w), len(gzip.compress(w, 9)), len(page))
