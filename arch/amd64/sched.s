// Pyroxene amd64 scheduler: preemptive round robin over
// the PIT tick (switch path lives in irq.s). Three slots:
// 0 = main (kernel, captured by the first preempting tick),
// 1 and 2 = ring-3 demo tasks, each on a pmm_alloc'd user
// stack plus a kernel stack (TSS.RSP0 target; the switch
// path retargets RSP0 per task). A seeded kernel stack
// holds the exact frame the switch path restores:
// [15 GPRs][rip][cs][rflags][rsp][ss], user selectors,
// IF set. The tasks only mark their counters via syscalls
// (hlt would fault in ring 3).

	.code64
	.section .text
	.global sched_init, sched_start, sched_check

sched_init:
	pushq %rbp
	call pmm_alloc		// task A: user stack
	leaq 4096(%rax), %rbp
	call pmm_alloc		// task A: kernel stack
	addq $4096, %rax
	movq %rax, kstack + 8(%rip)
	movq %rbp, %rcx
	leaq task_a(%rip), %rdx
	call seed
	movq %rax, task_sp + 8(%rip)
	call pmm_alloc		// task B: user stack
	leaq 4096(%rax), %rbp
	call pmm_alloc		// task B: kernel stack
	addq $4096, %rax
	movq %rax, kstack + 16(%rip)
	movq %rbp, %rcx
	leaq task_b(%rip), %rdx
	call seed
	movq %rax, task_sp + 16(%rip)
	popq %rbp
	ret

seed:				// %rax ktop, %rdx entry,
	subq $40, %rax		// %rcx user rsp -> %rax sp
	movq %rdx, (%rax)	// rip
	movq $0x23, 8(%rax)	// cs: user code 64, RPL3
	movq $0x202, 16(%rax)	// rflags: IF set
	movq %rcx, 24(%rax)	// rsp: user stack
	movq $0x1b, 32(%rax)	// ss: user data, RPL3
	subq $120, %rax		// 15 GPRs (values unused)
	ret

sched_start:
	movl $1, sched_on(%rip)
	ret

task_a:				// ring 3
1:
	movq $1, %rax		// getticks
	int $0x30
	movq $2, %rax		// mark(0): cnt_a
	xorl %edi, %edi
	int $0x30
	jmp 1b

task_b:				// ring 3
1:
	movq $1, %rax		// getticks
	int $0x30
	movq $2, %rax		// mark(1): cnt_b
	movl $1, %edi
	int $0x30
	jmp 1b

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
	.global sched_on, cur, task_sp, kstack, cnt_a, cnt_b
	.balign 8
sched_on:
	.long 0
cur:	.long 0
task_sp:
	.quad 0, 0, 0
kstack:	.quad 0, 0, 0		// tops; slot 0 (ring 0) unused
cnt_a:	.long 0
cnt_b:	.long 0
