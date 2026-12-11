// Pyroxene arm64 virtio-blk: modern MMIO transport
// (Version 2 — M46; QEMU virt needs -global
// virtio-mmio.force-legacy=false, which every attach
// string carries. A v1 device fails fdt.s's version
// check and degrades to the diskless boot). fdt.s
// probes every "virtio,mmio" node and leaves the block
// device's base in virtio_blk; 0 = no device (ELF debug
// boots have no DTB and so no disk). Register map: 0x10
// DeviceFeatures + 0x14 sel, 0x20 DriverFeatures + 0x24
// sel (sel ALWAYS before the feature access), 0x30
// queue sel, 0x34 num max, 0x38 num, 0x44 QueueReady,
// 0x50 notify, 0x70 status, 0x80/0x84 desc lo/hi,
// 0x90/0x94 driver (avail) lo/hi, 0xa0/0xa4 device
// (used) lo/hi, 0x100 device config (blk: u64 capacity
// in sectors). v2 registers are little-endian by spec
// where v1 was guest-endian — we are LE, zero code
// impact. VERSION_1 (feature bit 32) is required and
// acknowledged, FEATURES_OK (status bit 3) must read
// back set, and DRIVER_OK is written as 0x0f so it
// stays up (never plain 7).
// M33: one legacy split virtqueue in .bss (queue size
// capped at 256 via QueueNum), polled: blk_read and
// blk_write (M41) post the same 3-descriptor chain
// (header / 512-byte data / status; a write flips the
// header type to T_OUT and drops d1's WRITE flag — the
// device READS the data of a write) and wait on used.idx
// with a tick bound. Single caller (BSP main thread:
// boot checks, shell) — no locking, one request in
// flight. Every buffer the device touches is
// cleaned+invalidated to PoC (blk_cl): QEMU's TCG is
// cache-coherent so this is a no-op there, real DMA is
// not — the gate cannot prove this part (HARDWARE.md).
// The pre-notify civac of blk_buf already makes write
// data visible for device DMA: writes need no new
// maintenance.

	.section .text
	.global blk_init, blk_check, blk_read, blk_buf
	.global blk_write, wblk_check, blk_cap
	.global bfill, bcmp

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
	mov x0, x19
	bl blk_feat		// VERSION_1 or no disk
	cbnz w0, 8f
	ldr w9, [x19, #0x100]	// capacity, two LE halves
	ldr w10, [x19, #0x104]
	orr x20, x9, x10, lsl #32
	ldr x9, =blk_cap
	str x20, [x9]
	ldr x0, =s_blk
	bl con_puts
	mov x0, x20
	bl con_puthex
	ldr x0, =s_nl
	bl con_puts
	mov x0, x19
	bl blk_q
9:
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret
8:
	ldr x9, =virtio_blk	// no VERSION_1: no disk
	str xzr, [x9]
	b 9b

blk_feat:	// x0 base -> w0 0 ok / 1 reject. Require
	mov w9, #1	// and accept VERSION_1 (bit 32),
	str w9, [x0, #0x14]	// nothing else, then
	ldr w10, [x0, #0x10]	// FEATURES_OK must read
	tbz w10, #0, 8f		// back set
	str wzr, [x0, #0x24]	// sel ALWAYS before the
	str wzr, [x0, #0x20]	// feature access
	str w9, [x0, #0x24]
	str w9, [x0, #0x20]
	mov w9, #0x0b		// ACK|DRIVER|FEATURES_OK
	str w9, [x0, #0x70]
	ldr w10, [x0, #0x70]
	tbz w10, #3, 8f
	mov w0, #0
	ret
8:
	mov w0, #1
	ret

blk_q:		// x0 base: size the queue, lay the ring
	stp x29, x30, [sp, #-16]!	// out, program the
	str wzr, [x0, #0x30]	// addresses, QueueReady,
	ldr w9, [x0, #0x34]	// DRIVER_OK. QueueNumMax:
	cbz w9, 8f
	mov w10, #256		// vq_ring is sized for 256
	cmp w9, w10
	csel w9, w9, w10, lo
	str w9, [x0, #0x38]	// QueueNum = min(max, 256)
	ldr x11, =vq_mask
	sub w12, w9, #1
	str w12, [x11]
	ldr x11, =vq_ring
	add x12, x11, w9, uxtw #4	// avail = ring+16n
	ldr x13, =vq_avail
	str x12, [x13]
	strh wzr, [x12]		// avail.flags/idx: .bss is
	strh wzr, [x12, #2]	// NOT zeroed on every path
	add x12, x12, w9, uxtw #1	// + 2n + 6,
	add x12, x12, #6	// page-aligned
	add x12, x12, #4095
	and x12, x12, #~4095
	ldr x13, =vq_used
	str x12, [x13]
	strh wzr, [x12]		// used.flags/idx
	strh wzr, [x12, #2]
	bl blk_qa		// clen, idx, Num and the
	mov w9, #1		// addresses BEFORE
	str w9, [x0, #0x44]	// QueueReady
	mov w9, #0x0f		// + DRIVER_OK: FEATURES_OK
	str w9, [x0, #0x70]	// stays set (never plain 7)
	ldp x29, x30, [sp], #16
	ret
8:
	ldr x9, =virtio_blk	// unusable: forget the disk
	str xzr, [x9]
	ldp x29, x30, [sp], #16
	ret

blk_qa:		// x0 base: desc/driver/device addresses
	ldr x9, =vq_ring	// as explicit lo/hi pairs,
	str w9, [x0, #0x80]	// plus vq_clen/vq_idx
	lsr x10, x9, #32
	str w10, [x0, #0x84]
	ldr x11, =vq_avail
	ldr x9, [x11]
	str w9, [x0, #0x90]
	lsr x10, x9, #32
	str w10, [x0, #0x94]
	ldr x11, =vq_used
	ldr x9, [x11]
	str w9, [x0, #0xa0]
	lsr x10, x9, #32
	str w10, [x0, #0xa4]
	ldr x11, =vq_mask	// clen = 18n + 6: the
	ldr w9, [x11]		// desc+avail span blk_cl
	add w9, w9, #1		// cleans per request
	add w14, w9, w9, lsl #3
	lsl w14, w14, #1
	add w14, w14, #6
	ldr x13, =vq_clen
	str w14, [x13]
	ldr x13, =vq_idx
	strh wzr, [x13]
	ret

blk_cl:			// x0 addr, x1 len: clean+invalidate
	add x1, x0, x1		// to PoC by cache lines
	bic x0, x0, #63
1:
	dc civac, x0
	add x0, x0, #64
	cmp x0, x1
	b.lo 1b
	dsb sy
	ret

blk_desc:	// x0 sector, w1 type (0 T_IN / 1
	ldr x9, =blk_hdr	// T_OUT): header + the
	str w1, [x9]		// fixed 3-desc chain
	str wzr, [x9, #4]
	str x0, [x9, #8]
	ldr x10, =blk_sts
	mov w11, #0xff
	strb w11, [x10]
	ldr x11, =vq_ring
	str x9, [x11]		// d0: header, device-read
	mov w12, #16
	str w12, [x11, #8]
	mov w12, #1		// NEXT
	strh w12, [x11, #12]
	strh w12, [x11, #14]
	ldr x9, =blk_buf
	str x9, [x11, #16]	// d1: data — the device
	mov w12, #512		// WRITES a read, READS a
	str w12, [x11, #24]	// write: NEXT|WRITE vs NEXT
	mov w12, #3
	mov w13, #1
	cmp w1, #0
	csel w12, w12, w13, eq
	strh w12, [x11, #28]
	mov w12, #2
	strh w12, [x11, #30]
	str x10, [x11, #32]	// d2: status, device-written
	mov w12, #1
	str w12, [x11, #40]
	mov w12, #2		// WRITE
	strh w12, [x11, #44]
	strh wzr, [x11, #46]
	ret

blk_post:	// x0 sector, w1 type (x19 = base):
	stp x29, x30, [sp, #-16]!	// build the request,
	bl blk_desc		// publish it, clean, notify
	ldr x9, =vq_idx
	ldrh w10, [x9]
	ldr x11, =vq_mask
	ldr w11, [x11]
	and w12, w10, w11
	ldr x13, =vq_avail
	ldr x13, [x13]
	add x14, x13, w12, uxtw #1
	strh wzr, [x14, #4]	// ring entry: head desc 0
	add w10, w10, #1
	strh w10, [x9]
	strh w10, [x13, #2]	// publish avail.idx
	ldr x0, =vq_ring
	ldr x1, =vq_clen
	ldr w1, [x1]
	bl blk_cl
	ldr x0, =blk_hdr
	mov x1, #16
	bl blk_cl
	ldr x0, =blk_buf
	mov x1, #512
	bl blk_cl
	ldr x0, =blk_sts
	mov x1, #1
	bl blk_cl
	str wzr, [x19, #0x50]	// notify queue 0
	ldp x29, x30, [sp], #16
	ret

blk_read:	// x0 sector -> w0 0 ok / else err;
	mov w1, #0	// data lands in blk_buf
	b blk_rw

blk_write:	// x0 sector -> w0 0 ok / else err;
	mov w1, #1	// blk_buf's 512 B hit the disk
	b blk_rw

blk_rw:			// x0 sector, w1 type
	stp x29, x30, [sp, #-16]!
	stp x19, x20, [sp, #-16]!
	ldr x9, =virtio_blk
	ldr x19, [x9]
	cbz x19, 8f
	bl blk_post
	ldr x9, =ticks
	ldr x20, [x9]
	add x20, x20, #300	// ~3 s bound
1:
	ldr x0, =vq_used
	ldr x0, [x0]
	mov x1, #4
	bl blk_cl		// invalidate, then load
	ldr x0, =vq_used
	ldr x0, [x0]
	ldrh w9, [x0, #2]
	ldr x10, =vq_idx
	ldrh w10, [x10]
	cmp w9, w10
	b.eq 2f
	ldr x9, =ticks
	ldr x9, [x9]
	cmp x9, x20
	b.lo 1b
8:
	mov w0, #1		// absent or timed out
	b 9f
2:
	ldr x0, =blk_buf	// fresh data + status for
	mov x1, #512		// the caller
	bl blk_cl
	ldr x0, =blk_sts
	mov x1, #1
	bl blk_cl
	ldr x9, =blk_sts
	ldrb w0, [x9]
9:
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

bfill:		// x0 qword: fill blk_buf with 64 of it
	ldr x9, =blk_buf
	add x10, x9, #512
1:
	str x0, [x9], #8
	cmp x9, x10
	b.lo 1b
	ret

bcmp:		// x0 qword -> w0 1 if blk_buf is 64 of
	ldr x9, =blk_buf	// it / 0
	add x10, x9, #512
1:
	ldr x11, [x9], #8
	cmp x11, x0
	b.ne 2f
	cmp x9, x10
	b.lo 1b
	mov w0, #1
	ret
2:
	mov w0, #0
	ret

wblk_check:	// the proof: a pattern written to the
	stp x29, x30, [sp, #-16]!	// LAST sector reads
	stp x19, x20, [sp, #-16]!	// back equal. That
	ldr x9, =virtio_blk	// sector is scratch,
	ldr x9, [x9]		// outside the archive.
	cbz x9, 9f
	ldr x20, =0xb10cda7ab10cda7a
	mov x0, x20
	bl bfill
	ldr x9, =blk_cap
	ldr x19, [x9]
	sub x19, x19, #1
	mov x0, x19
	bl blk_write
	cbnz w0, 9f
	mov x0, #0		// scrub before the re-read
	bl bfill
	mov x0, x19
	bl blk_read
	cbnz w0, 9f
	mov x0, x20
	bl bcmp
	cbz w0, 9f
	ldr x0, =s_wblk
	bl con_puts
9:
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

blk_check:	// the proof: sector 0 is a ustar header
	stp x29, x30, [sp, #-16]!
	ldr x9, =virtio_blk
	ldr x9, [x9]
	cbz x9, 9f
	mov x0, #0
	bl blk_read
	cbnz w0, 9f
	ldr x9, =blk_buf
	add x9, x9, #257	// the "ustar" magic
	ldr w10, [x9]		// (unaligned: fine on
	ldr w11, =0x61747375	// cacheable memory)
	cmp w10, w11
	b.ne 9f
	ldrb w10, [x9, #4]
	cmp w10, #'r'
	b.ne 9f
	ldr x0, =s_disk
	bl con_puts
9:
	ldp x29, x30, [sp], #16
	ret

	.section .rodata
s_blk:	.asciz "PYROXENE BLK m="
s_disk:	.asciz "PYROXENE DISK OK\r\n"
s_wblk:	.asciz "PYROXENE WBLK OK\r\n"
s_nl:	.asciz "\r\n"

	.section .data
	.balign 8
blk_cap:
	.quad 0
vq_avail:
	.quad 0
vq_used:
	.quad 0
vq_clen:
	.long 0
vq_mask:
	.long 0
vq_idx:	.hword 0

	.section .bss
	.balign 4096
vq_ring:
	.skip 12288		// desc+avail+used, size<=256
	.balign 64
blk_hdr:
	.skip 16
	.balign 64
blk_buf:
	.skip 512
	.balign 64
blk_sts:
	.skip 64
