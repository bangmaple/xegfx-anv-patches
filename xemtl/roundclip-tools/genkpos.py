# genkpos.py in.metal out.metal : keep Dawn MSL, add compute kernel `kpos` that runs the SAME vertex entry body and writes position to kout[g]
import re,sys
s=open(sys.argv[1],'rb').read().decode('latin1'); s=s[:s.rfind('}')+1]
i=s.index('\nvertex '); head,ent=s[:i],s[i+1:]
m=re.match(r'vertex (\w+) dawn_entry_point\((.*?)\) \{\n',ent,re.S); st,args=m.group(1),m.group(2); body=ent[m.end():]
pm=re.search(r'struct %s \{[^}]*?float4 (\w+) \[\[position\]\]'%st,head,re.S); pos=pm.group(1)
mm=re.match(r'uint (\w+) \[\[vertex_id\]\], uint (\w+) \[\[instance_id\]\]',args); vid,iid=mm.group(1),mm.group(2)
args=args.replace(mm.group(0),'device float4* kout [[buffer(8)]], constant uint2* ids [[buffer(9)]], uint g [[thread_position_in_grid]]')
assert 'kout' in args
body=re.sub(r'return (\w+);',lambda m:'kout[g] = %s.%s; return;'%(m.group(1),pos),body)
body='  uint %s = ids[g].x; uint %s = ids[g].y;\n'%(vid,iid)+body
open(sys.argv[2],'w',newline='').write(head+'\nkernel void kpos('+args+') {\n'+body)
