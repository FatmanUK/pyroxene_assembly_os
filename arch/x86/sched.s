// Pyroxene x86 scheduler: preemptive round robin over the
// PIT tick (switch path lives in irq.s). Four slots:
// 0 = main (kernel, captured by the first preempting tick),
// 1 and 2 = ring-3 demo tasks, 3 = the isolation probe —
// each in its OWN address space (vm_task) with a pmm'd
// user stack plus a kernel stack (TSS.esp0 target; the
// switch path retargets esp0 and CR3 per task). A seeded
// kernel stack holds the exact frame the switch path
// restores: [8 pusha regs][eip][cs][eflags][esp][ss], user
// selectors, IF set; %esi carries the task's mark selector
// or probe address. The tasks advance only via syscalls.

	.code32
	.section .text
	.global sched_init, sched_start, sched_check

sched_init:
	pushl %ebp
	pushl %ebx
	pushl %edi
	movl $pd, %eax		// slot 0: kernel tables
	movl %eax, task_root
	movl $1, %ebx		// task A: mark(0)
	movl ucode, %ebp
	xorl %edi, %edi
	call mktask
	movl $2, %ebx		// task B: mark(1)
	movl ucode, %ebp
	movl $1, %edi
	call mktask
	movl $3, %ebx		// task C: probe kernel data
	movl ucode_probe, %ebp
	movl $ticks, %edi
	call mktask
	popl %edi
	popl %ebx
	popl %ebp
	ret

mktask:			// %ebx slot, %ebp entry, %edi esi
	call pmm_alloc	// seed: build one isolated task
	pushl %eax		// user stack page
	movl %eax, %ecx
	call vm_task		// own tables -> %eax root
	movl %eax, task_root(,%ebx,4)
	call pmm_alloc		// kernel stack
	addl $4096, %eax
	movl %eax, kstack(,%ebx,4)
	popl %ecx
	addl $4096, %ecx	// user esp
	movl %ebp, %edx		// entry
	call seed
	movl %eax, task_sp(,%ebx,4)
	ret

seed:				// %eax ktop, %edx entry,
	subl $20, %eax		// %ecx user esp, %edi esi
	movl %edx, (%eax)	// eip
	movl $0x1b, 4(%eax)	// cs: user code, RPL3
	movl $0x202, 8(%eax)	// eflags: IF set
	movl %ecx, 12(%eax)	// esp: user stack
	movl $0x23, 16(%eax)	// ss: user data, RPL3
	subl $32, %eax		// pusha area
	movl %edi, 4(%eax)	// %esi: selector / probe
	ret

sched_start:
	movl $1, sched_on
	ret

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
	.global sched_on, cur, task_sp, kstack, task_root
	.global cnt_a, cnt_b
	.balign 4
sched_on:
	.long 0
cur:	.long 0
task_sp:
	.long 0, 0, 0, 0
kstack:	.long 0, 0, 0, 0	// tops; slot 0 (ring 0) unused
task_root:
	.long 0, 0, 0, 0	// CR3 per slot
cnt_a:	.long 0
cnt_b:	.long 0
