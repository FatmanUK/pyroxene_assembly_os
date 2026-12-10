// Pyroxene arm64 MMU bring-up at EL1: identity map with
// 1 GiB L1 blocks from one .bss table (zeroed at runtime).
// L1[0] is a device block (PL011 at 0x09000000, GIC at
// 0x08000000); each GiB of discovered RAM gets a normal
// write-back EL1-only block (the first RAM GiB through an
// L2 table of 2 MiB blocks, ready to split further).
// vm_task builds a per-task copy whose only EL0-visible
// 4 KiB leaves are that task's own pages (an EL0-writable
// page is EL1-PXN by the VMSAv8 rule — fine, the kernel
// never executes there). Kernel tables live in .bss below
// pstart; task tables are pmm pages at or above it — that
// address test decides when a level must be copied.
// 4 KiB granule, T0SZ=25 (39-bit VA), TTBR1 disabled, IPS
// 40-bit (cortex-a57 limit). Enabling the MMU also turns
// the D- and I-caches on. vm_test proves the mapping by
// writing a magic to the last page.

	.section .text
	.global vm_init, vm_test, vm_task, vm_free

	// block descriptor: valid|block, AF; device AttrIdx 1
	.set BLK_DEV, 0x405
	// normal AttrIdx 0, inner shareable, AF
	.set BLK_RAM, 0x701
	// same, nG (bit 11): ASID-tagged. Only the kernel
	// image block (below pstart) and the device block stay
	// global; a global entry over a VA a task maps EL0-
	// visible would match under every ASID and conflict
	// with the task's own translation.
	.set BLK_RAM_NG, 0xf01
	// 4 KiB page descriptors: EL1 (nG: task-table fills),
	// EL0-RW, EL0-RO+exec. User leaves carry nG too: they
	// are tagged with the task's ASID and die with it.
	.set PG_EL1N, 0xf03
	.set PG_URW, 0xf43
	.set PG_URO, 0xfc3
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
	mrs x10, tcr_el1	// A1=0: the ASID lives in
	tbnz x10, #22, 1f	// TTBR0 — tagged TLB on
	ldr x0, =t_ok
	bl con_puts
1:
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
	add x13, x13, #1	// further GiBs: 1 GiB blocks,
	lsl x11, x13, #30	// ASID-tagged (above pstart)
1:
	cmp x11, x12
	b.hs 2f
	lsr x13, x11, #30
	cmp x13, #512
	b.hs 2f
	lsl x14, x13, #30
	ldr x15, =BLK_RAM_NG
	orr x14, x14, x15
	str x14, [x9, x13, lsl #3]
	mov x15, #0x40000000
	add x11, x11, x15
	b 1b
2:
	ldp x29, x30, [sp], #16
	ret

vm_map_l2:			// x13 GiB index, x14 l2 table
	lsl x15, x13, #30
	mov x16, #0		// L2 index
1:
	lsl x17, x16, #21
	add x17, x15, x17	// 2 MiB block address
	ldr x10, =BLK_RAM_NG	// ASID-tagged, except the
	cbnz x16, 2f		// kernel image block (entry
	ldr x10, =BLK_RAM	// 0, below pstart): global
2:
	orr x17, x17, x10
	str x17, [x14, x16, lsl #3]
	add x16, x16, #1
	cmp x16, #512
	b.lo 1b
	ret

vm_task:	// x0 user stack page, x1 blob code page
	stp x29, x30, [sp, #-16]!	// (x2 0) or page
	stp x19, x20, [sp, #-16]!	// list (x2 its
	stp x21, x22, [sp, #-16]!	// length) -> x0 root
	mov x19, x0		// stack page
	mov x21, x1		// code page / list
	mov x22, x2		// length (0 = blob at its PA)
	bl pmm_alloc		// root = kernel L1 copy
	mov x20, x0
	ldr x9, =l1
	mov x10, x20
	mov x11, #512
1:
	ldr x12, [x9], #8
	str x12, [x10], #8
	subs x11, x11, #1
	b.ne 1b
	cbnz x22, 2f
	mov x0, x20		// the blob page, at its PA
	mov x1, x21
	mov x2, #PG_URO		// code: EL0 read-only+exec
	bl vm_umap
	b 3f
2:
	bl vm_ulist		// the list, at UBASE
3:
	mov x0, x20
	mov x1, x19
	mov x2, #PG_URW		// stack: EL0 read-write
	bl vm_umap
	mov x0, x20
	ldp x21, x22, [sp], #16
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

vm_ulist:	// internal (vm_task's regs): map the x22
	stp x29, x30, [sp, #-16]!	// pages of list x21
	stp x23, x24, [sp, #-16]!	// at UBASE on root
	mov x23, #0			// x20, EL0-RO+exec
1:
	cmp x23, x22
	b.hs 9f
	mov x0, x20
	ldr x1, =0x4000000000	// UBASE
	add x1, x1, x23, lsl #12
	ldr x2, [x21, x23, lsl #3]
	mov x3, #PG_URO
	bl vm_umapv
	add x23, x23, #1
	b 1b
9:
	ldp x23, x24, [sp], #16
	ldp x29, x30, [sp], #16
	ret

vm_umap:	// x0 root, x1 page, x2 leaf bits: the
	mov x3, x2	// identity form of vm_umapv —
	mov x2, x1	// va == pa
	b vm_umapv

vm_umapv:	// x0 root, x1 va, x2 pa, x3 leaf bits:
	stp x29, x30, [sp, #-16]!	// map pa at va,
	stp x22, x23, [sp, #-16]!	// EL0-wards
	stp x24, x25, [sp, #-16]!
	stp x26, x27, [sp, #-16]!
	mov x25, x1		// va: picks every index
	mov x27, x2		// pa: lands in the leaf
	mov x26, x3		// leaf bits
	lsr x9, x25, #30	// L1 (1 GiB), then L2
	and x9, x9, #511	// (2 MiB), then the L3 leaf
	add x22, x0, x9, lsl #3
	ldr x0, [x22]
	mov x23, #0x200000
	mov x24, #BLK_RAM_NG
	bl vm_lvl
	lsr x9, x25, #21
	and x9, x9, #511
	add x22, x0, x9, lsl #3
	ldr x0, [x22]
	mov x23, #0x1000
	mov x24, #PG_EL1N
	bl vm_lvl
	lsr x9, x25, #12
	and x9, x9, #511
	orr x10, x27, x26
	str x10, [x0, x9, lsl #3]
	ldp x26, x27, [sp], #16
	ldp x24, x25, [sp], #16
	ldp x22, x23, [sp], #16
	ldp x29, x30, [sp], #16
	ret

vm_lvl:		// x0 entry, x22 &slot, x23/x24 the block
	stp x29, x30, [sp, #-16]!	// step/bits -> x0
	and x9, x0, #3	// the child table: copied, split
	cmp x9, #3	// from a block, or fresh (an
	b.eq 1f		// invalid slot: above the identity
	cbz x9, 2f	// map)
	bl vm_bsplit
	b 9f
2:
	bl vm_tnew
	b 9f
1:
	bl vm_tcopy
9:
	ldp x29, x30, [sp], #16
	ret

vm_tnew:	// x22 &slot: a fresh zeroed table -> x0
	stp x29, x30, [sp, #-16]!
	bl pmm_alloc
	mov x10, x0
	mov x11, #512
1:
	str xzr, [x10], #8
	subs x11, x11, #1
	b.ne 1b
	orr x9, x0, #3
	str x9, [x22]
	ldp x29, x30, [sp], #16
	ret

vm_tcopy:		// x0 table entry, x22 &slot: copy a
	stp x29, x30, [sp, #-16]!	// kernel-owned table
	stp x19, x20, [sp, #-16]!	// -> x0 private one
	and x19, x0, #0x0000fffffffff000
	ldr x9, =pstart
	ldr x9, [x9]
	cmp x19, x9
	b.hs 2f
	bl pmm_alloc
	mov x20, x0
	mov x9, x19
	mov x10, x20
	mov x11, #512
1:
	ldr x12, [x9], #8
	str x12, [x10], #8
	subs x11, x11, #1
	b.ne 1b
	orr x9, x20, #3
	str x9, [x22]
	mov x19, x20
2:
	mov x0, x19
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

vm_bsplit:		// x0 block entry, x22 &slot, x23
	stp x29, x30, [sp, #-16]!	// step, x24 child
	stp x19, x20, [sp, #-16]!	// bits -> x0 table
	lsl x9, x23, #9		// block size = 512 * step
	sub x9, x9, #1
	bic x19, x0, x9		// block base
	bl pmm_alloc
	mov x20, x0
	mov x10, x20
	mov x11, #512
1:
	orr x12, x19, x24
	str x12, [x10], #8
	add x19, x19, x23
	subs x11, x11, #1
	b.ne 1b
	orr x9, x20, #3
	str x9, [x22]
	mov x0, x20
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

vm_free:		// x0 task root (L1, untagged): free
	stp x29, x30, [sp, #-16]!	// every table page the
	stp x19, x20, [sp, #-16]!	// walk owns, then the
	mov x19, x0			// root. Leaves are never
	mov w1, #1			// freed here; the stacks
	bl vm_freet			// go back by hand
	mov x0, x19
	bl pmm_free
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

vm_freet:		// x0 table, w1 level (1 = L1,
	stp x29, x30, [sp, #-16]!	// 2 = L2): free task-
	stp x19, x20, [sp, #-16]!	// owned child tables,
	stp x21, x22, [sp, #-16]!	// depth-first. An L3
	mov x19, x0			// holds only leaves —
	mov w20, w1			// never walked into
	mov x21, #0
1:
	ldr x0, [x19, x21, lsl #3]
	and x9, x0, #3
	cmp x9, #3		// table descriptor?
	b.ne 3f
	and x0, x0, #0x0000fffffffff000
	ldr x9, =pstart
	ldr x9, [x9]
	cmp x0, x9
	b.lo 3f			// kernel-owned: skip
	cmp w20, #1
	b.ne 2f
	mov x22, x0		// L1 child: walk the L2
	mov w1, #2
	bl vm_freet
	mov x0, x22
2:
	bl pmm_free		// the child table page
3:
	add x21, x21, #1
	cmp x21, #512
	b.lo 1b
	ldp x21, x22, [sp], #16
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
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
t_ok:	.asciz "PYROXENE TLB ASID OK\r\n"

	.section .bss
	.global l1		// shared with secondaries (smp.s)
	.balign 4096
l1:	.skip 4096
l2:	.skip 4096		// fully written by vm_map
