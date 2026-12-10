// Pyroxene amd64 scheduler: SMP round robin — every CPU
// (BSP and APs) runs sched_pick from its own LAPIC tick,
// serialised by a spinlock over one global slot table.
// Seven slots: 0 = main (kernel, captured by the first
// preempting tick), 1 and 2 = ring-3 demo tasks, 3 = the
// isolation probe, 4-6 = the APs' idle contexts (each
// captured by that AP's first tick). Slot states FREE(0)/
// READY(1)/RUNNING(2)/ZOMBIE(3)/WAITING(4) keep two CPUs
// off one frame; tasks migrate freely. sleep(4) is LAZY:
// the handler only sets wantw/twake and the task parks at
// its NEXT tick (only the tick path builds a switchable
// frame); the pick scan promotes an expired WAITING slot
// back to READY in place. Termination: main, task A and
// the idles never sleep nor die, so >= 1 slot stays READY
// with any CPU count. User tasks each live in their OWN
// address space (vm_task) with a pmm'd user stack plus a
// kernel stack (this CPU's TSS.RSP0 is retargeted on
// switch, with CR3). A seeded kernel stack holds the
// exact frame the switch path restores: [15 GPRs][rip]
// [cs][rflags][rsp][ss], user selectors, IF set; %r12
// carries the mark selector or probe address. mp_check
// proves the MP part: sys_mark records each marking CPU
// in cpu_mask; all CPUs must run user code.

	.code64
	.section .text
	.global sched_init, sched_start, sched_check
	.global sched_pick, sched_exit, mp_check, reap_check
	.global sleep_check, slot_lock, tlb_shoot, reap_free
	.global mktask, ipc_check, exec_check

sched_init:
	pushq %rbx
	pushq %rbp
	pushq %r12
	pushq %r13
	pushq %r15
	leaq pml4(%rip), %rax	// kernel tables for slot 0
	movq %rax, task_root(%rip)	// and the idle slots
	movq %rax, task_root + 32(%rip)
	movq %rax, task_root + 40(%rip)
	movq %rax, task_root + 48(%rip)
	movq ucode(%rip), %r12	// all three on the blob page
	xorl %r15d, %r15d
	movl $1, %ebx		// task A: mark(0)
	movq ucode(%rip), %rbp
	xorl %r13d, %r13d
	call mktask
	movl $2, %ebx		// task B: mark(1), then
	movq ucode_sleep(%rip), %rbp	// sleep(20), forever
	movl $1, %r13d
	call mktask
	movq pmm_used(%rip), %rax	// the reap proof's
	movq %rax, reap_base(%rip)	// baseline: C's pages
	movl $3, %ebx		// task C: probe kernel data
	movq ucode_probe(%rip), %rbp
	leaq ticks(%rip), %r13
	call mktask
	movl $2, state(%rip)	// slot 0 RUNNING (BSP), the
	movl $1, state + 4(%rip) // tasks READY, one RUNNING
	movl $1, state + 8(%rip) // idle slot per present AP
	movl $1, state + 12(%rip)
	movl $1, %ecx
1:
	cmpl cpu_count(%rip), %ecx
	jae 2f
	leal 3(%rcx), %eax	// AP n idles in slot 3+n
	movl $2, state(,%rax,4)
	movl %eax, cur(,%rcx,4)
	incl %ecx
	jmp 1b
2:
	popq %r15
	popq %r13
	popq %r12
	popq %rbp
	popq %rbx
	ret

sched_pick:		// %rdi old sp, %esi cpu -> %rax new
	movslq %esi, %r8	// sp. Takes slock and LEAVES
1:				// IT HELD: the caller drops it
	movl $1, %eax		// only once off the old stack.
	xchgl %eax, slock(%rip)
	testl %eax, %eax
	jz 2f
	pause
	jmp 1b
2:
	leaq cur(%rip), %r9
	movl (%r9,%r8,4), %edx	// current slot: save, then
	leaq task_sp(%rip), %rcx	// WAITING if it asked
	movq %rdi, (%rcx,%rdx,8)	// to sleep, else READY
	leaq state(%rip), %r10
	leaq wantw(%rip), %rcx
	movl (%rcx,%rdx,4), %eax	// consume the flag
	movl $0, (%rcx,%rdx,4)
	testl %eax, %eax
	movl $1, %eax		// READY
	jz 5f
	movl $4, %eax		// WAITING
5:
	movl %eax, (%r10,%rdx,4)
pick_scan:
3:
	incl %edx		// scan for the next READY
	cmpl $7, %edx		// (terminates: main/A/idles
	jb 4f			// never sleep nor die)
	xorl %edx, %edx
4:
	cmpl $4, (%r10,%rdx,4)	// expired WAITING? promote
	jne 6f			// it in place (under slock)
	leaq twake(%rip), %rax
	movl (%rax,%rdx,4), %eax
	cmpl ticks(%rip), %eax
	ja 3b			// still sleeping
	movl $1, (%r10,%rdx,4)
6:
	cmpl $1, (%r10,%rdx,4)
	jne 3b
	movl $2, (%r10,%rdx,4)	// RUNNING
	movl %edx, (%r9,%r8,4)
	leaq kstack(%rip), %rax	// this CPU's TSS.RSP0
	movq (%rax,%rdx,8), %rax
	imulq $104, %r8, %r9
	leaq tss(%rip), %r10
	addq %r9, %r10
	movq %rax, 4(%r10)
	imulq $16, %r8, %r9	// and its syscall kernel rsp
	leaq percpu(%rip), %r10
	addq %r9, %r10
	movq %rax, (%r10)
	leaq task_root(%rip), %rax	// its address space
	movq (%rax,%rdx,8), %rax
	movq %rax, %cr3
	leaq task_sp(%rip), %rax
	movq (%rax,%rdx,8), %rax
	ret

mktask:		// %ebx slot, %rbp entry, %r13 r12 seed,
	pushq %r14	// %r12 code page (blob: ucode, %r15
	leaq wantw(%rip), %rax	// 0) or page list (%r15 its
	movl $0, (%rax,%rbx,4)	// length): build one isolated
	leaq mfull(%rip), %rax	// task. No sleep flag nor stale
	movl $0, (%rax,%rbx,4)	// message rides over from the
	call mkrec		// slot's last rider; mkrec logs
	call pmm_alloc		// the code pages for the reaper.
	movq %rax, %r14		// user stack page:
	leaq task_ustk(%rip), %rcx	// the reaper frees it
	movq %rax, (%rcx,%rbx,8)
	movq %rax, %rdi
	movq %r12, %rsi		// the task's code page / list
	movq %r15, %rdx		// (0 = blob at its PA)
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

mkrec:		// internal (mktask's regs): record the
	leaq task_ucnt(%rip), %rax	// %r15 code pages
	movl %r15d, (%rax,%rbx,4)	// (list %r12; 0 ->
	movq %rbx, %rdx			// the one blob page)
	shlq $5, %rdx			// for the reaper
	leaq task_ucode(%rip), %rax
	addq %rdx, %rax		// the slot's 4-quad row
	testq %r15, %r15
	jnz 1f
	movq %r12, (%rax)	// blob: shared, never freed
	ret
1:
	xorl %ecx, %ecx
2:
	cmpq %r15, %rcx
	jae 9f
	movq (%r12,%rcx,8), %rdx
	movq %rdx, (%rax,%rcx,8)
	incq %rcx
	jmp 2b
9:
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

sched_exit:		// %esi cpu: the current slot dies —
	movslq %esi, %r8	// ZOMBIE, its sp NOT saved ->
1:				// %rax new sp. Takes slock and
	movl $1, %eax		// LEAVES IT HELD, same contract
	xchgl %eax, slock(%rip)	// as sched_pick.
	testl %eax, %eax
	jz 2f
	pause
	jmp 1b
2:
	leaq cur(%rip), %r9
	movl (%r9,%r8,4), %edx
	leaq state(%rip), %r10
	movl $3, (%r10,%rdx,4)	// ZOMBIE: reapable, never
	jmp pick_scan		// picked again (the scan wants
				// READY; main/A/B keep >= 1)

slot_lock:		// take slock; IRQs must be off
1:
	movl $1, %eax
	xchgl %eax, slock(%rip)
	testl %eax, %eax
	jz 2f
	pause
	jmp 1b
2:
	ret

reap_check:	// the probe died: reclaim, respawn, then
	movl $3, %edi	// reap again when the respawned
	call swait	// task exits voluntarily.
	testl %eax, %eax	// Missing zombie or
	jz 9f		// unbalanced accounting: no line,
	call tlb_shoot	// the smoke run fails honestly.
	testl %eax, %eax
	jz 1f
	leaq s_shoot(%rip), %rsi
	call lprint
1:
	movl $3, %edi		// the probe's slot
	call reap_free
	testl %eax, %eax
	jz 2f
	leaq s_reap(%rip), %rsi
	call lprint
2:
	call respawn
	movl $3, %edi		// phase 2: D died by exit(3)
	call swait
	testl %eax, %eax
	jz 9f
	call tlb_shoot		// same flush, no reprint
	movl $3, %edi
	call reap_free
	testl %eax, %eax
	jz 9f
	leaq s_exit(%rip), %rsi
	call lprint
9:
	ret

swait:		// slot 3 in state %edi within 100 ticks?
	movl ticks(%rip), %ecx	// -> %eax 1/0
	addl $100, %ecx
1:
	cmpl %edi, state + 12(%rip)
	je 2f
	hlt
	cmpl %ecx, ticks(%rip)
	jb 1b
	xorl %eax, %eax
	ret
2:
	movl $1, %eax
	ret

lprint:			// print %rsi under the MP lock
	cli
	pushq %rsi
	call con_lock
	popq %rsi
	call con_puts
	call con_unlock
	sti
	ret

tlb_shoot:	// flush the dead task's entries on every
	pushq %rbx	// CPU -> %eax 1 on full ack. Self by
	movl $1, shoot_ack(%rip)	// CR3 reload, the
	movq %cr3, %rax			// rest by IPI.
	movq %rax, %cr3
	cmpl $1, cpu_count(%rip)
	jbe 3f
	movl $0xfee00000, %ebx	// ICR: vector 0x21, fixed,
	movl $0xc4021, 0x300(%rbx)	// assert, all-but-self
	movl ticks(%rip), %ebx	// bounded wait, IRQs on: our
	addl $100, %ebx		// own ticks keep flowing
1:
	movl shoot_ack(%rip), %eax
	cmpl cpu_count(%rip), %eax
	je 3f
	hlt
	cmpl %ebx, ticks(%rip)
	jb 1b
	xorl %eax, %eax		// timed out: no full ack, no
	jmp 4f			// line — smoke fails honestly
3:
	movl $1, %eax
4:
	popq %rbx
	ret

reap_free:	// %edi slot: free its pages -> %eax 1 if
	pushq %rbx	// the accounting balances (only slot
	pushq %rbp	// 3's baseline is meaningful)
	pushq %r12
	movslq %edi, %rbx
	leaq task_root(%rip), %rax
	movq (%rax,%rbx,8), %rdi
	call vm_free		// all its table pages, then
	leaq task_ustk(%rip), %rax	// the stacks by hand
	movq (%rax,%rbx,8), %rax
	call pmm_free
	leaq kstack(%rip), %rax
	movq (%rax,%rbx,8), %rax
	subq $4096, %rax	// kstack holds the stack TOP
	call pmm_free
	leaq task_ucnt(%rip), %rax	// private code pages
	movl (%rax,%rbx,4), %ebp	// (vm_free never frees
	movq %rbx, %r12			// leaves; the shared
	shlq $5, %r12			// blob page is ucnt 0)
	leaq task_ucode(%rip), %rax
	addq %rax, %r12
2:
	testl %ebp, %ebp
	jz 4f
	movq (%r12), %rax
	call pmm_free
	addq $8, %r12
	decl %ebp
	jmp 2b
4:
	cli			// slot -> FREE under slock
	call slot_lock
	leaq state(%rip), %rax
	movl $0, (%rax,%rbx,4)
	movl $0, slock(%rip)
	sti
	xorl %eax, %eax		// every page back?
	movq pmm_used(%rip), %rcx
	cmpq reap_base(%rip), %rcx
	jne 1f
	movl $1, %eax
1:
	popq %r12
	popq %rbp
	popq %rbx
	ret

respawn:	// task D in the freed slot, recycling
	movl $3, %ebx	// its pages: mark(2) -> cnt_c, then
	movq ucode_exit(%rip), %rbp	// exit(3)
	movl $2, %r13d
	movq ucode(%rip), %r12
	xorl %r15d, %r15d
	call mktask
	cli
	call slot_lock
	movl $1, state + 12(%rip)	// READY
	movl $0, slock(%rip)
	sti
	movl ticks(%rip), %eax	// the recycled task must mark
	addl $100, %eax
1:
	cmpl $0, cnt_c(%rip)
	jne 2f
	hlt
	cmpl %eax, ticks(%rip)
	jb 1b
	ret			// silent: smoke fails honestly
2:
	leaq s_resp(%rip), %rsi
	jmp lprint

sleep_check:	// task B parks between marks: WAITING
	movl ticks(%rip), %ecx	// seen within 100 ticks?
	addl $100, %ecx
1:
	cmpl $4, state + 8(%rip)
	je 2f
	hlt
	cmpl %ecx, ticks(%rip)
	jb 1b
	ret		// silent: smoke fails honestly
2:
	leaq s_slp(%rip), %rsi
	jmp lprint

ipc_check:	// a receiver parks in recv; ksend wakes
	movl $3, %ebx	// it with the magic; it exits: reap
	movq ucode_recv(%rip), %rbp	// and print. Slot 3
	movl $0xcafe, %r13d		// is FREE here.
	movq ucode(%rip), %r12
	xorl %r15d, %r15d
	call mktask
	cli
	call slot_lock
	movl $1, state + 12(%rip)	// READY
	movl $0, slock(%rip)
	sti
	movl $4, %edi		// parked in recv?
	call swait
	testl %eax, %eax
	jz 9f		// silent: smoke fails honestly
	movl $3, %edi		// deliver the magic
	movl $0xcafe, %esi
	call ksend
	testl %eax, %eax
	jnz 9f
	movl $3, %edi		// it got the value: exit(3)
	call swait
	testl %eax, %eax
	jz 9f
	call tlb_shoot		// flush + free, like phase 2
	movl $3, %edi
	call reap_free
	testl %eax, %eax
	jz 9f
	leaq s_ipc(%rip), %rsi
	jmp lprint
9:
	ret

prun:		// %rsi name: load it, run it in slot 3
	call fs_load	// (FREE here), wait for its exit,
	testq %rax, %rax	// flush and reap -> %eax the
	jz 8f			// accounting verdict / 0.
	movq %rax, %r15		// the loaded pages...
	leaq plist(%rip), %r12
	movabsq $0x4000000000, %rbp	// ...entered at UBASE
	movl $3, %ebx
	xorl %r13d, %r13d	// seed unused: args are baked in
	call mktask
	cli
	call slot_lock
	movl $1, state + 12(%rip)	// READY
	movl $0, slock(%rip)
	sti
	movl $3, %edi		// it exits on its own: ZOMBIE
	call swait
	testl %eax, %eax
	jz 8f
	call tlb_shoot
	testl %eax, %eax
	jz 8f
	movl $3, %edi
	jmp reap_free		// tail: frees the private page
8:				// too; its verdict is ours
	xorl %eax, %eax
	ret

exec_check:	// run the first strangers. probe.bin
	pushq %r14	// proves the loader and the private
	movl cnt_c(%rip), %r14d	// code page: a mark only it
	leaq f_prb(%rip), %rsi	// makes + the reap verdict.
	call prun	// hello.bin proves the putc syscall
	testl %eax, %eax	// by printing its own line.
	jz 9f		// any failure: no line, smoke fails
	cmpl %r14d, cnt_c(%rip)	// the loaded code RAN
	je 9f
	leaq f_hlo(%rip), %rsi
	call prun
	testl %eax, %eax
	jz 9f
	leaq f_big(%rip), %rsi	// big.bin spans two pages:
	call prun		// it prints from page 2
	testl %eax, %eax
	jz 9f
	leaq s_exec(%rip), %rsi
	call lprint
9:
	popq %r14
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
	cli			// print under the MP lock
	call con_lock
	leaq s_ok(%rip), %rsi
	call con_puts
	call con_unlock
	sti
2:
	ret

mp_check:			// every CPU ran user code?
	movl ticks(%rip), %r8d	// (<= 100 ticks' grace)
	addl $100, %r8d
	movl cpu_count(%rip), %ecx
	movl $1, %eax
	shll %cl, %eax
	decl %eax		// wanted mask
1:
	hlt
	movl cpu_mask(%rip), %edx
	andl %eax, %edx
	cmpl %eax, %edx
	je 2f
	cmpl %r8d, ticks(%rip)
	jb 1b
2:
	jmp mp_print

mp_print:			// "PYROXENE MP x<n> OK"
	pushq %rdi		// digit lives in %rdi: con_*
	movl cpu_mask(%rip), %edx	// clobber %rbx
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
	leaq s_mp(%rip), %rsi
	call con_puts
	movl %edi, %ebx
	call con_putc
	leaq s_mpok(%rip), %rsi
	call con_puts
	call con_unlock
	sti
	popq %rdi
	ret

	.section .rodata
s_ok:	.asciz "PYROXENE SCHED OK\r\n"
s_mp:	.asciz "PYROXENE MP x"
s_mpok:	.asciz " OK\r\n"
s_reap:	.asciz "PYROXENE REAP OK\r\n"
s_resp:	.asciz "PYROXENE RESPAWN OK\r\n"
s_shoot:
	.asciz "PYROXENE SHOOT OK\r\n"
s_exit:	.asciz "PYROXENE EXIT OK\r\n"
s_slp:	.asciz "PYROXENE SLEEP OK\r\n"
s_ipc:	.asciz "PYROXENE IPC OK\r\n"
s_exec:	.asciz "PYROXENE EXEC OK\r\n"
f_prb:	.asciz "probe.bin"
f_hlo:	.asciz "hello.bin"
f_big:	.asciz "big.bin"

	.section .data
	.global sched_on, cur, task_sp, kstack, task_root
	.global cnt_a, cnt_b, cnt_c, cpu_mask, slock, state
	.balign 8
sched_on:
	.long 0
cur:	.long 0, 0, 0, 0	// per-CPU current slot
task_sp:
	.quad 0, 0, 0, 0, 0, 0, 0
kstack:	.quad 0, 0, 0, 0, 0, 0, 0	// ring-3 slots only
task_root:
	.quad 0, 0, 0, 0, 0, 0, 0	// CR3 per slot
task_ustk:
	.quad 0, 0, 0, 0, 0, 0, 0	// user stack pages
task_ucode:
	.fill 28, 8, 0		// 4 code pages per slot
task_ucnt:
	.long 0, 0, 0, 0, 0, 0, 0	// how many are private
state:	.long 0, 0, 0, 0, 0, 0, 0	// FREE/READY/RUNNING/
slock:	.long 0			// ZOMBIE; slock guards all
	.global twake, wantw	// sleep: wake tick + the lazy
twake:	.long 0, 0, 0, 0, 0, 0, 0	// park-me flag, per
wantw:	.long 0, 0, 0, 0, 0, 0, 0	// slot (user.s writes)
	.global mbox, mfull	// one-word IPC mailbox per
	.balign 8		// slot (user.s writes, under
mbox:	.quad 0, 0, 0, 0, 0, 0, 0	// slock)
mfull:	.long 0, 0, 0, 0, 0, 0, 0
	.global shoot_ack	// shoot_stub (irq.s) counts in
shoot_ack:
	.long 0
cpu_mask:
	.long 0			// CPUs seen marking user code
cnt_a:	.long 0
cnt_b:	.long 0
cnt_c:	.long 0			// the respawned task's marks
	.balign 8
reap_base:
	.quad 0			// pmm_used before task C
