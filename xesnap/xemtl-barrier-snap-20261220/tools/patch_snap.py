import struct,sys
src,dst=sys.argv[1:3]
d=bytearray(open(src,'rb').read())
magic,cpu,sub,ft,nc,sz,fl,rs=struct.unpack_from('<8I',d,0)
assert magic==0xfeedfacf
path=b'/Library/GPUBundles/xemtl/xesnap.dylib\0'
cs=(24+len(path)+7)//8*8
off=32+sz
assert d[off:off+cs]==bytes(cs), 'no room'
lc=struct.pack('<6I',0x80000018,cs,24,2,0x10000,0x10000)+path
d[off:off+len(lc)]=lc
struct.pack_into('<2I',d,16,nc+1,sz+cs)
open(dst,'wb').write(d)
