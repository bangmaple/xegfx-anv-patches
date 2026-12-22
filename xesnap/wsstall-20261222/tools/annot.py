# annotate otool -tV x86_64 disasm: selector loads into registers via RIP-relative selrefs
import sys, re, subprocess
binp, dis = sys.argv[1], sys.argv[2]
data = open(binp, 'rb').read()
# methname: __TEXT vmaddr == file offset for this binary's __TEXT (fileoff 0)
sel = {}
for line in open(sys.argv[3]):
    m = re.match(r'([0-9a-f]{16})\s+0x([0-9a-f]+)', line)
    if m:
        tgt = int(m.group(2), 16) & 0xffffffff
        end = data.index(b'\0', tgt)
        sel[int(m.group(1), 16)] = data[tgt:end].decode('ascii', 'replace')
prev = None
lines = open(dis).read().split('\n')
for i, l in enumerate(lines):
    m = re.match(r'([0-9a-f]{16})\t(\S+)\t(.*)', l)
    out = l
    if m:
        mm = re.search(r'(-?0x[0-9a-f]+)\(%rip\)', m.group(3))
        if mm:
            # next instruction address
            nxt = None
            for j in range(i + 1, min(i + 4, len(lines))):
                n2 = re.match(r'([0-9a-f]{16})\t', lines[j])
                if n2: nxt = int(n2.group(1), 16); break
            if nxt is not None:
                a = nxt + int(mm.group(1), 16)
                if a in sel: out = l.split('##')[0].rstrip() + '\t## SEL ' + sel[a]
    print(out)
