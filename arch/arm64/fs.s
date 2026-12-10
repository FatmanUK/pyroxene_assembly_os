// Pyroxene arm64 read-only ustar filesystem over
// blk_read. The data disk is a POSIX ustar archive:
// 512-byte headers (name asciz at 0, size as octal text
// at 124, magic "ustar" at 257), the file data in the
// following 512-byte blocks, the archive ended by a zero
// block. The walk is sequential — no FAT, no index — and
// bounded: the zero block, a short read or the device's
// IOERR past capacity all stop it. Shell commands: ls
// (name + hex size per line), cat <name> (contents,
// LF -> CRLF). fs_check is the boot proof: it cats
// boot.txt, whose content IS the "PYROXENE FS OK" line.
// fs_load is the program loader: one file into up to 4
// fresh pmm pages (plist; zeroed, non-contiguous,
// D/I-coherent), the task-owned code pages of an exec'd
// task, mapped consecutively at UBASE. BSP main thread
// only (the blk + pmm contracts).

	.section .text
	.global fs_check, cmd_ls, cmd_cat, fs_load

fs_hdr:			// x0 header sector -> w0 0 a
	stp x29, x30, [sp, #-16]!	// valid header /
	bl blk_read		// 1 end or error
	cbnz w0, 8f
	ldr x9, =blk_buf
	ldrb w10, [x9]
	cbz w10, 8f		// zero block: archive end
	add x9, x9, #257
	ldr w10, [x9]		// "usta" (unaligned: fine
	ldr w11, =0x61747375	// on cacheable memory)
	cmp w10, w11
	b.ne 8f
	ldrb w10, [x9, #4]
	cmp w10, #'r'
	b.ne 8f
	mov w0, #0
	b 9f
8:
	mov w0, #1
9:
	ldp x29, x30, [sp], #16
	ret

fs_size:		// the octal size field -> x0
	ldr x9, =blk_buf
	add x9, x9, #124
	mov x0, #0
	mov w10, #12
1:
	ldrb w11, [x9], #1
	sub w11, w11, #'0'
	cmp w11, #7		// NUL or space ends it
	b.hi 2f
	lsl x0, x0, #3
	add x0, x0, w11, uxtw
	sub w10, w10, #1
	cbnz w10, 1b
2:
	ret

fs_name:		// x0 arg vs the header name ->
	ldr x9, =blk_buf	// w0 0 equal / 1 not
1:
	ldrb w10, [x9], #1
	ldrb w11, [x0], #1
	cmp w11, #' '		// the arg ends at NUL or
	b.ne 2f			// a separating space
	mov w11, #0
2:
	cmp w10, w11
	b.ne 8f
	cbnz w10, 1b
	mov w0, #0
	ret
8:
	mov w0, #1
	ret

fs_put:			// print blk_buf[0..x0), LF->CRLF
	stp x29, x30, [sp, #-16]!
	stp x19, x20, [sp, #-16]!
	mov x19, x0		// end
	mov x20, #0		// cursor
1:
	cmp x20, x19
	b.hs 9f
	ldr x9, =blk_buf
	ldrb w0, [x9, x20]
	cmp w0, #10
	b.ne 2f
	mov w0, #13
	bl con_putc
	mov w0, #10
2:
	bl con_putc
	add x20, x20, #1
	b 1b
9:
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

cmd_ls:			// walk the headers: name + size
	stp x29, x30, [sp, #-16]!
	stp x19, x20, [sp, #-16]!
	mov x19, #0		// header sector
1:
	mov x0, x19
	bl fs_hdr
	cbnz w0, 9f
	ldr x0, =blk_buf	// the name (asciz field)
	bl con_puts
	mov w0, #' '
	bl con_putc
	bl fs_size
	mov x20, x0		// keep the size
	bl con_puthex
	ldr x0, =f_nl
	bl con_puts
	add x20, x20, #511	// advance past the data
	lsr x20, x20, #9
	add x19, x19, x20
	add x19, x19, #1
	b 1b
9:
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

fs_find:	// x0 name -> w0 0 found (x1 first data
	stp x29, x30, [sp, #-16]!	// sector, x2 size)
	stp x19, x20, [sp, #-16]!	// / 1 not. Leaves
	mov x20, x0		// the HEADER in blk_buf.
	mov x19, #0		// header sector
1:
	mov x0, x19
	bl fs_hdr
	cbnz w0, 8f		// end: not found
	mov x0, x20
	bl fs_name
	cbz w0, 2f
	bl fs_size		// no match: skip the data
	add x0, x0, #511
	lsr x0, x0, #9
	add x19, x19, x0
	add x19, x19, #1
	b 1b
2:
	bl fs_size
	mov x2, x0
	add x1, x19, #1		// first data sector
	mov w0, #0
	b 9f
8:
	mov w0, #1
9:
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

cmd_cat:		// cat <name>: the contents, or ?
	stp x29, x30, [sp, #-16]!
	stp x19, x20, [sp, #-16]!
	str x21, [sp, #-16]!
	mov x0, x1		// the <name> argument
	bl fs_find
	cbnz w0, 8f
	mov x19, x1		// data sector
	mov x20, x2		// remaining bytes
3:
	cbz x20, 9f
	mov x0, x19
	bl blk_read
	cbnz w0, 8f
	mov x21, #512		// chunk = min(512, left)
	cmp x20, x21
	csel x21, x20, x21, lo
	sub x20, x20, x21
	mov x0, x21
	bl fs_put
	add x19, x19, #1
	b 3b
8:
	ldr x0, =e_nof
	bl con_puts
9:
	ldr x21, [sp], #16
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

fs_load:	// x0 name -> x0 the page count (the
	stp x29, x30, [sp, #-16]!	// zeroed pages in
	stp x19, x20, [sp, #-16]!	// plist, to run at
	stp x21, x22, [sp, #-16]!	// UBASE), or 0:
	bl fs_find		// missing, > 16 KiB, pmm full,
	cbnz w0, 8f		// read error. BSP main thread
	mov x9, #16384		// only.
	cmp x2, x9
	b.hi 8f
	mov x19, x1		// first data sector
	add x20, x2, #511
	lsr x20, x20, #9	// whole sectors (ustar pads
	add x21, x2, #4095	// data blocks with zeros)
	lsr x21, x21, #12	// pages
	mov x22, #0		// allocated so far
1:
	cmp x22, x21
	b.hs 2f
	bl fs_pg		// a zeroed page: pmm pages
	cbz x0, 7f		// are NOT zeroed at alloc
	add x22, x22, #1
	b 1b
2:
	bl fs_rdin
	cbnz w0, 7f
	bl fs_ic		// D/I coherence per page
	mov x0, x21		// loaded: the page count
	b 9f
7:
	cbz x22, 8f		// unwind what was allocated
	sub x22, x22, #1
	ldr x9, =plist
	ldr x0, [x9, x22, lsl #3]
	bl pmm_free
	b 7b
8:
	mov x0, #0
9:
	ldp x21, x22, [sp], #16
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

fs_pg:		// internal: a zeroed page into
	stp x29, x30, [sp, #-16]!	// plist[x22] -> x0
	bl pmm_alloc			// (0 = full)
	cbz x0, 9f
	ldr x9, =plist
	str x0, [x9, x22, lsl #3]
	mov x10, x0
	mov x11, #512
1:
	str xzr, [x10], #8
	subs x11, x11, #1
	b.ne 1b
9:
	ldp x29, x30, [sp], #16
	ret

fs_rdin:	// internal: x20 sectors from x19 into the
	stp x29, x30, [sp, #-16]!	// plist pages ->
	stp x23, x24, [sp, #-16]!	// w0 0 ok / 1 read
	mov x23, #0	// error (fs_load's registers).
1:
	cmp x23, x20
	b.hs 9f
	add x0, x19, x23
	bl blk_read
	cbnz w0, 8f
	lsr x9, x23, #3		// dst = plist[s/8] +
	ldr x10, =plist		// (s%8)*512
	ldr x10, [x10, x9, lsl #3]
	and x9, x23, #7
	add x10, x10, x9, lsl #9
	ldr x9, =blk_buf
	mov x11, #512
2:
	ldr x12, [x9], #8
	str x12, [x10], #8
	subs x11, x11, #8
	b.ne 2b
	add x23, x23, #1
	b 1b
8:
	mov w0, #1
	b 10f
9:
	mov w0, #0
10:
	ldp x23, x24, [sp], #16
	ldp x29, x30, [sp], #16
	ret

fs_ic:		// internal: ucache every loaded page
	stp x29, x30, [sp, #-16]!	// (x21 pages in
	stp x23, x24, [sp, #-16]!	// plist) before EL0
	mov x23, #0			// runs them
1:
	cmp x23, x21
	b.hs 9f
	ldr x9, =plist
	ldr x0, [x9, x23, lsl #3]
	mov x1, #4096
	bl ucache
	add x23, x23, #1
	b 1b
9:
	ldp x23, x24, [sp], #16
	ldp x29, x30, [sp], #16
	ret

fs_check:	// boot proof: cat boot.txt — its content
	ldr x9, =virtio_blk	// IS the FS OK line
	ldr x9, [x9]
	cbz x9, 9f
	ldr x1, =f_boot
	b cmd_cat		// tail
9:
	ret

	.section .rodata
f_boot:	.asciz "boot.txt"
e_nof:	.asciz "?\r\n"
f_nl:	.asciz "\r\n"

	.section .data
	.global plist		// fs_load's page list (BSP
	.balign 8		// main thread, like blk_buf)
plist:	.quad 0, 0, 0, 0
