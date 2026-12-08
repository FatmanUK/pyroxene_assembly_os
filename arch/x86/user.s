// Pyroxene x86 user mode: kernel GDT with ring-3 code/data
// and a TSS (ss0/esp0 for ring3->ring0 entry), plus the
// syscall gate. Syscalls use int $0x30 (vector 0x30 keeps
// the IDT at 64 entries; the int 0x80 convention would need
// 129). ABI: nr %eax, arg %ebx; 1=getticks -> %eax,
// 2=mark(n). mark increments cnt_a/cnt_b and prints the
// USER line once both are nonzero, proving ring-3 tasks
// reached the kernel through the gate.

	.code32
	.section .text
	.global user_init, sys_init

user_init:
	movl $tss, %edi		// zero the TSS (.bss is not
	xorl %eax, %eax		// zeroed at load)
	movl $26, %ecx
	rep stosl
	movl $tss, %eax		// patch TSS descriptor base
	movw %ax, gdt + 0x28 + 2
	shrl $16, %eax
	movb %al, gdt + 0x28 + 4
	movb %ah, gdt + 0x28 + 7
	movw $0x10, tss + 8	// ss0
	movw $104, tss + 102	// iomap base: none
	lgdtl gdtr
	ljmpl $0x08, $1f	// reload CS from the new GDT
1:
	movw $0x10, %ax
	movw %ax, %ds
	movw %ax, %es
	movw %ax, %ss
	movw %ax, %fs
	movw %ax, %gs
	movw $0x28, %ax
	ltr %ax
	ret

sys_init:
	movl $0x30, %ecx
	movl $sys_entry, %eax
	call idt_set
	movw $0xee00, idt + 0x30 * 8 + 4 // reopen as DPL3
	ret

sys_entry:			// runs on the task's kernel
	pusha			// stack via TSS.esp0; IF off
	cmpl $1, %eax
	jne 1f
	movl ticks, %eax	// getticks
	movl %eax, 28(%esp)	// pusha eax slot = return
	jmp 3f
1:
	cmpl $2, %eax
	jne 3f
	call sys_mark
3:
	popa
	iret

sys_mark:			// %ebx: 0 -> cnt_a, else cnt_b
	cmpl $0, %ebx
	jne 1f
	incl cnt_a
	jmp 2f
1:
	incl cnt_b
2:
	cmpl $0, cnt_a
	je 3f
	cmpl $0, cnt_b
	je 3f
	cmpl $0, umsg
	jne 3f
	movl $1, umsg
	movl $u_ok, %esi
	call con_puts
3:
	ret

	.section .rodata
u_ok:	.asciz "PYROXENE USER OK\r\n"

	.section .data
	.balign 8
gdt:	.quad 0
	.quad 0x00cf9a000000ffff	// 0x08 kernel code
	.quad 0x00cf92000000ffff	// 0x10 kernel data
	.quad 0x00cffa000000ffff	// 0x18 user code (0x1b)
	.quad 0x00cff2000000ffff	// 0x20 user data (0x23)
	.word 103, 0			// 0x28 TSS: limit, base
	.byte 0, 0x89, 0x00, 0		// (base patched at init)
gdtr:	.word 6 * 8 - 1
	.long gdt
umsg:	.long 0

	.section .bss
	.global tss
	.balign 4
tss:	.skip 104
