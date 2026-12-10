// Pyroxene arm64 scheduler: SMP round robin — every CPU
// (BSP and secondaries) runs sched_pick from its own
// generic-timer tick, serialised by a spinlock over one
// global slot table. Seven slots: 0 = main (EL1, captured
// by the first preempting tick), 1 and 2 = EL0 demo
// tasks, 3 = the isolation probe, 4-6 = the secondaries'
// idle contexts (each captured by that CPU's first tick).
// Slot states FREE(0)/READY(1)/RUNNING(2)/ZOMBIE(3)/
// WAITING(4) keep two CPUs off one frame; tasks migrate
// freely. sleep(4) is LAZY: the handler only sets wantw/
// twake and the task parks at its NEXT tick (only the
// tick path builds a switchable frame); the pick scan
// promotes an expired WAITING slot back to READY in
// place. Termination: main, task A and the idles never
// sleep nor die, so >= 1 slot stays READY with any CPU
// count. User tasks each
// live in their OWN address space (vm_task), on a pmm'd
// user stack (SP_EL0) and kernel stack (where the
// 272-byte frame lives: ELR = entry, SPSR = 0 = EL0t with
// IRQs on, x19 = counter selector, x20 = probe address,
// SP_EL0 at offset 264). sched_pick retargets TTBR0 per
// task. mp_check proves the MP part: sys_mark records
// each marking CPU in cpu_mask; all CPUs must run user
// code. The tasks advance only via svc.

	.section .text
	.global sched_init, sched_start, sched_check
	.global sched_pick, sched_exit, mp_check, reap_check
	.global sleep_check, slot_lock, reap_free, mktask
	.global ipc_check, exec_check

sched_init:
	stp x29, x30, [sp, #-16]!
	stp x19, x20, [sp, #-16]!
	stp x21, x22, [sp, #-16]!
	ldr x9, =task_root	// kernel tables for slot 0
	ldr x10, =l1		// and the idle slots
	str x10, [x9]
	str x10, [x9, #32]
	str x10, [x9, #40]
	str x10, [x9, #48]
	ldr x9, =ucode		// all three on the blob page
	ldr x23, [x9]
	mov x24, #0
	mov x19, #1		// task A: mark(0)
	mov x20, x23
	mov x21, #0
	bl mktask
	mov x19, #2		// task B: mark(1), then
	ldr x9, =ucode_sleep	// sleep(20), forever
	ldr x20, [x9]
	mov x21, #1
	bl mktask
	ldr x9, =pmm_used	// the reap proof's baseline:
	ldr x10, [x9]		// task C's pages
	ldr x9, =reap_base
	str x10, [x9]
	mov x19, #3		// task C: probe kernel data
	ldr x9, =ucode_probe
	ldr x20, [x9]
	ldr x21, =ticks
	bl mktask
	ldr x9, =state		// slot 0 RUNNING (BSP), the
	mov w10, #2		// tasks READY, one RUNNING
	str w10, [x9]		// idle slot per secondary
	mov w10, #1
	str w10, [x9, #4]
	str w10, [x9, #8]
	str w10, [x9, #12]
	ldr x11, =cpu_count
	ldr w11, [x11]
	ldr x14, =cur
	mov w12, #1
1:
	cmp w12, w11
	b.hs 2f
	add w13, w12, #3	// CPU n idles in slot 3+n
	mov w10, #2
	str w10, [x9, w13, uxtw #2]
	str w13, [x14, w12, uxtw #2]
	add w12, w12, #1
	b 1b
2:
	ldp x21, x22, [sp], #16
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

// Runs on the tick path with NO stack use (it switches SP
// itself): old sp is the frame base. Takes slock, drops it
// only after SP points at the new frame — another CPU may
// resume the old slot the moment it unlocks.
sched_pick:
	mrs x1, mpidr_el1
	and x1, x1, #0xff
	ldr x9, =slock
1:
	ldaxr w10, [x9]
	cbnz w10, 1b
	mov w10, #1
	stxr w11, w10, [x9]
	cbnz w11, 1b
	ldr x2, =cur
	ldr w3, [x2, x1, lsl #2]	// current slot: save,
	ldr x4, =task_sp	// then WAITING if it asked to
	mov x5, sp		// sleep, else READY
	str x5, [x4, x3, lsl #3]
	ldr x6, =state
	ldr x10, =wantw
	ldr w11, [x10, x3, lsl #2]	// consume the flag
	str wzr, [x10, x3, lsl #2]
	mov w7, #1		// READY
	cmp w11, #0
	mov w11, #4		// WAITING
	csel w7, w11, w7, ne
	str w7, [x6, x3, lsl #2]
pick_scan:
2:
	add w3, w3, #1		// scan for the next READY
	cmp w3, #7		// (terminates: main/A/idles
	b.lo 3f			// never sleep nor die)
	mov w3, #0
3:
	ldr w7, [x6, x3, lsl #2]
	cmp w7, #4		// expired WAITING? promote
	b.ne 4f			// it in place (under slock)
	ldr x10, =twake
	ldr x10, [x10, x3, lsl #3]
	ldr x11, =ticks
	ldr x11, [x11]
	cmp x11, x10
	b.lo 2b			// still sleeping
	mov w7, #1
	str w7, [x6, x3, lsl #2]
4:
	cmp w7, #1
	b.ne 2b
	mov w7, #2		// RUNNING
	str w7, [x6, x3, lsl #2]
	str w3, [x2, x1, lsl #2]
	ldr x4, =task_root	// its address space: the TTBR
	ldr x5, [x4, x3, lsl #3]	// carries the ASID, so
	msr ttbr0_el1, x5	// no flush — user entries are
	isb			// tagged, kernel ones global
	ldr x4, =task_sp
	ldr x5, [x4, x3, lsl #3]
	mov sp, x5
	stlr wzr, [x9]		// off the old stack: unlock
	ret

// The dying task's exit: sched_pick without the save — the
// old slot goes ZOMBIE and its sp is lost (the reaper
// frees the kstack later). Stack-free; the caller sets x30
// to the resume point (irq_resume restores the frame at
// the new SP and erets). Leaves slock held until off the
// old stack, like sched_pick.
sched_exit:
	mrs x1, mpidr_el1
	and x1, x1, #0xff
	ldr x9, =slock
1:
	ldaxr w10, [x9]
	cbnz w10, 1b
	mov w10, #1
	stxr w11, w10, [x9]
	cbnz w11, 1b
	ldr x2, =cur
	ldr w3, [x2, x1, lsl #2]
	ldr x6, =state
	mov w7, #3		// ZOMBIE: reapable, never
	str w7, [x6, x3, lsl #2]	// picked again (the
	b pick_scan		// scan wants READY; main/A/B
				// keep >= 1)

mktask:		// x19 slot, x20 entry, x21 reg seed, x23
	stp x29, x30, [sp, #-16]!	// code page (blob:
	stp x22, x23, [sp, #-16]!	// ucode, x24 0) or
	ldr x9, =wantw	// page list (x24 its length): build
	str wzr, [x9, x19, lsl #2]	// one isolated task.
	ldr x9, =mfull		// No sleep flag nor stale
	str wzr, [x9, x19, lsl #2]	// message rides over
	bl mkrec	// from the slot's last rider; mkrec
	bl pmm_alloc	// logs the code pages for the
	mov x22, x0	// reaper. User stack page:
	ldr x9, =task_ustk	// the reaper frees it
	str x0, [x9, x19, lsl #3]
	mov x1, x23		// the task's code page / list
	mov x2, x24		// (0 = blob at its PA)
	bl vm_task		// own tables -> x0 root
	orr x0, x0, x19, lsl #48 // ASID = slot (TCR.A1=0)
	ldr x9, =task_root
	str x0, [x9, x19, lsl #3]
	bl pmm_alloc		// kernel stack
	add x0, x0, #4096
	ldr x9, =kstack		// its top, for the reaper
	str x0, [x9, x19, lsl #3]
	mov x1, x20		// entry
	add x2, x22, #4096	// user sp
	mov x3, x21		// x19/x20 seed
	bl seed
	ldr x9, =task_sp
	str x0, [x9, x19, lsl #3]
	ldp x22, x23, [sp], #16
	ldp x29, x30, [sp], #16
	ret

mkrec:		// internal (mktask's regs): record the
	ldr x9, =task_ucnt	// x24 code pages (list x23;
	str w24, [x9, x19, lsl #2]	// 0 -> the one blob
	ldr x9, =task_ucode		// page) for the
	add x9, x9, x19, lsl #5		// reaper — the
	cbnz x24, 1f			// slot's 4-quad row
	str x23, [x9]		// blob: shared, never freed
	ret
1:
	mov x10, #0
2:
	cmp x10, x24
	b.hs 9f
	ldr x11, [x23, x10, lsl #3]
	str x11, [x9, x10, lsl #3]
	add x10, x10, #1
	b 2b
9:
	ret

seed:				// x0 ktop, x1 entry, x2 user
	sub x0, x0, #272	// sp, x3 reg seed -> x0 sp
	str x1, [x0, #248]	// ELR_EL1: the task's entry
	str xzr, [x0, #256]	// SPSR: EL0t, IRQs on
	str x2, [x0, #264]	// SP_EL0
	str x3, [x0, #152]	// x19: counter selector
	str x3, [x0, #160]	// x20: probe address
	str xzr, [x0, #240]	// x30
	ret

slot_lock:		// take slock; IRQs must be off
	ldr x9, =slock
1:
	ldaxr w10, [x9]
	cbnz w10, 1b
	mov w10, #1
	stxr w11, w10, [x9]
	cbnz w11, 1b
	ret

reap_check:	// the probe died: reclaim, respawn, then
	stp x29, x30, [sp, #-16]!	// reap again when
	mov w0, #3	// the respawned task exits. Missing
	bl swait	// zombie or unbalanced accounting:
	cbz w0, 9f	// no line, smoke fails honestly.
	mov w0, #3	// 3 = the probe's slot
	bl reap_free
	cbz w0, 2f
	ldr x0, =s_reap
	bl lprint
2:
	bl respawn
	mov w0, #3		// phase 2: D died by exit(3)
	bl swait
	cbz w0, 9f
	mov w0, #3
	bl reap_free
	cbz w0, 9f
	ldr x0, =s_exit
	bl lprint
9:
	ldp x29, x30, [sp], #16
	ret

swait:		// slot 3 in state w0 within 100 ticks?
	mov w13, w0	// -> w0 1/0
	ldr x9, =ticks
	ldr x12, [x9]
	add x12, x12, #100
1:
	ldr x9, =state
	ldr w10, [x9, #12]
	cmp w10, w13
	b.eq 2f
	wfi
	ldr x9, =ticks
	ldr x10, [x9]
	cmp x10, x12
	b.lo 1b
	mov w0, #0
	ret
2:
	mov w0, #1
	ret

lprint:			// print x0 under the MP lock
	stp x29, x30, [sp, #-16]!
	stp x19, x20, [sp, #-16]!
	mov x19, x0
	msr daifset, #2
	bl con_lock
	mov x0, x19
	bl con_puts
	bl con_unlock
	msr daifclr, #2
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

reap_free:	// w0 slot: flush its ASID, free its pages
	stp x29, x30, [sp, #-16]!	// -> w0 1 if the
	stp x19, x20, [sp, #-16]!	// accounting balances
	stp x21, x22, [sp, #-16]!	// (only slot 3's
	mov w19, w0			// baseline matters)
	lsl x0, x19, #48	// the dead task's ASID: kill
	tlbi aside1is, x0	// its tagged entries on every
	dsb ish			// CPU (IS = broadcast)
	ldr x9, =task_root
	ldr x0, [x9, x19, lsl #3]
	and x0, x0, #0x0000ffffffffffff	// untag the root
	bl vm_free		// all its table pages
	ldr x9, =task_ustk
	ldr x0, [x9, x19, lsl #3]
	bl pmm_free
	ldr x9, =kstack
	ldr x0, [x9, x19, lsl #3]
	sub x0, x0, #4096	// kstack holds the stack TOP
	bl pmm_free
	ldr x9, =task_ucnt	// private code pages
	ldr w21, [x9, x19, lsl #2]	// (vm_free never
	ldr x20, =task_ucode	// frees leaves; the shared
	add x20, x20, x19, lsl #5	// blob page is
2:					// ucnt 0)
	cbz w21, 4f
	ldr x0, [x20], #8
	bl pmm_free
	sub w21, w21, #1
	b 2b
4:
	msr daifset, #2		// slot -> FREE under slock
	bl slot_lock
	ldr x9, =state
	str wzr, [x9, x19, lsl #2]
	ldr x9, =slock
	stlr wzr, [x9]
	msr daifclr, #2
	mov w0, #0		// every page back?
	ldr x9, =pmm_used
	ldr x10, [x9]
	ldr x9, =reap_base
	ldr x11, [x9]
	cmp x10, x11
	b.ne 1f
	mov w0, #1
1:
	ldp x21, x22, [sp], #16
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

respawn:	// task D in the freed slot, recycling its
	stp x29, x30, [sp, #-16]!	// pages: mark(2) ->
	mov x19, #3			// cnt_c, then exit(3)
	ldr x9, =ucode_exit
	ldr x20, [x9]
	mov x21, #2
	ldr x9, =ucode
	ldr x23, [x9]
	mov x24, #0
	bl mktask
	msr daifset, #2
	bl slot_lock
	ldr x9, =state
	mov w10, #1		// READY
	str w10, [x9, #12]
	ldr x9, =slock
	stlr wzr, [x9]
	msr daifclr, #2
	ldr x9, =ticks		// the recycled task must mark
	ldr x19, [x9]
	add x19, x19, #100
1:
	ldr x9, =cnt_c
	ldr x10, [x9]
	cbnz x10, 2f
	wfi
	ldr x9, =ticks
	ldr x10, [x9]
	cmp x10, x19
	b.lo 1b
	b 3f			// silent: smoke fails honestly
2:
	ldr x0, =s_resp
	bl lprint
3:
	ldp x29, x30, [sp], #16
	ret

sleep_check:	// task B parks between marks: WAITING
	stp x29, x30, [sp, #-16]!	// seen within 100
	ldr x9, =ticks			// ticks?
	ldr x12, [x9]
	add x12, x12, #100
1:
	ldr x9, =state
	ldr w10, [x9, #8]
	cmp w10, #4
	b.eq 2f
	wfi
	ldr x9, =ticks
	ldr x10, [x9]
	cmp x10, x12
	b.lo 1b
	b 3f		// silent: smoke fails honestly
2:
	ldr x0, =s_slp
	bl lprint
3:
	ldp x29, x30, [sp], #16
	ret

ipc_check:	// a receiver parks in recv; ksend wakes
	stp x29, x30, [sp, #-16]!	// it with the magic;
	mov x19, #3	// it exits: reap and print. Slot 3
	ldr x9, =ucode_recv	// is FREE here.
	ldr x20, [x9]
	mov x21, #0xcafe
	ldr x9, =ucode
	ldr x23, [x9]
	mov x24, #0
	bl mktask
	msr daifset, #2
	bl slot_lock
	ldr x9, =state
	mov w10, #1		// READY
	str w10, [x9, #12]
	ldr x9, =slock
	stlr wzr, [x9]
	msr daifclr, #2
	mov w0, #4		// parked in recv?
	bl swait
	cbz w0, 9f	// silent: smoke fails honestly
	mov x0, #3		// deliver the magic
	mov x1, #0xcafe
	bl ksend
	cbnz w0, 9f
	mov w0, #3		// it got the value: exit(3)
	bl swait
	cbz w0, 9f
	mov w0, #3		// flush + free, like phase 2
	bl reap_free
	cbz w0, 9f
	ldr x0, =s_ipc
	bl lprint
9:
	ldp x29, x30, [sp], #16
	ret

prun:		// x0 name: load it, run it in slot 3
	stp x29, x30, [sp, #-16]!	// (FREE here), wait
	bl fs_load	// for its exit, reap (the ASID tlbi
	cbz x0, 8f	// rides reap_free) -> w0 the
	mov x24, x0	// accounting verdict / 0.
	ldr x23, =plist		// the loaded pages...
	ldr x20, =0x4000000000	// ...entered at UBASE
	mov x19, #3
	mov x21, #0	// seed unused: args are baked in
	bl mktask
	msr daifset, #2
	bl slot_lock
	ldr x9, =state
	mov w10, #1		// READY
	str w10, [x9, #12]
	ldr x9, =slock
	stlr wzr, [x9]
	msr daifclr, #2
	mov w0, #3		// it exits on its own: ZOMBIE
	bl swait
	cbz w0, 8f
	mov w0, #3
	bl reap_free		// frees the private page too
	b 9f
8:
	mov w0, #0
9:
	ldp x29, x30, [sp], #16
	ret

exec_check:	// run the first strangers. probe.bin
	stp x29, x30, [sp, #-16]!	// proves the loader
	stp x24, x25, [sp, #-16]!	// and the private
	ldr x9, =cnt_c		// code pages: a mark only it
	ldr x25, [x9]		// makes + the reap verdict.
	ldr x0, =f_prb		// hello.bin proves the putc
	bl prun			// syscall by printing its own
	cbz w0, 9f		// line. Any failure: silent,
	ldr x9, =cnt_c		// smoke fails honestly.
	ldr x10, [x9]
	cmp x10, x25		// the loaded code RAN
	b.eq 9f
	ldr x0, =f_hlo
	bl prun
	cbz w0, 9f
	ldr x0, =f_big		// big.bin spans two pages:
	bl prun			// it prints from page 2
	cbz w0, 9f
	ldr x0, =s_exec
	bl lprint
9:
	ldp x24, x25, [sp], #16
	ldp x29, x30, [sp], #16
	ret

sched_start:
	ldr x9, =sched_on
	mov w10, #1
	str w10, [x9]
	ret

sched_check:			// 20 ticks, both tasks ran?
	stp x29, x30, [sp, #-16]!
	stp x19, x20, [sp, #-16]!
	ldr x9, =ticks
	ldr x19, [x9]
	add x19, x19, #20
1:
	wfi
	ldr x9, =ticks
	ldr x10, [x9]
	cmp x10, x19
	b.lo 1b
	ldr x9, =cnt_a
	ldr x10, [x9]
	cbz x10, 2f
	ldr x9, =cnt_b
	ldr x10, [x9]
	cbz x10, 2f
	msr daifset, #2		// print under the MP lock
	bl con_lock
	ldr x0, =s_ok
	bl con_puts
	bl con_unlock
	msr daifclr, #2
2:
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

mp_check:			// every CPU ran user code?
	stp x29, x30, [sp, #-16]!	// (<= 100 ticks'
	stp x19, x20, [sp, #-16]!	// grace)
	ldr x9, =ticks
	ldr x19, [x9]
	add x19, x19, #100
	ldr x9, =cpu_count
	ldr w20, [x9]
	mov w10, #1
	lsl w20, w10, w20
	sub w20, w20, #1	// wanted mask
1:
	wfi
	ldr x9, =cpu_mask
	ldr w10, [x9]
	and w10, w10, w20
	cmp w10, w20
	b.eq 2f
	ldr x9, =ticks
	ldr x10, [x9]
	cmp x10, x19
	b.lo 1b
2:
	bl mp_print
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

mp_print:			// "PYROXENE MP x<n> OK"
	stp x29, x30, [sp, #-16]!
	stp x19, x20, [sp, #-16]!
	ldr x9, =cpu_mask
	ldr w10, [x9]
	mov w19, #0		// popcount -> digit
1:
	cbz w10, 2f
	and w11, w10, #1
	add w19, w19, w11
	lsr w10, w10, #1
	b 1b
2:
	add w19, w19, #'0'
	msr daifset, #2		// print under the MP lock
	bl con_lock
	ldr x0, =s_mp
	bl con_puts
	mov w0, w19
	bl con_putc
	ldr x0, =s_mpok
	bl con_puts
	bl con_unlock
	msr daifclr, #2
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

	.section .rodata
s_ok:	.asciz "PYROXENE SCHED OK\r\n"
s_mp:	.asciz "PYROXENE MP x"
s_mpok:	.asciz " OK\r\n"
s_reap:	.asciz "PYROXENE REAP OK\r\n"
s_resp:	.asciz "PYROXENE RESPAWN OK\r\n"
s_exit:	.asciz "PYROXENE EXIT OK\r\n"
s_slp:	.asciz "PYROXENE SLEEP OK\r\n"
s_ipc:	.asciz "PYROXENE IPC OK\r\n"
s_exec:	.asciz "PYROXENE EXEC OK\r\n"
f_prb:	.asciz "probe.bin"
f_hlo:	.asciz "hello.bin"
f_big:	.asciz "big.bin"

	.section .data
	.global sched_on, cur, task_sp, task_root, cnt_a, cnt_b
	.global cnt_c, cpu_mask, slock, state
	.balign 8
sched_on:
	.long 0
	.balign 8
cur:	.long 0, 0, 0, 0	// per-CPU current slot
	.balign 8
task_sp:
	.quad 0, 0, 0, 0, 0, 0, 0
task_root:
	.quad 0, 0, 0, 0, 0, 0, 0	// TTBR0|ASID per slot
kstack:	.quad 0, 0, 0, 0, 0, 0, 0	// kstack tops, for
task_ustk:				// the reaper
	.quad 0, 0, 0, 0, 0, 0, 0	// user stack pages
task_ucode:
	.fill 28, 8, 0		// 4 code pages per slot
task_ucnt:
	.long 0, 0, 0, 0, 0, 0, 0	// how many are private
state:	.long 0, 0, 0, 0, 0, 0, 0	// FREE/READY/RUNNING/
slock:	.long 0			// ZOMBIE; slock guards all
	.global twake, wantw	// sleep: wake tick + the lazy
	.balign 8		// park-me flag, per slot
twake:	.quad 0, 0, 0, 0, 0, 0, 0	// (user.s writes)
wantw:	.long 0, 0, 0, 0, 0, 0, 0
	.global mbox, mfull	// one-word IPC mailbox per
	.balign 8		// slot (user.s writes, under
mbox:	.quad 0, 0, 0, 0, 0, 0, 0	// slock)
mfull:	.long 0, 0, 0, 0, 0, 0, 0
cpu_mask:
	.long 0			// CPUs seen marking user code
	.balign 8		// exclusives fault unaligned
cnt_a:	.quad 0
cnt_b:	.quad 0
cnt_c:	.quad 0			// the respawned task's marks
reap_base:
	.quad 0			// pmm_used before task C
