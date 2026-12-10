// Pyroxene amd64 user mode: kernel GDT (frees the kernel
// from the boot sector's GDT), per-CPU 64-bit TSSes (RSP0
// for ring3->ring0 entry) and two syscall paths with one
// ABI (nr %rax, arg %rdi; 1=getticks -> %rax, 2=mark(n),
// 3=exit, 4=sleep(n), 5=send(dst, val %rsi) -> 0/1,
// 6=recv -> msg or 0, 7=putc(ch) -> 0 — 3-7 gate only:
// dying on the fast
// path would leave this CPU's GS swapped, and the rest
// keep the one dispatch rule "state-changing syscalls use
// the gate"; the fast path's dispatch falls through):
// the int $0x30 gate (CPU loads RSP0 from the TSS) and
// the syscall/sysret fast path — STAR picks kernel CS
// 0x08 and sysret CS/SS from base 0x10 (the GDT was laid
// out for this), LSTAR enters syscall_entry, SFMASK masks
// IF/DF, and swapgs reaches this CPU's percpu slot for
// the kernel rsp (syscall does not switch stacks). The
// demo loop uses BOTH: getticks via syscall, mark via the
// gate, so USER OK proves the two paths every boot. mark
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
	.global ucode, ucode_probe, ucode_exit, gdtr
	.global ucode_sleep, ucode_recv, ksend
	.global sys_fast_init, percpu

user_init:
	leaq tss(%rip), %rdi	// zero 4 TSSes (.bss is not
	xorl %eax, %eax		// zeroed at load)
	movl $52, %ecx
	rep stosq
	xorl %ecx, %ecx		// patch all 4 descriptors
1:
	call tss_desc
	incl %ecx
	cmpl $4, %ecx
	jb 1b
	lgdt gdtr(%rip)
	pushq $0x08		// reload CS from the new GDT
	leaq 2f(%rip), %rax
	pushq %rax
	lretq
2:
	movw $0x10, %ax
	movw %ax, %ds
	movw %ax, %es
	movw %ax, %ss
	movw $0x28, %ax		// BSP TSS; APs ltr their own
	ltr %ax
	ret

tss_desc:		// GDT TSS descriptor for CPU %ecx
	pushq %rcx	// (each CPU needs its own: ltr
	imulq $104, %rcx, %rax	// marks a descriptor busy)
	leaq tss(%rip), %rdx
	addq %rax, %rdx		// this CPU's TSS base
	movw $104, 102(%rdx)	// iomap base: none
	imulq $16, %rcx, %rax
	leaq gdt + 0x28(%rip), %rdi
	addq %rax, %rdi		// its 16-byte descriptor
	movw $103, (%rdi)	// limit
	movq %rdx, %rax
	movw %ax, 2(%rdi)	// base 15:0
	shrq $16, %rax
	movb %al, 4(%rdi)
	movb $0x89, 5(%rdi)	// available 64-bit TSS
	movb %ah, 7(%rdi)
	shrq $16, %rax
	movl %eax, 8(%rdi)	// base 63:32
	movl $0, 12(%rdi)
	popq %rcx
	ret

sys_init:
	movl $0x30, %ecx
	leaq sys_entry(%rip), %rax
	call idt_set
	movw $0xee00, idt + 0x30 * 16 + 4(%rip) // DPL3
	xorl %edi, %edi		// BSP fast path (CPU 0)
	jmp sys_fast_init

sys_fast_init:			// syscall/sysret MSRs for
	movl $0xc0000080, %ecx	// CPU %edi. EFER.SCE first.
	rdmsr
	orl $1, %eax
	wrmsr
	movl $0xc0000081, %ecx	// STAR: syscall CS 0x08,
	xorl %eax, %eax		// sysret CS/SS from 0x10
	movl $0x00100008, %edx	// (-> 0x23/0x1b at RPL3)
	wrmsr
	movl $0xc0000082, %ecx	// LSTAR: the entry point
	leaq syscall_entry(%rip), %rax
	movq %rax, %rdx
	shrq $32, %rdx
	wrmsr
	movl $0xc0000084, %ecx	// SFMASK: enter with IF, DF
	movl $0x600, %eax	// cleared
	xorl %edx, %edx
	wrmsr
	movl $0xc0000102, %ecx	// KERNEL_GS_BASE: this CPU's
	imulq $16, %rdi, %rax	// percpu slot for swapgs
	leaq percpu(%rip), %rdx
	addq %rdx, %rax
	movq %rax, %rdx
	shrq $32, %rdx
	wrmsr
	ret

syscall_entry:			// rcx=rip r11=rflags; still
	swapgs			// on the USER stack, IF off
	movq %rsp, %gs:8	// (SFMASK) until sysret
	movq %gs:0, %rsp	// this CPU's kernel rsp
	pushq %gs:8		// user rsp
	pushq %rcx		// user rip
	pushq %r11		// user rflags
	pushq %rbx		// same clobber contract as
	pushq %rdx		// the gate path
	pushq %rsi
	pushq %rdi
	pushq %r8
	pushq %r9
	pushq %r10
	cmpq $1, %rax
	jne 1f
	movl ticks(%rip), %eax	// getticks
	jmp 2f
1:
	cmpq $2, %rax
	jne 2f
	call sys_mark
2:
	popq %r10
	popq %r9
	popq %r8
	popq %rdi
	popq %rsi
	popq %rdx
	popq %rbx
	popq %r11
	popq %rcx
	popq %rsp		// back to the user stack
	swapgs
	sysretq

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
	jne 4f
	call sys_mark
	jmp 3f
4:
	cmpq $3, %rax
	jne 5f
	jmp udie		// exit: never returns
5:
	call sys_slow		// 4-7: the gate-only tail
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

sys_slow:	// the gate-only dispatch tail: 4 sleep,
	cmpq $4, %rax	// 5 send, 6 recv, 7 putc. IRQs are
	jne 6f		// off here (interrupt gate); each
	jmp sys_sleep	// handler returns for the frame pops.
6:
	cmpq $5, %rax
	jne 7f
	jmp send_do
7:
	cmpq $6, %rax
	jne 8f
	jmp sys_recv
8:
	cmpq $7, %rax
	jne 9f
	jmp sys_putc
9:
	ret			// unknown: nr rides back

sys_putc:	// putc(%dil) -> 0: one char under the
	call con_lock	// console lock — legal because the
	movb %dil, %bl	// gate runs IRQs-off (the con_lock
	call con_putc	// rule); the gate frame restores
	call con_unlock	// the con_* clobbers.
	xorl %eax, %eax
	ret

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
	movq ucode(%rip), %rax
	addq $(uexit - uloop), %rax
	movq %rax, ucode_exit(%rip)
	movq ucode(%rip), %rax
	addq $(usleep - uloop), %rax
	movq %rax, ucode_sleep(%rip)
	movq ucode(%rip), %rax
	addq $(urecv - uloop), %rax
	movq %rax, ucode_recv(%rip)
	popq %rsi
	popq %rdi
	ret

// Task loops, copied to the shared user code page:
// PC-relative only. %r12 (seeded) is the mark selector
// (uloop) or the kernel address to probe (uprobe — the
// read must fault into ufault, proving isolation).
uloop:
	movq $1, %rax		// getticks: the fast path
	syscall
	movq $2, %rax		// mark(%r12): the gate path
	movq %r12, %rdi
	int $0x30
	jmp uloop
uprobe:
	movq (%r12), %rax
	jmp uprobe
uexit:
	movq $2, %rax		// mark(%r12) once, then die
	movq %r12, %rdi		// voluntarily
	int $0x30
	movq $3, %rax		// exit: gate only (the fast
	int $0x30		// path can't die — swapgs)
	jmp uexit
usleep:
	movq $2, %rax		// mark(%r12) each wake,
	movq %r12, %rdi		// park 20 ticks between
	int $0x30
	movq $4, %rax		// sleep: gate only, like
	movq $20, %rdi		// every state changer
	int $0x30
	jmp usleep
urecv:
	movq $6, %rax		// recv: 0 = nothing yet
	int $0x30
	testq %rax, %rax
	jz urecv
	cmpq %r12, %rax		// the seeded magic?
	jne urecv
	movq $3, %rax		// got it: die voluntarily
	int $0x30
	jmp urecv
uloop_end:

ufault:				// ring-3 fault: contain it —
	movl $1, %eax		// the task dies here. IRQs
	xchgl %eax, isolf(%rip)	// are off (int gate).
	testl %eax, %eax
	jnz 1f
	call con_lock
	leaq i_ok(%rip), %rsi
	call con_puts
	call con_unlock
1:
	jmp udie

udie:				// the current task dies: slot
	movl $0xfee00020, %eax	// -> ZOMBIE (this CPU's LAPIC
	movq %rax, %rcx		// id picks the cur entry),
	movl (%rcx), %esi	// resume the picked frame
	shrl $24, %esi
	call sched_exit		// lock held until off this
	movq %rax, %rsp		// stack; the kstack is
	movl $0, slock(%rip)	// abandoned for the reaper
	jmp irq_resume		// (never freed by its rider)

sys_sleep:	// %rdi ticks: LAZY — store the wake tick
	movl $0xfee00020, %eax	// and the park-me flag; the
	movq %rax, %rcx		// task parks at its NEXT tick
	movl (%rcx), %ecx	// (only the tick path builds
	shrl $24, %ecx		// a switchable frame)
	leaq cur(%rip), %rax	// this CPU's current slot
	movl (%rax,%rcx,4), %ecx
	movl ticks(%rip), %eax
	addl %edi, %eax
	leaq twake(%rip), %rdx
	movl %eax, (%rdx,%rcx,4)
	leaq wantw(%rip), %rax
	movl $1, (%rax,%rcx,4)
	ret

send_do:	// %rdi slot 1-3, %rsi value -> %eax 0 ok
		// / 1 err. IRQs must be off; takes slock.
	call slot_lock
	movl $1, %eax
	cmpq $1, %rdi		// a user task slot?
	jb 2f
	cmpq $3, %rdi
	ja 2f
	leaq state(%rip), %rcx	// and a live one?
	movl (%rcx,%rdi,4), %ecx
	testl %ecx, %ecx	// FREE
	jz 2f
	cmpl $3, %ecx		// ZOMBIE
	je 2f
	leaq mfull(%rip), %rcx
	cmpl $0, (%rcx,%rdi,4)	// still undelivered: busy
	jne 2f
	leaq mbox(%rip), %rdx
	movq %rsi, (%rdx,%rdi,8)
	movl $1, (%rcx,%rdi,4)
	leaq twake(%rip), %rdx	// wake a parked receiver:
	movl $0, (%rdx,%rdi,4)	// its WAITING expires now
	xorl %eax, %eax
2:
	movl $0, slock(%rip)
	ret

ksend:		// %rdi slot, %rsi value -> %eax 0/1;
	cli	// BSP main thread (shell / ipc_check)
	call send_do
	sti
	ret

sys_recv:	// -> %rax message, or 0 = nothing yet
	movl $0xfee00020, %eax	// (the task parks at its
	movq %rax, %rcx		// next tick; only send
	movl (%rcx), %ecx	// wakes it)
	shrl $24, %ecx
	leaq cur(%rip), %rax	// this CPU's current slot
	movl (%rax,%rcx,4), %ecx
	call slot_lock		// IRQs are off (gate)
	leaq mfull(%rip), %rdx
	cmpl $0, (%rdx,%rcx,4)
	je 1f
	movl $0, (%rdx,%rcx,4)	// take the message
	leaq wantw(%rip), %rax
	movl $0, (%rax,%rcx,4)	// no stale park
	leaq mbox(%rip), %rax
	movq (%rax,%rcx,8), %rax
	jmp 2f
1:
	leaq wantw(%rip), %rax	// park at the next tick
	movl $1, (%rax,%rcx,4)
	leaq twake(%rip), %rax
	movl $-1, (%rax,%rcx,4)	// MAX: only send wakes
	xorl %eax, %eax
2:
	movl $0, slock(%rip)
	ret

sys_mark:		// %rdi: 0 -> cnt_a, 1 -> cnt_b,
			// else cnt_c
	movl $0xfee00020, %eax	// record this CPU in the MP
	movq %rax, %rcx		// mask (LAPIC id reg)
	movl (%rcx), %ecx
	shrl $24, %ecx
	lock btsl %ecx, cpu_mask(%rip)
	testq %rdi, %rdi
	jnz 1f
	lock incl cnt_a(%rip)
	jmp 2f
1:
	cmpq $1, %rdi
	jne 4f
	lock incl cnt_b(%rip)
	jmp 2f
4:
	lock incl cnt_c(%rip)	// the respawned task
2:
	cmpl $0, cnt_a(%rip)
	je 3f
	cmpl $0, cnt_b(%rip)
	je 3f
	movl $1, %eax		// claim the one-time print
	xchgl %eax, umsg(%rip)
	testl %eax, %eax
	jnz 3f
	call con_lock		// IRQs are off (int gate)
	leaq u_ok(%rip), %rsi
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
	.quad 0x00af9a000000ffff	// 0x08 kernel code 64
	.quad 0x00cf92000000ffff	// 0x10 kernel data
	.quad 0x00cff2000000ffff	// 0x18 user data (0x1b)
	.quad 0x00affa000000ffff	// 0x20 user code 64 (0x23)
	.skip 4 * 16		// 0x28/38/48/58: per-CPU TSS
				// descriptors (tss_desc)
gdtr:	.word 0x28 + 4 * 16 - 1
	.quad gdt
umsg:	.long 0
isolf:	.long 0
	.balign 8
ucode:	.quad 0
ucode_probe:
	.quad 0
ucode_exit:
	.quad 0
ucode_sleep:
	.quad 0
ucode_recv:
	.quad 0

	.section .data
	.balign 8		// per CPU: kernel rsp0 at 0,
percpu:	.quad 0, 0		// syscall scratch at 8
	.quad 0, 0
	.quad 0, 0
	.quad 0, 0

	.section .bss
	.global tss
	.balign 8
tss:	.skip 4 * 104		// one per CPU
