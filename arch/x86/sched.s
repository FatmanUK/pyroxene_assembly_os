// Pyroxene x86 scheduler: the uniprocessor build of the
// SMP slot scheduler (x86 stays UP by design — one CPU,
// but the same FREE/READY/RUNNING table and lock, so the
// logic has a single shape across arches). Seven slots:
// 0 = main (kernel, captured by the first preempting
// tick), 1 and 2 = ring-3 demo tasks, 3 = the isolation
// probe, 4-6 unused (FREE). Each task lives in its OWN
// address space (vm_task) with a pmm'd user stack plus a
// kernel stack (TSS.esp0 target; sched_pick retargets
// esp0 and CR3). A seeded kernel stack holds the exact
// frame the switch path restores: [8 pusha regs][eip][cs]
// [eflags][esp][ss], user selectors, IF set; %esi carries
// the mark selector or probe address. The tasks advance
// only via syscalls.

	.code32
	.section .text
	.global sched_init, sched_start, sched_check
	.global sched_pick, sched_exit, mp_check, reap_check

sched_init:
	pushl %ebp
	pushl %ebx
	pushl %edi
	movl $pd, %eax		// slot 0: kernel tables
	movl %eax, task_root
	movl $2, state		// slot 0 RUNNING, tasks READY
	movl $1, state + 4
	movl $1, state + 8
	movl $1, state + 12
	movl $1, %ebx		// task A: mark(0)
	movl ucode, %ebp
	xorl %edi, %edi
	call mktask
	movl $2, %ebx		// task B: mark(1)
	movl ucode, %ebp
	movl $1, %edi
	call mktask
	movl pmm_used, %eax	// the reap proof's baseline:
	movl %eax, reap_base	// task C's pages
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
	movl %eax, task_ustk(,%ebx,4)	// the reaper frees it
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

sched_pick:		// %eax old sp -> %eax new sp.
	movl %eax, %edi	// Takes slock and LEAVES IT HELD:
1:			// the caller drops it once off
	movl $1, %eax	// the old stack.
	xchgl %eax, slock
	testl %eax, %eax
	jz 2f
	pause
	jmp 1b
2:
	movl cur, %edx		// current slot: save + READY
	movl %edi, task_sp(,%edx,4)
	movl $1, state(,%edx,4)
pick_scan:
3:
	incl %edx		// scan for the next READY
	cmpl $7, %edx		// (terminates: ours is READY)
	jb 4f
	xorl %edx, %edx
4:
	cmpl $1, state(,%edx,4)
	jne 3b
	movl $2, state(,%edx,4)	// RUNNING
	movl %edx, cur
	movl kstack(,%edx,4), %eax	// esp0 for ring-3
	movl %eax, tss + 4
	movl task_root(,%edx,4), %eax	// its address space
	movl %eax, %cr3
	movl task_sp(,%edx,4), %eax
	ret

sched_exit:		// the current slot dies: ZOMBIE,
1:			// its sp NOT saved -> %eax new sp.
	movl $1, %eax	// Takes slock and LEAVES IT HELD,
	xchgl %eax, slock	// same contract as sched_pick.
	testl %eax, %eax
	jz 2f
	pause
	jmp 1b
2:
	movl cur, %edx
	movl $3, state(,%edx,4)	// ZOMBIE: reapable, never
	jmp pick_scan		// picked again (the scan wants
				// READY; main/A/B keep >= 1)

slot_lock:		// take slock; IRQs must be off
1:
	movl $1, %eax
	xchgl %eax, slock
	testl %eax, %eax
	jz 2f
	pause
	jmp 1b
2:
	ret

reap_check:		// the probe died: reclaim, respawn
	movl ticks, %eax	// wait <= 100 ticks for the
	addl $100, %eax		// ZOMBIE
1:
	cmpl $3, state + 12
	je 2f
	hlt
	cmpl %eax, ticks
	jb 1b
	ret			// no zombie: no line, the
2:				// smoke run fails honestly
	movl ticks, %eax	// 2 ticks: the CR3 reload
	addl $2, %eax		// drops the dead task's
3:				// non-global entries
	hlt
	cmpl %eax, ticks
	jb 3b
	call reap
	jmp respawn

reap:			// free slot 3's pages; prove it
	movl task_root + 12, %eax
	call vm_free		// all its table pages
	movl task_ustk + 12, %eax
	call pmm_free
	movl kstack + 12, %eax
	subl $4096, %eax	// kstack holds the stack TOP
	call pmm_free
	cli			// slot 3 -> FREE under slock
	call slot_lock
	movl $0, state + 12
	movl $0, slock
	sti
	movl pmm_used, %eax	// every page back?
	cmpl reap_base, %eax
	jne 1f
	cli
	call con_lock
	movl $s_reap, %esi
	call con_puts
	call con_unlock
	sti
1:
	ret

respawn:		// a new task in the freed slot,
	movl $3, %ebx	// recycling pages: mark(2) -> cnt_c
	movl ucode, %ebp
	movl $2, %edi
	call mktask
	cli
	call slot_lock
	movl $1, state + 12	// READY
	movl $0, slock
	sti
	movl ticks, %eax	// the recycled task must mark
	addl $100, %eax
1:
	cmpl $0, cnt_c
	jne 2f
	hlt
	cmpl %eax, ticks
	jb 1b
	ret			// silent: smoke fails honestly
2:
	cli
	call con_lock
	movl $s_resp, %esi
	call con_puts
	call con_unlock
	sti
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
	cli			// print under the MP lock
	call con_lock
	movl $s_ok, %esi
	call con_puts
	call con_unlock
	sti
2:
	ret

mp_check:			// every CPU ran user code?
	pushl %ebp		// (UP: the one CPU, <= 100
	movl ticks, %ebp	// ticks' grace)
	addl $100, %ebp
	movl cpu_count, %ecx
	movl $1, %eax
	shll %cl, %eax
	decl %eax		// wanted mask
1:
	hlt
	movl cpu_mask, %edx
	andl %eax, %edx
	cmpl %eax, %edx
	je 2f
	cmpl %ebp, ticks
	jb 1b
2:
	popl %ebp
	jmp mp_print

mp_print:			// "PYROXENE MP x<n> OK"
	pushl %edi		// digit lives in %edi: con_*
	movl cpu_mask, %edx	// clobber %ebx
	xorl %edi, %edi		// popcount -> digit
1:
	testl %edx, %edx
	jz 2f
	movl %edx, %eax
	andl $1, %eax
	addl %eax, %edi
	shrl $1, %edx
	jmp 1b
2:
	addl $'0', %edi
	cli			// print under the MP lock
	call con_lock
	movl $s_mp, %esi
	call con_puts
	movl %edi, %ebx
	call con_putc
	movl $s_mpok, %esi
	call con_puts
	call con_unlock
	sti
	popl %edi
	ret

	.section .rodata
s_ok:	.asciz "PYROXENE SCHED OK\r\n"
s_mp:	.asciz "PYROXENE MP x"
s_mpok:	.asciz " OK\r\n"
s_reap:	.asciz "PYROXENE REAP OK\r\n"
s_resp:	.asciz "PYROXENE RESPAWN OK\r\n"

	.section .data
	.global sched_on, cur, task_sp, kstack, task_root
	.global cnt_a, cnt_b, cnt_c, cpu_mask, slock, state
	.balign 4
sched_on:
	.long 0
cur:	.long 0
task_sp:
	.long 0, 0, 0, 0, 0, 0, 0
kstack:	.long 0, 0, 0, 0, 0, 0, 0	// ring-3 slots only
task_root:
	.long 0, 0, 0, 0, 0, 0, 0	// CR3 per slot
task_ustk:
	.long 0, 0, 0, 0, 0, 0, 0	// user stack pages
state:	.long 0, 0, 0, 0, 0, 0, 0	// FREE/READY/RUNNING/
slock:	.long 0			// ZOMBIE; slock guards all
cpu_mask:
	.long 0			// CPUs seen marking user code
cnt_a:	.long 0
cnt_b:	.long 0
cnt_c:	.long 0			// the respawned task's marks
reap_base:
	.long 0			// pmm_used before task C
