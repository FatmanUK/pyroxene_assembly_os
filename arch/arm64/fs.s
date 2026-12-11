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
// task, mapped consecutively at UBASE. fs_new (M42)
// appends a file: header with a REAL checksum (host tar
// verifies it; fs_hdr never does) + one data sector +
// the two zero end blocks, all staged in blk_buf
// strictly AFTER the walk's last read — content must NOT
// alias blk_buf. put_check creates note.txt whose
// content IS the PUT OK line. BSP main thread only (the
// blk + pmm contracts).

	.section .text
	.global fs_check, cmd_ls, cmd_cat, fs_load
	.global fs_new, put_check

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

fs_oct:		// x0 val, x1 dst, w2 digits: zero-
	add x1, x1, w2, uxtw	// padded octal text, no
1:				// terminator
	and w9, w0, #7
	add w9, w9, #'0'
	sub x1, x1, #1
	strb w9, [x1]
	lsr x0, x0, #3
	subs w2, w2, #1
	b.ne 1b
	ret

fs_end:		// -> x0 the append slot (the first
	stp x29, x30, [sp, #-16]!	// end-of-archive
	str x19, [sp, #-16]!	// sector) or -1: error,
	mov x19, #0		// corrupt, past capacity
1:
	mov x0, x19
	bl fs_hdr
	cbnz w0, 2f
	bl fs_size		// a file: skip its data
	add x0, x0, #511
	add x19, x19, x0, lsr #9
	add x19, x19, #1
	b 1b
2:
	mov x0, x19		// end OR error: re-read to
	bl blk_read		// tell them apart — a bad
	cbnz w0, 8f		// magic mid-archive is
	ldr x9, =blk_buf	// corrupt, refuse to append
	ldrb w9, [x9]
	cbnz w9, 8f
	mov x0, x19
	b 9f
8:
	mov x0, #-1
9:
	ldr x19, [sp], #16
	ldp x29, x30, [sp], #16
	ret

fs_sum:		// internal: the ustar checksum — sum the
	stp x29, x30, [sp, #-16]!	// header with the
	ldr x9, =blk_buf	// field as 8 spaces, then
	mov w10, #' '		// "%06o\0 " into it
	mov w11, #8
1:
	add x12, x9, x11
	strb w10, [x12, #147]
	subs w11, w11, #1
	b.ne 1b
	mov x0, #0
	mov w11, #0
2:
	ldrb w12, [x9, w11, uxtw]
	add x0, x0, x12
	add w11, w11, #1
	cmp w11, #512
	b.lo 2b
	add x1, x9, #148
	mov w2, #6
	bl fs_oct
	ldr x9, =blk_buf
	strb wzr, [x9, #154]
	mov w10, #' '
	strb w10, [x9, #155]
	ldp x29, x30, [sp], #16
	ret

fs_mkhdr:	// internal (fs_new's regs): a valid ustar
	stp x29, x30, [sp, #-16]!	// header for the
	mov x0, #0			// file in blk_buf
	bl bfill
	ldr x9, =blk_buf
	mov x10, x19		// the name, NUL or space
1:				// ended (fs_name's rule)
	ldrb w11, [x10], #1
	cmp w11, #' '
	b.eq 2f
	cbz w11, 2f
	strb w11, [x9], #1
	b 1b
2:
	mov x0, #420		// mode 0644; uid/gid 0
	ldr x1, =blk_buf+100
	mov w2, #7
	bl fs_oct
	mov x0, #0
	ldr x1, =blk_buf+108
	mov w2, #7
	bl fs_oct
	mov x0, #0
	ldr x1, =blk_buf+116
	mov w2, #7
	bl fs_oct
	mov x0, x21		// size; mtime 0
	ldr x1, =blk_buf+124
	mov w2, #11
	bl fs_oct
	mov x0, #0
	ldr x1, =blk_buf+136
	mov w2, #11
	bl fs_oct
	ldr x9, =blk_buf
	mov w10, #'0'		// typeflag
	strb w10, [x9, #156]
	add x12, x9, #257	// magic/version offsets are
	ldr w10, =0x61747375	// unencodable as scaled
	str w10, [x12]		// immediates: "ustar" (+ the
	mov w10, #'r'		// NUL bfill left) and "00"
	strb w10, [x12, #4]
	mov w10, #0x3030
	add x12, x9, #263
	strh w10, [x12]
	ldp x29, x30, [sp], #16
	b fs_sum		// tail: the checksum

fs_wdat:	// internal (fs_new's regs): the content
	stp x29, x30, [sp, #-16]!	// sector, then the
	mov x0, #0	// two zero blocks that end the
	bl bfill	// archive -> w0
	ldr x9, =blk_buf
	mov x10, x20
	mov x11, x21
	cbz x11, 2f
1:
	ldrb w12, [x10], #1
	strb w12, [x9], #1
	subs x11, x11, #1
	b.ne 1b
2:
	add x0, x22, #1
	bl blk_write
	cbnz w0, 9f
	mov x0, #0
	bl bfill
	add x0, x22, #2
	bl blk_write
	cbnz w0, 9f
	add x0, x22, #3
	bl blk_write
9:
	ldp x29, x30, [sp], #16
	ret

fs_new:		// x0 name, x1 content (NOT blk_buf), x2
	stp x29, x30, [sp, #-16]!	// len <= 512: append
	stp x19, x20, [sp, #-16]!	// the file -> w0 0
	stp x21, x22, [sp, #-16]!	// ok / 1. BSP main
	mov x19, x0		// thread only.
	mov x20, x1
	mov x21, x2
	ldr x9, =virtio_blk
	ldr x9, [x9]
	cbz x9, 8f
	ldrb w9, [x19]		// empty name
	cbz w9, 8f
	mov x9, #512		// one data sector max
	cmp x21, x9
	b.hi 8f
	bl fs_end
	tbnz x0, #63, 8f
	mov x22, x0		// slot: hdr+data+2 zero
	add x0, x0, #4		// blocks must stay below
	ldr x9, =blk_cap	// the wblk scratch sector
	ldr x9, [x9]		// (blk_cap-1)
	cmp x0, x9
	b.hs 8f
	bl fs_mkhdr
	mov x0, x22
	bl blk_write
	cbnz w0, 8f
	bl fs_wdat
	cbnz w0, 8f
	mov w0, #0
	b 9f
8:
	mov w0, #1
9:
	ldp x21, x22, [sp], #16
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

put_check:	// boot proof: create note.txt, whose
	stp x29, x30, [sp, #-16]!	// content IS the PUT
	ldr x9, =virtio_blk	// OK line, then cat it. A
	ldr x9, [x9]		// persisted image already
	cbz x9, 9f		// has one: skip the write
	ldr x0, =f_note		// (idempotent re-boot)
	bl fs_find
	cbz w0, 1f
	ldr x0, =f_note
	ldr x1, =s_putc
	mov x2, #16
	bl fs_new
	cbnz w0, 9f
1:
	ldr x1, =f_note
	ldp x29, x30, [sp], #16
	b cmd_cat		// tail
9:
	ldp x29, x30, [sp], #16
	ret

	.section .rodata
f_boot:	.asciz "boot.txt"
f_note:	.asciz "note.txt"
s_putc:	.asciz "PYROXENE PUT OK\n"
e_nof:	.asciz "?\r\n"
f_nl:	.asciz "\r\n"

	.section .data
	.global plist		// fs_load's page list (BSP
	.balign 8		// main thread, like blk_buf)
plist:	.quad 0, 0, 0, 0
