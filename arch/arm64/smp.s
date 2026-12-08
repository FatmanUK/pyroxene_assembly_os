// Pyroxene arm64 SMP bring-up: PSCI CPU_ON through the
// conduit the DTB names (psci_smc: smc #0 or hvc #0; QEMU
// virt without EL3 says hvc) for each MPIDR the DTB's
// /cpus node listed (fdt.s: cpu_ids/cpu_total; our own is
// skipped, 3 secondaries at most — the scheduler has 3
// idle slots), one at a time; the context-id argument
// carries each secondary's pmm_alloc'd stack top and
// arrives in its x0. Secondaries enter at EL1, MMU off:
// they replay the BSP's MMU setup (shared l1 table from
// vm.s) BEFORE the atomic cpu_count bump — ldxr/stxr
// exclusives are only architecturally reliable on
// cacheable mappings — then park in wfi with IRQs masked.
// Timeouts ride the timer tick. The scheduler stays
// BSP-only.

	.section .text
	.global smp_init

	.set PSCI_CPU_ON, 0xc4000003
	.set TCRV, 0x200803519	// must match vm.s

smp_init:
	stp x29, x30, [sp, #-16]!
	stp x19, x20, [sp, #-16]!
	stp x21, x22, [sp, #-16]!
	mov x19, #0		// cpu_ids index
	mov x20, #1		// CPUs up so far
	mrs x21, mpidr_el1	// our own MPIDR: skip it
	and x21, x21, #0xff
1:
	ldr x9, =cpu_total
	ldr x10, [x9]
	cmp x19, x10
	b.hs 2f
	cmp x20, #4		// slot cap: 3 secondaries
	b.hs 2f
	ldr x9, =cpu_ids
	ldr x22, [x9, x19, lsl #3]
	cmp x22, x21
	b.eq 5f
	bl pmm_alloc		// this secondary's stack
	add x3, x0, #4096	// context id = stack top
	ldr x0, =PSCI_CPU_ON
	mov x1, x22		// target MPIDR
	ldr x2, =ap_entry
	ldr x9, =psci_smc	// conduit from the DTB
	ldr w9, [x9]
	cbz w9, 3f
	smc #0
	b 4f
3:
	hvc #0
4:
	bl ap_wait
	add x20, x20, #1
5:
	add x19, x19, #1
	b 1b
2:
	bl smp_report
	ldp x21, x22, [sp], #16
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

smp_report:
	stp x29, x30, [sp, #-16]!
	ldr x0, =s_smp
	bl con_puts
	ldr x9, =cpu_count
	ldr w0, [x9]
	add w0, w0, #'0'
	bl con_putc
	ldr x0, =s_ok
	bl con_puts
	ldp x29, x30, [sp], #16
	ret

ap_wait:			// cpu_count > x20 (CPUs up
	ldr x9, =ticks		// so far), or timeout
	ldr x10, [x9]
	add x10, x10, #50
	ldr x11, =cpu_count
1:
	ldr w12, [x11]
	cmp x12, x20
	b.hi 2f
	ldr x12, [x9]
	cmp x12, x10
	b.lo 1b
2:
	ret

ap_entry:			// EL1, MMU off; x0 = stack top
	mov sp, x0
	mov x10, #0xff		// replay the BSP MMU setup
	msr mair_el1, x10
	ldr x10, =TCRV
	msr tcr_el1, x10
	ldr x10, =l1
	msr ttbr0_el1, x10
	dsb ish
	isb
	tlbi vmalle1
	dsb nsh
	isb
	mrs x10, sctlr_el1
	orr x10, x10, #1	// M
	orr x10, x10, #(1 << 2)	// C
	orr x10, x10, #(1 << 12) // I
	msr sctlr_el1, x10
	isb
	ldr x9, =cpu_count	// check in, atomically
1:
	ldxr w10, [x9]
	add w10, w10, #1
	stxr w11, w10, [x9]
	cbnz w11, 1b
	bl trap_init		// this CPU's VBAR_EL1
	bl irq_init		// banked GIC + own timer;
2:				// the scheduler takes over
	wfi			// at sched_start
	b 2b

	.section .rodata
s_smp:	.asciz "PYROXENE SMP x"
s_ok:	.asciz " OK\r\n"

	.section .data
	.global cpu_count
	.balign 4
cpu_count:
	.long 1			// the boot CPU
