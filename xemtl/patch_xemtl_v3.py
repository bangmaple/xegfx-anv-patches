#!/usr/bin/env python3 -I
"""XeMTL v3 binary patches (base: installed XeMTLDriver 4acde32e). gpu-shader-20261219/v3. Two independent features:

--icd      Per-app Vulkan ICD. nvmtl_vk_initialize reads getenv("XEMTL_ICD_LIB") at 5 sites (0xc663c 0xc66c3 0xc682e
           0xc6878 0xc6bc0); each site then access(path, R_OK)-checks the result and falls back to the stock
           /Library/GPUBundles/xemtl/libvulkan_intel.dylib. The 5 calls go to cave A (0x132ea0, icd_cave.s):
           getenv(name) if set (env still wins); else, if CFBundleGetIdentifier(CFBundleGetMainBundle()) starts with a
           non-empty, non-'#' line of /Library/GPUBundles/xemtl/icd-perf-apps, it returns
           /Library/GPUBundles/xemtl/libvulkan_intel_perf.dylib; else NULL (stock ICD). Strings at 0x132cb0.
--fmtlist  VkImageFormatListCreateInfo for private textures in every process. nvmtl_vk_image_create_typed already builds
           a format list ({fmt, sRGB pair} for RGBA8/BGRA8, {RGBA16F}; 2D, 1 layer, no A8 swizzle) but only in
           WindowServer (static ws_fl). Without it ANV must assume every compatible view format (MUTABLE_FORMAT, no
           list) and limits fast clears to 0/0/0/0 (Gfx12.x stores one clear colour per view format).
           Cave C (0x132d60) at newTextureWithDescriptor+0x725 (0x6a65): stores the same shaderWrite argument and, when
           desc.usage lacks MTLTextureUsagePixelFormatView (0x10), 'FMTL' in its unused high dword (typed reads only the
           low dword, cmpl at 0x79b8). Cave B (0x132d40) at typed+0x4f1 (0x7c31): list allowed if ws_fl (unchanged
           WindowServer behaviour) or that marker. Without PixelFormatView Metal allows only same-format/sRGB-pair views,
           which is exactly XeMTL's list. Other typed callers (heaps, IOSurfaces, internal) never carry the marker.
           --test-conf=PATH (tests only, never installed): read the allowlist from PATH instead (<= 39 chars).
--roots    Amortized sweep in nvmtl_roots_add (roots_cave.s). Stock: with more than 4096 IOSurfaces in g_surf_roots every
           new IOSurface texture sweeps the whole map (O(n): 47 us per texture at 4000 live surfaces, 1210 us at
           10000; Chrome's GPU main thread spent ~40 % of its busy time there in MotionMark Images). Cave D (0x132da0)
           at 0xb3df: sweep only when count > max(4096, 2 x count after the previous sweep); cave E (0x132dc0) at
           0xb6b5 records that count. Threshold at 0x2c1f00 (zero-fill __DATA slack), only touched under g_po_mu.
usage: patch_xemtl_v3.py [--icd] [--fmtlist] [--roots] [--test-conf=PATH] IN OUT   (then codesign -f -s - OUT) | --check FILE
"""
import hashlib, struct, subprocess, sys, os

BASE_SHA = "4acde32e"
HERE = os.path.dirname(os.path.abspath(__file__))
ICD_SITES = {0xC663C: "e8e3f50200", 0xC66C3: "e85cf50200", 0xC682E: "e8f1f30200", 0xC6878: "e8a7f30200", 0xC6BC0: "e85ff00200"}
GETENV_STUB, CAVE_A, CAVE_A_END = 0xF5C24, 0x132EA0, 0x133000
STR_CONF, STR_MODE, STR_PERF, STR_END = 0x132CB0, 0x132CD8, 0x132CE0, 0x132D20
STRINGS = {STR_CONF: b"/Library/GPUBundles/xemtl/icd-perf-apps\0", STR_MODE: b"r\0",
           STR_PERF: b"/Library/GPUBundles/xemtl/libvulkan_intel_perf.dylib\0"}
SITE_C, SITE_C_ORIG = 0x6A65, "4489e8d1e8488945b0"          # mov eax,r13d; shr eax,1; mov [rbp-0x50],rax
SITE_B, SITE_B_ORIG = 0x7C31, "4585e48b45bc0f84e1000000"    # test r12d,r12d; mov eax,[rbp-0x44]; je 0x7d1e
CAVE_B, CAVE_C, CAVE_BC_END = 0x132D40, 0x132D60, 0x132DC0
SKIP_B = 0x7D1E
SITE_D, SITE_D_ORIG, SKIP_D = 0xB3DF, "483d011000000f82d8020000", 0xB6C3   # cmp rax,0x1001; jb 0xb6c3
SITE_E, SITE_E_ORIG = 0xB6B5, "4c8bb5a8feffff4c8bbdb0feffff"            # mov r14,[rbp-0x158]; mov r15,[rbp-0x150]
CAVE_D, CAVE_E, CAVE_DE_END = 0x132DA0, 0x132DC0, 0x132E00
G_THRESH, G_ROOTS, SEL_COUNT = 0x2C1F00, 0x161CD0, 0x147AE0
SELREF_USAGE, GOT_MSGSEND = 0x147BC0, 0x133500
ANCHORS = [  # facts the patch relies on
    (GETENV_STUB, "ff25e6db0300"),                 # getenv stub: jmp [0x133810]
    (0xC6641, "4885c0"),                           # test rax,rax after each getenv (5 sites, same shape)
    (0x6A6E, "488b35f3101400"),                    # after site C: mov rsi,[selref width] (everything reloaded)
    (0x6B2D, "ff7580"), (0x6B30, "ff75b0"),        # push [rbp-0x80] textureType; push [rbp-0x50] -> typed 0x10(%rbp)
    (0x79B8, "837d1000"),                          # typed: the only read of 0x10(%rbp) is this 32-bit cmpl
    (0x7C3D, "85c00f85d9000000"),                  # typed: test eax,eax; jne 0x7d1e after site B
    (0x7C24, "7460"),                              # ws_fl: strcmp(progname,"WindowServer") == 0 -> enable path
    (0x9F7CF, "83c908"),                           # nvmtl_vk_image_mutable: flags |= MUTABLE_FORMAT
]


def asm(src):
    o = os.path.join(HERE, os.path.splitext(os.path.basename(src))[0] + ".o")
    subprocess.check_call(["clang", "-c", "-arch", "x86_64", os.path.join(HERE, src), "-o", o])
    # raw __text bytes of a single-section object (otool -t hex dump)
    t = subprocess.check_output(["otool", "-X", "-t", o]).decode().split("\n")
    b = bytearray()
    for line in t:
        f = line.split()
        if len(f) >= 2:
            assert int(f[0], 16) == len(b)
            b += bytes.fromhex("".join(f[1:]))
    assert len(b) > 32
    return bytes(b)


def put(d, at, data, end):
    assert at + len(data) <= end, hex(at)
    assert d[at:at + len(data)] == b"\0" * len(data), "cave not empty at %x" % at
    d[at:at + len(data)] = data


def rel32(src_next, dst):
    return struct.pack("<i", dst - src_next)


def patch(d, icd, fmtlist, roots=False):
    if icd:
        cave = asm("icd_cave.s")
        put(d, CAVE_A, cave, CAVE_A_END)
        for s, (a, v) in zip(STRINGS, STRINGS.items()):
            put(d, a, v, STR_END)
        for a, orig in ICD_SITES.items():
            assert d[a:a + 5].hex() == orig, hex(a)
            assert a + 5 + struct.unpack("<i", d[a + 1:a + 5])[0] == GETENV_STUB
            d[a:a + 5] = b"\xe8" + rel32(a + 5, CAVE_A)
    if fmtlist:
        cave = bytearray(asm("fmtlist_cave.s"))
        # two RIP-relative operands of cave C left as relocations by the assembler (otool -r): fill them
        for off, tgt in ((0x2A, SELREF_USAGE), (0x30, GOT_MSGSEND)):
            assert cave[off:off + 4] == b"\0\0\0\0"
            cave[off:off + 4] = rel32(CAVE_B + off + 4, tgt)
        assert len(cave) <= CAVE_BC_END - CAVE_B and cave[0x20:0x24].hex() == "4883ec08"
        put(d, CAVE_B, bytes(cave), CAVE_BC_END)
        assert d[SITE_C:SITE_C + 9].hex() == SITE_C_ORIG and d[SITE_B:SITE_B + 12].hex() == SITE_B_ORIG
        d[SITE_C:SITE_C + 9] = b"\xe8" + rel32(SITE_C + 5, CAVE_C) + b"\x90" * 4
        d[SITE_B:SITE_B + 12] = b"\xe8" + rel32(SITE_B + 5, CAVE_B) + b"\x0f\x84" + rel32(SITE_B + 11, SKIP_B) + b"\x90"


def patch_roots(d):
    cave = bytearray(asm("roots_cave.s"))
    for off, tgt in ((0x03, G_THRESH), (0x27, G_ROOTS), (0x2E, SEL_COUNT), (0x34, GOT_MSGSEND), (0x3E, G_THRESH)):
        assert cave[off:off + 4] == b"\0\0\0\0", hex(off)
        cave[off:off + 4] = rel32(CAVE_D + off + 4, tgt)
    assert cave[0x20:0x24].hex() == "4883ec08" and len(cave) <= CAVE_DE_END - CAVE_D
    put(d, CAVE_D, bytes(cave), CAVE_DE_END)
    assert d[SITE_D:SITE_D + 12].hex() == SITE_D_ORIG and d[SITE_E:SITE_E + 14].hex() == SITE_E_ORIG
    d[SITE_D:SITE_D + 12] = b"\xe8" + rel32(SITE_D + 5, CAVE_D) + b"\x0f\x82" + rel32(SITE_D + 11, SKIP_D) + b"\x90"
    d[SITE_E:SITE_E + 14] = b"\xe8" + rel32(SITE_E + 5, CAVE_E) + b"\x90" * 9


def check(d):
    icd = d[CAVE_A:CAVE_A + 4] != b"\0\0\0\0"
    fl = d[CAVE_B:CAVE_B + 4] != b"\0\0\0\0"
    rt = d[CAVE_D:CAVE_D + 4] != b"\0\0\0\0"
    print("icd per-app:", "patched" if icd else "stock", "| fmtlist:", "patched" if fl else "stock", "| roots:", "patched" if rt else "stock")
    for a in ICD_SITES:
        tgt = a + 5 + struct.unpack("<i", d[a + 1:a + 5])[0]
        print("  site %x -> %x" % (a, tgt))


def main():
    if sys.argv[1] == "--check":
        check(bytearray(open(sys.argv[2], "rb").read())); return
    icd = "--icd" in sys.argv; fl = "--fmtlist" in sys.argv; rts = "--roots" in sys.argv
    tc = [a.split("=", 1)[1] for a in sys.argv if a.startswith("--test-conf=")]
    if tc:
        assert len(tc[0]) < STR_MODE - STR_CONF
        STRINGS[STR_CONF] = tc[0].encode() + b"\0"
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    d = bytearray(open(args[0], "rb").read())
    assert hashlib.sha256(d).hexdigest().startswith(BASE_SHA), "base is not XeMTLDriver " + BASE_SHA
    for a, h in ANCHORS:
        assert d[a:a + len(h) // 2].hex() == h, "anchor %x: %s" % (a, d[a:a + len(h) // 2].hex())
    assert icd or fl or rts
    patch(d, icd, fl)
    if rts:
        patch_roots(d)
    open(args[1], "wb").write(d)


main()
