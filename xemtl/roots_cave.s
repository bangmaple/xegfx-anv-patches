# XeMTL v3 caves D/E: amortize nvmtl_roots_add's sweep of g_surf_roots (NSMapTable IOSurface -> weak NSHashTable of
# its textures). Stock: once the map holds more than 4096 IOSurfaces, EVERY texture-from-IOSurface creation sweeps the
# whole map (objectForKey + anyObject per entry) to drop entries whose textures all died; with more than 4096 live
# surfaces nothing can be dropped, so every call costs O(n) (surfroots: 47 us at 4000 live surfaces, 1210 us at 10000).
# Fixed: sweep when count > max(4096, 2 x count left by the previous sweep). Same pruning, O(1) amortized per add.
# The threshold lives at 0x2c1f00 (zero-fill slack at the end of __DATA, no other reference); every access is under
# g_po_mu, which nvmtl_roots_add holds from 0xb2f7 to 0xb6ca.
	.intel_syntax noprefix
	.text
	.set CAVE, 0x132da0
_start:
	.set G_THRESH, _start - CAVE + 0x2c1f00
	.set G_ROOTS,  _start - CAVE + 0x161cd0
	.set SEL_COUNT, _start - CAVE + 0x147ae0
	.set GOT_msgSend, _start - CAVE + 0x133500
# cave D (0x132da0) replaces "cmp rax,0x1001" at 0xb3df (the jb that follows keeps skipping the sweep): rax = map count.
caveD:
	mov rcx, qword ptr [rip+G_THRESH]
	cmp rcx, 0x1000
	jae 1f
	mov ecx, 0x1000
1:	inc rcx
	cmp rax, rcx
	ret
	.p2align 5
# cave E (0x132dc0) replaces "mov r14,[rbp-0x158]; mov r15,[rbp-0x150]" at 0xb6b5 (end of the sweep).
caveE:
	sub rsp, 8
	mov rdi, qword ptr [rip+G_ROOTS]
	mov rsi, qword ptr [rip+SEL_COUNT]
	call qword ptr [rip+GOT_msgSend]
	add rax, rax
	mov qword ptr [rip+G_THRESH], rax
	mov r14, qword ptr [rbp-0x158]
	mov r15, qword ptr [rbp-0x150]
	add rsp, 8
	ret
