// Pyroxene arm64 serial monitor shell. Polled RX, echo,
// CR ends the line, DEL/BS edits. Commands: help, ticks,
// mem, peek <hex>, poke <hex> <hex>, trap. trap raises
// the deliberate breakpoint (dump-and-park), which is
// also the smoke test's exit path. Never returns.
// word_is: x0 cmd -> w0 1/0, x1 past word. parse_hex:
// x0 ptr -> x0 value, x1 past the number + separator.

	.section .text
	.global shell_run

shell_run:
	ldr x0, =prompt
	bl con_puts
	bl read_line
	bl do_cmd
	b shell_run

read_line:			// fill buf, NUL-terminated
	stp x29, x30, [sp, #-16]!
	stp x19, x20, [sp, #-16]!
	mov x19, #0
	ldr x20, =buf
1:
	bl con_getc		// char in w0
	cmp w0, #0x0d		// CR: done
	b.eq 4f
	cmp w0, #0x7f		// DEL / backspace
	b.eq 2f
	cmp w0, #0x08
	b.eq 2f
	cmp x19, #62		// buffer full: drop
	b.hs 1b
	strb w0, [x20, x19]
	add x19, x19, #1
	bl con_putc		// echo
	b 1b
2:
	cbz x19, 1b
	sub x19, x19, #1
	ldr x0, =bs_seq
	bl con_puts
	b 1b
4:
	strb wzr, [x20, x19]
	ldr x0, =crlf
	bl con_puts
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

word_is:			// x0 cmd -> w0 1/0, x1 rest
	ldr x1, =buf
1:
	ldrb w9, [x0], #1
	cbz w9, 2f
	ldrb w10, [x1], #1
	cmp w9, w10
	b.ne 5f
	b 1b
2:
	ldrb w10, [x1]		// word must end here
	cbz w10, 3f
	cmp w10, #' '
	b.ne 5f
	add x1, x1, #1
3:
	mov w0, #1
	ret
5:
	mov w0, #0
	ret

parse_hex:			// x0 ptr -> x0 value, x1 rest
	mov x1, x0
	mov x0, #0
1:
	ldrb w9, [x1]
	cmp w9, #'0'
	b.lo 9f
	cmp w9, #'9'
	b.ls 2f
	orr w9, w9, #0x20
	cmp w9, #'a'
	b.lo 9f
	cmp w9, #'f'
	b.hi 9f
	sub w9, w9, #('a' - 10)
	b 3f
2:
	sub w9, w9, #'0'
3:
	lsl x0, x0, #4
	orr x0, x0, x9
	add x1, x1, #1
	b 1b
9:
	ldrb w9, [x1]		// swallow one separator
	cmp w9, #' '
	b.ne 8f
	add x1, x1, #1
8:
	ret

do_cmd:
	stp x29, x30, [sp, #-16]!
	stp x19, x20, [sp, #-16]!
	ldr x9, =buf
	ldrb w9, [x9]
	cbz w9, 9f
	ldr x0, =c_help
	bl word_is
	cbz w0, 1f
	ldr x0, =h_txt
	bl con_puts
	b 9f
1:
	ldr x0, =c_ticks
	bl word_is
	cbz w0, 2f
	ldr x9, =ticks
	ldr x0, [x9]
	bl con_puthex
	ldr x0, =crlf
	bl con_puts
	b 9f
2:
	ldr x0, =c_mem
	bl word_is
	cbz w0, 3f
	bl mem_init		// reprint the map
	b 9f
3:
	ldr x0, =c_peek
	bl word_is
	cbz w0, 4f
	mov x0, x1
	bl parse_hex		// peek <hexaddr>: qword
	ldr x0, [x0]
	bl con_puthex
	ldr x0, =crlf
	bl con_puts
	b 9f
4:
	ldr x0, =c_poke
	bl word_is
	cbz w0, 5f
	mov x0, x1
	bl parse_hex		// poke <hexaddr> <hexval>
	mov x19, x0
	mov x0, x1
	bl parse_hex
	str x0, [x19]
	b 9f
5:
	ldr x0, =c_trap
	bl word_is
	cbz w0, 6f
	brk #0			// deliberate: dump and park
	b 9f
6:
	ldr x0, =e_what
	bl con_puts
9:
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

	.section .rodata
prompt:	.asciz "pyx> "
bs_seq:	.asciz "\b \b"
crlf:	.asciz "\r\n"
c_help:	.asciz "help"
c_ticks:
	.asciz "ticks"
c_mem:	.asciz "mem"
c_peek:	.asciz "peek"
c_poke:	.asciz "poke"
c_trap:	.asciz "trap"
e_what:	.asciz "?\r\n"
h_txt:	.asciz "help ticks mem peek <a> poke <a> <v> trap\r\n"

	.section .bss
buf:	.skip 64
