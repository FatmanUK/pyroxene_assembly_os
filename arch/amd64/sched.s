// Pyroxene amd64 scheduler: preemptive round robin over
// the PIT tick (switch path lives in irq.s). Three slots:
// 0 = main (captured by the first preempting tick),
// 1 and 2 = demo tasks on pmm_alloc'd stacks. A seeded
// stack holds the exact frame the switch path restores:
// [15 GPRs][rip][cs][rflags][rsp][ss], IF set, ss null
// (legal for CPL0 iretq in long mode).

	.code64
	.section .text
	.global sched_init, sched_start, sched_check

sched_init:
	pushq %rbp
	call pmm_alloc
	addq $4096, %rax	// stack top
	leaq task_a(%rip), %rdx
	call seed
	movq %rax, task_sp + 8(%rip)
	call pmm_alloc
	addq $4096, %rax
	leaq task_b(%rip), %rdx
	call seed
	movq %rax, task_sp + 16(%rip)
	popq %rbp
	ret

seed:				// %rax top, %rdx entry -> sp
	movq %rax, %rcx		// iretq's rsp field
	subq $40, %rax
	movq %rdx, (%rax)	// rip
	movq $0x18, 8(%rax)	// cs: 64-bit code
	movq $0x202, 16(%rax)	// rflags: IF set
	movq %rcx, 24(%rax)	// rsp
	movq $0, 32(%rax)	// ss: null
	subq $120, %rax		// 15 GPRs (values unused)
	ret

sched_start:
	movl $1, sched_on(%rip)
	ret

task_a:
1:
	incl cnt_a(%rip)
	hlt
	jmp 1b

task_b:
1:
	incl cnt_b(%rip)
	hlt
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
	.global sched_on, cur, task_sp
	.balign 8
sched_on:
	.long 0
cur:	.long 0
task_sp:
	.quad 0, 0, 0
cnt_a:	.long 0
cnt_b:	.long 0
