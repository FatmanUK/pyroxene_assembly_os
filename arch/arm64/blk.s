// Pyroxene arm64 virtio-blk: legacy MMIO transport
// (Version 1 — QEMU virt's default). fdt.s probes every
// "virtio,mmio" node and leaves the block device's base
// in virtio_blk; 0 = no device (ELF debug boots have no
// DTB and so no disk). Register map: 0x10 host features,
// 0x20 guest features, 0x28 guest page size, 0x30 queue
// sel, 0x38 queue num, 0x3c queue align, 0x40 queue PFN,
// 0x50 notify, 0x70 status, 0x100 device config (blk: u64
// capacity in sectors, guest-endian).
// M32 scope: ACKNOWLEDGE|DRIVER, no features, capacity ->
// "PYROXENE BLK <16-hex sectors>".

	.section .text
	.global blk_init

blk_init:
	stp x29, x30, [sp, #-16]!
	stp x19, x20, [sp, #-16]!
	ldr x9, =virtio_blk
	ldr x19, [x9]
	cbz x19, 9f
	str wzr, [x19, #0x70]	// status: reset first
	mov w9, #1		// ACKNOWLEDGE
	str w9, [x19, #0x70]
	mov w9, #3		// + DRIVER
	str w9, [x19, #0x70]
	str wzr, [x19, #0x20]	// guest features: none
	ldr w9, [x19, #0x100]	// capacity, two LE halves
	ldr w10, [x19, #0x104]
	orr x20, x9, x10, lsl #32
	ldr x0, =s_blk
	bl con_puts
	mov x0, x20
	bl con_puthex
	ldr x0, =s_nl
	bl con_puts
9:
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

	.section .rodata
s_blk:	.asciz "PYROXENE BLK "
s_nl:	.asciz "\r\n"
