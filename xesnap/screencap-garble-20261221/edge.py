# edge.py: zero-alpha pixel profile around the band edge, and zero-alpha pixels anywhere else.
import sys, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from rowstat import load
for p in sys.argv[1:]:
    w,h,B,row = load(p)
    z=[]
    for y in range(h):
        r=row(y); z.append(sum(1 for x in range(3,len(r),B*8) if r[x]==0))  # sample every 8th px alpha
    band=next((y for y in range(h) if z[y]<w//8),h)
    after=[(y,z[y]) for y in range(band,min(h,band+40)) if z[y]>0]
    other=[y for y in range(band+40,h) if z[y]>0]
    print(os.path.basename(p),'band',band,'partial rows after edge',after[:12],'other zero rows',len(other), other[:5])
