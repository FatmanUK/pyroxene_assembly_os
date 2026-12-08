// Pyroxene amd64 scheduler: preemptive round robin over
// the LAPIC tick (switch path lives in irq.s). Four slots:
// 0 = main (kernel, captured by the first preempting tick),
// 1 and 2 = ring-3 demo tasks, 3 = the isolation probe —
// each in its OWN address space (vm_task) with a pmm'd
// user stack plus a kernel stack (TSS.RSP0 target; the
// switch path retargets RSP0 and CR3 per task). A seeded
// kernel stack holds the exact frame the switch path
// restores: [15 GPRs][rip][cs][rflags][rsp][ss], user
// selectors, IF set; %r12 carries the task's mark selector
// or probe address. The tasks advance only via syscalls.

	.code64
	.section .text
	.global sched_init, sched_start, sched_check

sched_init:
	pushq %rbx
	pushq %rbp
	pushq %r13
	leaq pml4(%rip), %rax	// slot 0: kernel tables
	movq %rax, task_root(%rip)
	movl $1, %ebx		// task A: mark(0)
	movq ucode(%rip), %rbp
	xorl %r13d, %r13d
	call mktask
	movl $2, %ebx		// task B: mark(1)
	movq ucode(%rip), %rbp
	movl $1, %r13d
	call mktask
	movl $3, %ebx		// task C: probe kernel data
	movq ucode_probe(%rip), %rbp
	leaq ticks(%rip), %r13
	call mktask
	popq %r13
	popq %rbp
	popq %rbx
	ret

mktask:			// %ebx slot, %rbp entry, %r13 r12
	pushq %r14	// seed: build one isolated task
	call pmm_alloc		// user stack page
	movq %rax, %r14
	movq %rax, %rdi
	call vm_task		// own tables -> %rax root
	leaq task_root(%rip), %rcx
	movq %rax, (%rcx,%rbx,8)
	call pmm_alloc		// kernel stack
	addq $4096, %rax
	leaq kstack(%rip), %rcx
	movq %rax, (%rcx,%rbx,8)
	leaq 4096(%r14), %rcx	// user rsp
	movq %rbp, %rdx		// entry
	call seed
	leaq task_sp(%rip), %rcx
	movq %rax, (%rcx,%rbx,8)
	popq %r14
	ret

seed:				// %rax ktop, %rdx entry,
	subq $40, %rax		// %rcx user rsp, %r13 r12
	movq %rdx, (%rax)	// rip
	movq $0x23, 8(%rax)	// cs: user code 64, RPL3
	movq $0x202, 16(%rax)	// rflags: IF set
	movq %rcx, 24(%rax)	// rsp: user stack
	movq $0x1b, 32(%rax)	// ss: user data, RPL3
	subq $120, %rax		// 15 GPRs
	movq %r13, 24(%rax)	// %r12: selector / probe
	ret

sched_start:
	movl $1, sched_on(%rip)
	ret

sched_check:			// 20 ticks, both tasks ran?
	movl ticks(%rip), %eax
	addl $20, %eax
1:
	hlt
	cmpl %eax, ticks(%rip)
	jb 1b
	cmpl $0, cnt_a(%rip)
	je 2f
	cmpl $0, cnt_b(%rip)
	je 2f
	leaq s_ok(%rip), %rsi
	call con_puts
2:
	ret

	.section .rodata
s_ok:	.asciz "PYROXENE SCHED OK\r\n"

	.section .data
	.global sched_on, cur, task_sp, kstack, task_root
	.global cnt_a, cnt_b
	.balign 8
sched_on:
	.long 0
cur:	.long 0
task_sp:
	.quad 0, 0, 0, 0
kstack:	.quad 0, 0, 0, 0	// tops; slot 0 (ring 0) unused
task_root:
	.quad 0, 0, 0, 0	// CR3 per slot
cnt_a:	.long 0
cnt_b:	.long 0
