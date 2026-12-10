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
// BSP main thread only (the blk contract).

	.section .text
	.global fs_check, cmd_ls, cmd_cat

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

cmd_cat:		// cat <name>: the contents, or ?
	stp x29, x30, [sp, #-16]!
	stp x19, x20, [sp, #-16]!
	stp x21, x22, [sp, #-16]!
	mov x21, x1		// the <name> argument
	mov x19, #0		// header sector
1:
	mov x0, x19
	bl fs_hdr
	cbnz w0, 8f		// end: not found
	mov x0, x21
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
	mov x20, x0		// remaining bytes
	add x19, x19, #1	// first data sector
3:
	cbz x20, 9f
	mov x0, x19
	bl blk_read
	cbnz w0, 8f
	mov x22, #512		// chunk = min(512, left)
	cmp x20, x22
	csel x22, x20, x22, lo
	sub x20, x20, x22
	mov x0, x22
	bl fs_put
	add x19, x19, #1
	b 3b
8:
	ldr x0, =e_nof
	bl con_puts
9:
	ldp x21, x22, [sp], #16
	ldp x19, x20, [sp], #16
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
