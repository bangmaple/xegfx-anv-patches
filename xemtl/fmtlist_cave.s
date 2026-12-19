# XeMTL v3 caves B/C: give non-WindowServer processes the format list XeMTL already builds for WindowServer
# (nvmtl_vk_image_create_typed "v16 fmtlist"), but only for textures created by -[XeMTLDevice newTextureWithDescriptor:]
# whose Metal usage lacks MTLTextureUsagePixelFormatView (0x10): Metal then allows views of the same format or its
# sRGB pair only, which is exactly the list XeMTL builds. Marker: high dword of the shaderWrite stack argument = 'FMTL'.
	.intel_syntax noprefix
	.text
	.set CAVE, 0x132d40
	.set MAGIC, 0x4c544d46
_start:
	.set SELREF_usage, _start - CAVE + 0x147bc0
	.set GOT_msgSend,  _start - CAVE + 0x133500
# cave B (0x132d40), called from typed+0x4f1 instead of "test r12d,r12d; mov eax,[rbp-0x44]; je skip".
# Returns eax=[rbp-0x44] and ZF=1 if no list may be used (rbp = typed's frame).
caveB:
	mov eax, dword ptr [rbp-0x44]
	test r12d, r12d
	jnz Lb_ret
	cmp dword ptr [rbp+0x14], MAGIC
	jne Lb_skip
	test rsp, rsp
Lb_ret:
	ret
Lb_skip:
	cmp eax, eax
	ret
	.p2align 4
# cave C (0x132d60), called from newTextureWithDescriptor+0x725 instead of
# "mov eax,r13d; shr eax,1; mov [rbp-0x50],rax" (r13 = usage & ShaderWrite, rbx = descriptor, rbp = caller frame).
caveC:
	sub rsp, 8
	mov rdi, rbx
	mov rsi, qword ptr [rip+SELREF_usage]
	call qword ptr [rip+GOT_msgSend]
	mov ecx, r13d
	shr ecx, 1
	test al, 0x10
	jnz Lc_store
	movabs rdx, 0x4c544d4600000000
	or rcx, rdx
Lc_store:
	mov qword ptr [rbp-0x50], rcx
	add rsp, 8
	ret
