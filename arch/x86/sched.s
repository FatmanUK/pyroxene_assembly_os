// Pyroxene x86 scheduler: preemptive round robin over the
// PIT tick (switch path lives in irq.s). Three slots:
// 0 = main (kernel, captured by the first preempting tick),
// 1 and 2 = ring-3 demo tasks, each on a pmm_alloc'd user
// stack plus a kernel stack (TSS.esp0 target; the switch
// path retargets esp0 per task). A seeded kernel stack
// holds the exact frame the switch path restores:
// [8 pusha regs][eip][cs][eflags][esp][ss], user selectors,
// IF set. The tasks only mark their counters via syscalls
// (hlt would fault in ring 3).

	.code32
	.section .text
	.global sched_init, sched_start, sched_check

sched_init:
	pushl %ebp
	call pmm_alloc		// task A: user stack
	leal 4096(%eax), %ebp
	call pmm_alloc		// task A: kernel stack
	addl $4096, %eax
	movl %eax, kstack + 4
	movl %ebp, %ecx
	movl $task_a, %edx
	call seed
	movl %eax, task_sp + 4
	call pmm_alloc		// task B: user stack
	leal 4096(%eax), %ebp
	call pmm_alloc		// task B: kernel stack
	addl $4096, %eax
	movl %eax, kstack + 8
	movl %ebp, %ecx
	movl $task_b, %edx
	call seed
	movl %eax, task_sp + 8
	popl %ebp
	ret

seed:				// %eax ktop, %edx entry,
	subl $20, %eax		// %ecx user esp -> %eax sp
	movl %edx, (%eax)	// eip
	movl $0x1b, 4(%eax)	// cs: user code, RPL3
	movl $0x202, 8(%eax)	// eflags: IF set
	movl %ecx, 12(%eax)	// esp: user stack
	movl $0x23, 16(%eax)	// ss: user data, RPL3
	subl $32, %eax		// pusha area (values unused)
	ret

sched_start:
	movl $1, sched_on
	ret

task_a:				// ring 3
1:
	movl $1, %eax		// getticks
	int $0x30
	movl $2, %eax		// mark(0): cnt_a
	xorl %ebx, %ebx
	int $0x30
	jmp 1b

task_b:				// ring 3
1:
	movl $1, %eax		// getticks
	int $0x30
	movl $2, %eax		// mark(1): cnt_b
	movl $1, %ebx
	int $0x30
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
	.global sched_on, cur, task_sp, kstack, cnt_a, cnt_b
	.balign 4
sched_on:
	.long 0
cur:	.long 0
task_sp:
	.long 0, 0, 0
kstack:	.long 0, 0, 0		// tops; slot 0 (ring 0) unused
cnt_a:	.long 0
cnt_b:	.long 0
