// Pyroxene x86 scheduler: preemptive round robin over the
// PIT tick (switch path lives in irq.s). Three slots:
// 0 = main (captured by the first preempting tick),
// 1 and 2 = demo tasks on pmm_alloc'd stacks. A seeded
// stack holds the exact frame the switch path restores:
// [8 pusha regs][eip][cs][eflags], IF set.

	.code32
	.section .text
	.global sched_init, sched_start, sched_check

sched_init:
	call pmm_alloc
	addl $4096, %eax	// stack top
	movl $task_a, %edx
	call seed
	movl %eax, task_sp + 4
	call pmm_alloc
	addl $4096, %eax
	movl $task_b, %edx
	call seed
	movl %eax, task_sp + 8
	ret

seed:				// %eax top, %edx entry -> %eax sp
	subl $12, %eax
	movl $0x202, 8(%eax)	// eflags: IF set
	movl $0x08, 4(%eax)	// cs
	movl %edx, (%eax)	// eip
	subl $32, %eax		// pusha area (values unused)
	ret

sched_start:
	movl $1, sched_on
	ret

task_a:
1:
	incl cnt_a
	hlt
	jmp 1b

task_b:
1:
	incl cnt_b
	hlt
	jmp 1b

sched_check:			// 20 ticks, both tasks ran?
	movl ticks, %eax
	addl $20, %eax
1:
	hlt
	cmpl %eax, ticks
	jb 1b
	cmpl $0, cnt_a
	je 2f
	cmpl $0, cnt_b
	je 2f
	movl $s_ok, %esi
	call con_puts
2:
	ret

	.section .rodata
s_ok:	.asciz "PYROXENE SCHED OK\r\n"

	.section .data
	.global sched_on, cur, task_sp
	.balign 4
sched_on:
	.long 0
cur:	.long 0
task_sp:
	.long 0, 0, 0
cnt_a:	.long 0
cnt_b:	.long 0
