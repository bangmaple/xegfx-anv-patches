# rowstat.py: per-image top band analysis. Usage: python3 -I rowstat.py file.png...
# Converts with sips to BMP, reports first row that is not uniform, band colour, and 32-row alignment.
import sys, struct, subprocess, os, tempfile
def load(p):
    t = tempfile.mktemp(suffix='.bmp')
    subprocess.run(['sips','-s','format','bmp',p,'--out',t],capture_output=True,check=True)
    d = open(t,'rb').read(); os.unlink(t)
    off = struct.unpack_from('<I',d,10)[0]; w,h = struct.unpack_from('<ii',d,18); bpp = struct.unpack_from('<H',d,28)[0]
    bpr = ((w*bpp//8)+3)&~3; flip = h>0; h=abs(h)
    def row(y):
        yy = (h-1-y) if flip else y
        return d[off+yy*bpr: off+yy*bpr+w*bpp//8]
    return w,h,bpp//8,row
for p in sys.argv[1:]:
    w,h,B,row = load(p)
    first = row(0); px0 = first[:B]
    band = 0
    for y in range(h):
        r = row(y)
        if r != px0*w: break
        band += 1
    print(f"{os.path.basename(p)} {w}x{h} band_rows={band} band_px={px0.hex()} band%32={band%32} band/2={band/2}")
