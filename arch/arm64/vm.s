// Pyroxene arm64 MMU bring-up at EL1: identity map with
// 1 GiB L1 blocks from one .bss table (zeroed at runtime).
// L1[0] is a device block (PL011 at 0x09000000, GIC at
// 0x08000000); each GiB of discovered RAM gets a normal
// write-back block, except that the first RAM GiB goes
// through an L2 table so the 2 MiB at mem_base+2MiB (the
// pmm region's start, where early allocations land) can be
// EL0-RWX: a block writable at EL0 is never executable at
// EL1 (VMSAv8), so the kernel's own blocks must stay
// EL1-only. 4 KiB granule, T0SZ=25 (39-bit VA), TTBR1
// disabled, IPS 40-bit (cortex-a57 limit). Enabling the
// MMU also turns the D- and I-caches on. vm_test proves
// the mapping by writing a magic to the last page.

	.section .text
	.global vm_init, vm_test

	// block descriptor: valid|block, AF; device AttrIdx 1
	.set BLK_DEV, 0x405
	// normal AttrIdx 0, inner shareable, AF
	.set BLK_RAM, 0x701
	// as BLK_RAM plus AP[1]: EL0 access (and EL1-PXN)
	.set BLK_USR, 0x741
	// MAIR: attr0 normal WBWA 0xff, attr1 device 0x00
	.set MAIRV, 0xff
	// TCR: T0SZ=25 IRGN0=1 ORGN0=1 SH0=3 TG0=4K EPD1
	// IPS=40bit
	.set TCRV, 0x200803519

vm_init:
	stp x29, x30, [sp, #-16]!
	ldr x9, =l1		// zero the table
	mov x10, #512
1:
	str xzr, [x9], #8
	subs x10, x10, #1
	b.ne 1b
	bl vm_map
	mov x10, #MAIRV
	msr mair_el1, x10
	ldr x10, =TCRV
	msr tcr_el1, x10
	ldr x10, =l1
	msr ttbr0_el1, x10
	dsb ish
	isb
	tlbi vmalle1		// no stale TLB/cache state
	dsb ish
	ic iallu
	dsb ish
	isb
	mrs x10, sctlr_el1
	orr x10, x10, #1	// M: MMU on
	orr x10, x10, #(1 << 2)	// C: D-cache on
	orr x10, x10, #(1 << 12) // I: I-cache on
	msr sctlr_el1, x10
	isb
	ldp x29, x30, [sp], #16
	ret

vm_map:				// fill L1 (and the one L2)
	stp x29, x30, [sp, #-16]!
	ldr x9, =l1
	ldr x10, =BLK_DEV	// GiB 0: devices
	str x10, [x9]
	ldr x11, =mem_base
	ldr x11, [x11]
	ldr x12, =mem_size
	ldr x12, [x12]
	add x12, x11, x12	// RAM end
	lsr x13, x11, #30	// first RAM GiB -> L2 table
	ldr x14, =l2
	orr x15, x14, #3	// table descriptor
	str x15, [x9, x13, lsl #3]
	bl vm_map_l2
	add x13, x13, #1	// further GiBs: 1 GiB blocks
	lsl x11, x13, #30
1:
	cmp x11, x12
	b.hs 2f
	lsr x13, x11, #30
	cmp x13, #512
	b.hs 2f
	lsl x14, x13, #30
	ldr x15, =BLK_RAM
	orr x14, x14, x15
	str x14, [x9, x13, lsl #3]
	mov x15, #0x40000000
	add x11, x11, x15
	b 1b
2:
	ldp x29, x30, [sp], #16
	ret

vm_map_l2:			// x13 GiB index, x11 mem_base,
	lsl x15, x13, #30	// x14 l2 table
	mov x16, #0		// L2 index
1:
	lsl x17, x16, #21
	add x17, x15, x17	// 2 MiB block address
	ldr x10, =BLK_RAM
	sub x18, x17, x11	// offset from mem_base:
	cmp x18, #0x200000	// +2 MiB is the EL0 window
	b.ne 2f
	ldr x10, =BLK_USR
2:
	orr x17, x17, x10
	str x17, [x14, x16, lsl #3]
	add x16, x16, #1
	cmp x16, #512
	b.lo 1b
	ret

vm_test:			// magic to the last RAM page
	stp x29, x30, [sp, #-16]!
	ldr x9, =mem_base
	ldr x9, [x9]
	ldr x10, =mem_size
	ldr x10, [x10]
	add x9, x9, x10
	sub x9, x9, #0x1000
	ldr x10, =0x50595258
	str x10, [x9]
	ldr x11, [x9]
	cmp x10, x11
	b.ne 1f
	ldr x0, =v_ok
	bl con_puts
1:
	ldp x29, x30, [sp], #16
	ret

	.section .rodata
v_ok:	.asciz "PYROXENE VM OK\r\n"

	.section .bss
	.global l1		// shared with secondaries (smp.s)
	.balign 4096
l1:	.skip 4096
l2:	.skip 4096		// fully written by vm_map
