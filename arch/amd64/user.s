// Pyroxene amd64 user mode: kernel GDT (frees the kernel
// from the boot sector's GDT) with ring-3 code/data laid
// out for a future syscall/sysret STAR, plus a 64-bit TSS
// (RSP0 for ring3->ring0 entry) and the syscall gate.
// Syscalls use int $0x30 for now, uniform with x86 (the
// CPU loads RSP0 from the TSS; no swapgs dance). ABI: nr
// %rax, arg %rdi; 1=getticks -> %rax, 2=mark(n). mark
// increments cnt_a/cnt_b and prints the USER line once
// both are nonzero. user_load copies the position-
// independent task loops into one pmm page that vm_task
// maps read-only+exec into each task's address space;
// ufault contains a ring-3 fault: print the ISOL line
// once, then park the task at ring 0 — the kernel and the
// other tasks keep running.

	.code64
	.section .text
	.global user_init, sys_init, user_load, ufault
	.global ucode, ucode_probe

user_init:
	leaq tss(%rip), %rdi	// zero the TSS (.bss is not
	xorl %eax, %eax		// zeroed at load)
	movl $13, %ecx
	rep stosq
	movw $104, tss + 102(%rip)	// iomap base: none
	leaq tss(%rip), %rax	// patch TSS descriptor base
	movw %ax, gdt + 0x28 + 2(%rip)
	shrq $16, %rax
	movb %al, gdt + 0x28 + 4(%rip)
	movb %ah, gdt + 0x28 + 7(%rip)
	shrq $16, %rax
	movl %eax, gdt + 0x28 + 8(%rip)
	lgdt gdtr(%rip)
	pushq $0x08		// reload CS from the new GDT
	leaq 1f(%rip), %rax
	pushq %rax
	lretq
1:
	movw $0x10, %ax
	movw %ax, %ds
	movw %ax, %es
	movw %ax, %ss
	movw $0x28, %ax
	ltr %ax
	ret

sys_init:
	movl $0x30, %ecx
	leaq sys_entry(%rip), %rax
	call idt_set
	movw $0xee00, idt + 0x30 * 16 + 4(%rip) // DPL3
	ret

sys_entry:			// runs on the task's kernel
	pushq %rbx		// stack via TSS.RSP0; IF off
	pushq %rcx
	pushq %rdx
	pushq %rsi
	pushq %rdi
	pushq %r8
	pushq %r9
	pushq %r10
	pushq %r11
	cmpq $1, %rax
	jne 1f
	movl ticks(%rip), %eax	// getticks
	jmp 3f
1:
	cmpq $2, %rax
	jne 3f
	call sys_mark
3:
	popq %r11
	popq %r10
	popq %r9
	popq %r8
	popq %rdi
	popq %rsi
	popq %rdx
	popq %rcx
	popq %rbx
	iretq

user_load:			// task loops -> one pmm page
	pushq %rdi
	pushq %rsi
	call pmm_alloc
	movq %rax, ucode(%rip)
	movq %rax, %rdi
	leaq uloop(%rip), %rsi
	movl $(uloop_end - uloop), %ecx
	rep movsb
	movq ucode(%rip), %rax
	addq $(uprobe - uloop), %rax
	movq %rax, ucode_probe(%rip)
	popq %rsi
	popq %rdi
	ret

// Task loops, copied to the shared user code page:
// PC-relative only. %r12 (seeded) is the mark selector
// (uloop) or the kernel address to probe (uprobe — the
// read must fault into ufault, proving isolation).
uloop:
	movq $1, %rax		// getticks
	int $0x30
	movq $2, %rax		// mark(%r12)
	movq %r12, %rdi
	int $0x30
	jmp uloop
uprobe:
	movq (%r12), %rax
	jmp uprobe
uloop_end:

ufault:				// ring-3 fault: contain it
	cmpl $0, isolf(%rip)	// frame: [vec][err][rip][cs]
	jne 1f			// [rflags][rsp][ss]
	movl $1, isolf(%rip)
	leaq i_ok(%rip), %rsi
	call con_puts
1:
	leaq upark(%rip), %rax
	movq %rax, 16(%rsp)	// rip: ring-0 park stub
	movq $0x08, 24(%rsp)	// cs: kernel
	movq $0x202, 32(%rsp)	// rflags: IF on (preemptible)
	leaq 16(%rsp), %rax	// rsp: reuse this kstack
	movq %rax, 40(%rsp)
	movq $0x10, 48(%rsp)	// ss: kernel
	addq $16, %rsp		// drop [vector][error]
	iretq

upark:				// dead task: ring-0 idle
	hlt
	jmp upark

sys_mark:			// %rdi: 0 -> cnt_a, else cnt_b
	testq %rdi, %rdi
	jnz 1f
	incl cnt_a(%rip)
	jmp 2f
1:
	incl cnt_b(%rip)
2:
	cmpl $0, cnt_a(%rip)
	je 3f
	cmpl $0, cnt_b(%rip)
	je 3f
	cmpl $0, umsg(%rip)
	jne 3f
	movl $1, umsg(%rip)
	leaq u_ok(%rip), %rsi
	call con_puts
3:
	ret

	.section .rodata
u_ok:	.asciz "PYROXENE USER OK\r\n"
i_ok:	.asciz "PYROXENE ISOL OK\r\n"

	.section .data
	.balign 8
gdt:	.quad 0
	.quad 0x00af9a000000ffff	// 0x08 kernel code 64
	.quad 0x00cf92000000ffff	// 0x10 kernel data
	.quad 0x00cff2000000ffff	// 0x18 user data (0x1b)
	.quad 0x00affa000000ffff	// 0x20 user code 64 (0x23)
	.word 103, 0			// 0x28 TSS: limit, base
	.byte 0, 0x89, 0x00, 0		// (base patched at init)
	.long 0, 0
gdtr:	.word 7 * 8 - 1
	.quad gdt
umsg:	.long 0
isolf:	.long 0
	.balign 8
ucode:	.quad 0
ucode_probe:
	.quad 0

	.section .bss
	.global tss
	.balign 8
tss:	.skip 104
