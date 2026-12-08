// Pyroxene x86 user mode: kernel GDT with ring-3 code/data
// and a TSS (ss0/esp0 for ring3->ring0 entry), plus the
// syscall gate. Syscalls use int $0x30 (vector 0x30 keeps
// the IDT at 64 entries; the int 0x80 convention would need
// 129). ABI: nr %eax, arg %ebx; 1=getticks -> %eax,
// 2=mark(n). mark increments cnt_a/cnt_b and prints the
// USER line once both are nonzero, proving ring-3 tasks
// reached the kernel through the gate. user_load copies
// the position-independent task loops into one pmm page
// that vm_task maps read-only+exec into each task's
// address space; ufault contains a ring-3 fault: print
// the ISOL line once, then park the task at ring 0 — the
// kernel and the other tasks keep running.

	.code32
	.section .text
	.global user_init, sys_init, user_load, ufault
	.global ucode, ucode_probe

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

user_load:			// task loops -> one pmm page
	pushl %edi
	pushl %esi
	call pmm_alloc
	movl %eax, ucode
	movl %eax, %edi
	movl $uloop, %esi
	movl $(uloop_end - uloop), %ecx
	rep movsb
	movl ucode, %eax
	addl $(uprobe - uloop), %eax
	movl %eax, ucode_probe
	popl %esi
	popl %edi
	ret

// Task loops, copied to the shared user code page:
// PC-relative only. %esi (seeded) is the mark selector
// (uloop) or the kernel address to probe (uprobe — the
// read must fault into ufault, proving isolation).
uloop:
	movl $1, %eax		// getticks
	int $0x30
	movl $2, %eax		// mark(%esi)
	movl %esi, %ebx
	int $0x30
	jmp uloop
uprobe:
	movl (%esi), %eax
	jmp uprobe
uloop_end:

ufault:				// ring-3 fault: contain it
	movl $1, %eax		// frame: [vec][err][eip][cs]
	xchgl %eax, isolf	// [eflags][esp][ss]
	testl %eax, %eax
	jnz 1f
	call con_lock		// IRQs are off (int gate)
	movl $i_ok, %esi
	call con_puts
	call con_unlock
1:
	movl $upark, %eax
	movl %eax, 8(%esp)	// eip: ring-0 park stub
	movl $0x08, 12(%esp)	// cs: kernel
	movl $0x202, 16(%esp)	// eflags: IF on (preemptible)
	addl $8, %esp		// drop [vector][error]
	iret			// same-CPL: esp/ss not popped

upark:				// dead task: ring-0 idle
	hlt
	jmp upark

sys_mark:			// %ebx: 0 -> cnt_a, else cnt_b
	orl $1, cpu_mask	// UP: CPU 0 marked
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
	movl $1, %eax		// claim the one-time print
	xchgl %eax, umsg
	testl %eax, %eax
	jnz 3f
	call con_lock		// IRQs are off (int gate)
	movl $u_ok, %esi
	call con_puts
	call con_unlock
3:
	ret

	.section .rodata
u_ok:	.asciz "PYROXENE USER OK\r\n"
i_ok:	.asciz "PYROXENE ISOL OK\r\n"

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
isolf:	.long 0
ucode:	.long 0
ucode_probe:
	.long 0

	.section .bss
	.global tss
	.balign 4
tss:	.skip 104
