# XeMTL v3 cave A: getenv replacement used only for "XEMTL_ICD_LIB" in nvmtl_vk_initialize (5 sites).
# char *icd_getenv(const char *name): getenv(name) if set; else, if the main bundle id starts with a line of
# /Library/GPUBundles/xemtl/icd-perf-apps, the perf ICD path; else NULL (stock ICD). Caller still access()-checks it.
	.intel_syntax noprefix
	.text
	.set CAVE, 0x132ea0
_start:
	.set S_getenv,  _start - CAVE + 0xf5c24
	.set S_mainb,   _start - CAVE + 0xf5930
	.set S_ident,   _start - CAVE + 0xf592a
	.set S_cstr,    _start - CAVE + 0xf59a2
	.set S_fopen,   _start - CAVE + 0xf5c00
	.set S_fgets,   _start - CAVE + 0xf5bfa
	.set S_fclose,  _start - CAVE + 0xf5bee
	.set S_strlen,  _start - CAVE + 0xf5ea0
	.set S_strncmp, _start - CAVE + 0xf5ea6
	push rbp
	mov rbp, rsp
	push rbx
	push r12
	push r13
	push r14
	sub rsp, 0x210
	call S_getenv
	test rax, rax
	jnz Lout
	call S_mainb
	test rax, rax
	jz Lnull
	mov rdi, rax
	call S_ident
	test rax, rax
	jz Lnull
	mov rdi, rax
	lea rsi, [rbp-0x230]
	mov edx, 0x100
	mov ecx, 0x08000100
	call S_cstr
	test al, al
	jz Lnull
	lea rdi, [rip+Lconf]
	lea rsi, [rip+Lmode]
	call S_fopen
	test rax, rax
	jz Lnull
	mov rbx, rax
Lloop:
	lea rdi, [rbp-0x130]
	mov esi, 0x100
	mov rdx, rbx
	call S_fgets
	test rax, rax
	jz Lnomatch
	lea rdi, [rbp-0x130]
	call S_strlen
	mov r12, rax
Lstrip:
	test r12, r12
	jz Lloop
	cmp byte ptr [rbp+r12-0x131], 0x20
	ja Lstripped
	mov byte ptr [rbp+r12-0x131], 0
	dec r12
	jmp Lstrip
Lstripped:
	cmp byte ptr [rbp-0x130], 0x23
	je Lloop
	lea rdi, [rbp-0x230]
	lea rsi, [rbp-0x130]
	mov rdx, r12
	call S_strncmp
	test eax, eax
	jnz Lloop
	mov rdi, rbx
	call S_fclose
	lea rax, [rip+Lperf]
	jmp Lout
Lnomatch:
	mov rdi, rbx
	call S_fclose
Lnull:
	xor eax, eax
Lout:
	add rsp, 0x210
	pop r14
	pop r13
	pop r12
	pop rbx
	pop rbp
	ret
# strings live at 0x132cb0.. (written by the patcher; see STRINGS in patch_xemtl_v3.py)
	.set Lconf, _start - CAVE + 0x132cb0
	.set Lmode, _start - CAVE + 0x132cd8
	.set Lperf, _start - CAVE + 0x132ce0
