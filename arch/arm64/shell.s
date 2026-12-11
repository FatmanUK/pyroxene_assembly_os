// Pyroxene arm64 serial monitor shell. Polled RX, echo,
// CR ends the line, DEL/BS edits. Commands: help, ticks,
// mem, peek <hex>, poke <hex> <hex>, read <sector>, ps,
// kill <slot>, spawn <sel>, send <slot> <val>, trap.
// trap raises the deliberate
// breakpoint (dump-and-park), which is also the smoke
// test's exit path. Never returns. Dispatch walks ctab
// ((word, handler) pairs) and blr's the handler with x1
// on the arguments. The shell runs on the BSP main
// thread, so spawn/kill keep the pmm single-caller
// contract.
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
	ldr x19, =ctab
1:
	ldr x0, [x19]		// next command word
	cbz x0, 2f
	bl word_is
	cbnz w0, 3f
	add x19, x19, #16
	b 1b
3:
	ldr x9, [x19, #8]	// handler: x1 = arguments
	blr x9
	b 9f
2:
	ldr x0, =e_what
	bl con_puts
9:
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

cmd_help:
	ldr x0, =h_txt
	b con_puts		// tail

cmd_ticks:
	stp x29, x30, [sp, #-16]!
	ldr x9, =ticks
	ldr x0, [x9]
	bl con_puthex
	ldr x0, =crlf
	bl con_puts
	ldp x29, x30, [sp], #16
	ret

cmd_peek:			// peek <hexaddr>: qword
	stp x29, x30, [sp, #-16]!
	mov x0, x1
	bl parse_hex
	ldr x0, [x0]
	bl con_puthex
	ldr x0, =crlf
	bl con_puts
	ldp x29, x30, [sp], #16
	ret

cmd_poke:			// poke <hexaddr> <hexval>
	stp x29, x30, [sp, #-16]!
	stp x19, x20, [sp, #-16]!
	mov x0, x1
	bl parse_hex
	mov x19, x0
	mov x0, x1
	bl parse_hex
	str x0, [x19]
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

cmd_read:		// read <hexsector>: the sector's
	stp x29, x30, [sp, #-16]!	// first qword, or
	mov x0, x1		// the error line
	bl parse_hex
	bl blk_read
	cbnz w0, 1f
	ldr x0, =s_read
	bl con_puts
	ldr x9, =blk_buf
	ldr x0, [x9]
	bl con_puthex
	ldr x0, =crlf
	bl con_puts
	b 9f
1:
	ldr x0, =s_derr
	bl con_puts
9:
	ldp x29, x30, [sp], #16
	ret

cmd_put:	// put <name>: append a one-line file
	stp x29, x30, [sp, #-16]!	// (fixed content);
	mov x0, x1	// no name is the negative test
	ldrb w9, [x0]
	cbz w9, 8f
	ldr x1, =s_note
	mov x2, #17
	bl fs_new
	cbnz w0, 8f
	ldr x0, =s_save
	bl con_puts
	b 9f
8:
	ldr x0, =e_what
	bl con_puts
9:
	ldp x29, x30, [sp], #16
	ret

cmd_write:	// write <hexsector> <hexqword>: fill a
	stp x29, x30, [sp, #-16]!	// sector with the
	stp x19, x20, [sp, #-16]!	// qword and read it
	mov x0, x1	// back — the roundtrip proof, or
	bl parse_hex	// the error line (negative test)
	mov x19, x0		// sector
	mov x0, x1
	bl parse_hex
	mov x20, x0		// pattern
	bl bfill		// x0 = the pattern
	mov x0, x19
	bl blk_write
	cbnz w0, 8f
	mov x0, #0		// scrub before the re-read
	bl bfill
	mov x0, x19
	bl blk_read
	cbnz w0, 8f
	mov x0, x20
	bl bcmp
	cbz w0, 8f
	ldr x0, =s_wrok
	bl con_puts
	b 7f
8:
	ldr x0, =s_derr
	bl con_puts
7:
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

cmd_trap:
	brk #0			// deliberate: dump and park
	ret

cmd_ps:			// slot + state digit per line,
	stp x29, x30, [sp, #-16]!	// then the mark
	stp x19, x20, [sp, #-16]!	// counters
	mov x19, #0
1:
	add w0, w19, #'0'
	bl con_putc
	mov w0, #' '
	bl con_putc
	ldr x9, =state
	ldr w0, [x9, x19, lsl #2]
	add w0, w0, #'0'
	bl con_putc
	ldr x0, =crlf
	bl con_puts
	add x19, x19, #1
	cmp x19, #7
	b.lo 1b
	bl ps_cnts
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

ps_cnts:		// the a/b/c mark counters
	stp x29, x30, [sp, #-16]!
	ldr x0, =s_ca
	bl con_puts
	ldr x9, =cnt_a
	ldr x0, [x9]
	bl con_puthex
	ldr x0, =s_cb
	bl con_puts
	ldr x9, =cnt_b
	ldr x0, [x9]
	bl con_puthex
	ldr x0, =s_cc
	bl con_puts
	ldr x9, =cnt_c
	ldr x0, [x9]
	bl con_puthex
	ldr x0, =crlf
	bl con_puts
	ldp x29, x30, [sp], #16
	ret

cmd_kill:		// kill <slot>, 1-3 only
	stp x29, x30, [sp, #-16]!
	stp x19, x20, [sp, #-16]!
	mov x0, x1
	bl parse_hex
	cmp x0, #1
	b.lo 1f
	cmp x0, #3
	b.hi 1f
	mov x19, x0
	bl kill_wait		// 0: it never settled
	cbnz w0, 2f
1:
	ldr x0, =e_what
	bl con_puts
2:
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

kill_wait:	// x19 slot: bounded — a RUNNING target
	stp x29, x30, [sp, #-16]!	// is off-CPU within
	ldr x9, =ticks			// one tick
	ldr x20, [x9]
	add x20, x20, #100
1:
	msr daifset, #2
	bl slot_lock
	ldr x9, =state
	ldr w10, [x9, x19, lsl #2]
	cmp w10, #1		// READY or WAITING: nobody
	b.eq 2f			// is on its frame
	cmp w10, #4
	b.eq 2f
	ldr x9, =slock
	stlr wzr, [x9]
	msr daifclr, #2
	wfi
	ldr x9, =ticks
	ldr x10, [x9]
	cmp x10, x20
	b.lo 1b
	mov w0, #0		// FREE or stuck: refused
	ldp x29, x30, [sp], #16
	ret
2:
	mov w10, #3		// ZOMBIE under slock
	str w10, [x9, x19, lsl #2]
	ldr x9, =slock
	stlr wzr, [x9]
	msr daifclr, #2
	bl kill_free
	mov w0, #1
	ldp x29, x30, [sp], #16
	ret

kill_free:	// reap_free flushes the slot's ASID and
	stp x29, x30, [sp, #-16]!	// frees its pages
	mov w0, w19
	bl reap_free
	ldr x0, =s_kill
	bl con_puts
	add w0, w19, #'0'
	bl con_putc
	ldr x0, =crlf
	bl con_puts
	ldp x29, x30, [sp], #16
	ret

cmd_spawn:	// spawn <sel>: uloop in the first FREE
	stp x29, x30, [sp, #-16]!	// slot of 1-3,
	stp x19, x20, [sp, #-16]!	// marking cnt <sel>
	stp x21, x22, [sp, #-16]!
	stp x23, x24, [sp, #-16]!
	mov x0, x1
	bl parse_hex
	mov x21, x0		// mktask's x19/x20 seed
	mov x19, #1
1:
	ldr x9, =state
	ldr w10, [x9, x19, lsl #2]	// FREE?
	cbz w10, 2f
	add x19, x19, #1
	cmp x19, #4
	b.lo 1b
	ldr x0, =e_what		// no free slot
	bl con_puts
	b 8f
2:
	ldr x9, =ucode		// the uloop blob, on the
	ldr x20, [x9]		// shared code page
	mov x23, x20
	mov x24, #0
	bl spawn_go
8:
	ldp x23, x24, [sp], #16
	ldp x21, x22, [sp], #16
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

spawn_go:	// x19 slot, x20 entry, x21 seed, x23 code
	stp x29, x30, [sp, #-16]!	// page: build it,
	bl mktask		// READY it, print SPAWNED <n>
	msr daifset, #2
	bl slot_lock
	ldr x9, =state
	mov w10, #1		// READY
	str w10, [x9, x19, lsl #2]
	ldr x9, =slock
	stlr wzr, [x9]
	msr daifclr, #2
	ldr x0, =s_spwn
	bl con_puts
	add w0, w19, #'0'
	bl con_putc
	ldr x0, =crlf
	bl con_puts
	ldp x29, x30, [sp], #16
	ret

zsweep:		// reap any finished rider in slots 1-3:
	stp x29, x30, [sp, #-16]!	// a ZOMBIE otherwise
	stp x19, x20, [sp, #-16]!	// pins its slot
	mov x19, #1	// forever. BSP main thread — the
1:			// boot reaper's own freeing path
	ldr x9, =state	// (the ASID tlbi rides reap_free).
	ldr w10, [x9, x19, lsl #2]
	cmp w10, #3
	b.ne 2f
	mov w0, w19
	bl reap_free
2:
	add x19, x19, #1
	cmp x19, #4
	b.lo 1b
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

cmd_run:	// run <file>: a disk program in the first
	stp x29, x30, [sp, #-16]!	// FREE slot of 1-3,
	stp x19, x20, [sp, #-16]!	// finished riders
	stp x21, x22, [sp, #-16]!	// reaped first so
	stp x23, x24, [sp, #-16]!	// run is repeatable
	mov x22, x1		// the <file> argument
	bl zsweep
	mov x19, #1
1:
	ldr x9, =state		// a FREE slot BEFORE the
	ldr w10, [x9, x19, lsl #2]	// load (load-first
	cbz w10, 2f		// would leak the page)
	add x19, x19, #1
	cmp x19, #4
	b.lo 1b
	b 8f			// no free slot
2:
	mov x0, x22
	bl fs_load
	cbz x0, 8f		// missing / too big / no pmm
	mov x24, x0		// the loaded pages...
	ldr x23, =plist
	ldr x20, =0x4000000000	// ...entered at UBASE
	mov x21, #0
	bl spawn_go
	b 7f
8:
	ldr x0, =e_what
	bl con_puts
7:
	ldp x23, x24, [sp], #16
	ldp x21, x22, [sp], #16
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

cmd_send:	// send <slot> <hexval>: one word into a
	stp x29, x30, [sp, #-16]!	// task's mailbox
	stp x19, x20, [sp, #-16]!
	mov x0, x1
	bl parse_hex
	mov x19, x0
	mov x0, x1
	bl parse_hex
	mov x1, x0
	mov x0, x19
	bl ksend
	cbnz w0, 1f
	ldr x0, =s_sent
	b 2f
1:
	ldr x0, =e_what		// bad slot, dead, or busy
2:
	bl con_puts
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
c_ps:	.asciz "ps"
c_kill:	.asciz "kill"
c_spawn:
	.asciz "spawn"
s_ca:	.asciz "cnt a="
s_cb:	.asciz " b="
s_cc:	.asciz " c="
s_kill:	.asciz "PYROXENE KILLED "
s_spwn:	.asciz "PYROXENE SPAWNED "
s_sent:	.asciz "PYROXENE SENT\r\n"
c_send:	.asciz "send"
c_run:	.asciz "run"
c_date:	.asciz "date"
e_what:	.asciz "?\r\n"
h_txt:	.asciz "help ticks date mem peek <a> poke <a> <v> read <s> write <s> <v> ls cat <f> put <f> ps kill <n> spawn <n> run <f> send <n> <v> trap\r\n"
c_read:	.asciz "read"
c_writ:	.asciz "write"
c_ls:	.asciz "ls"
c_cat:	.asciz "cat"
s_read:	.asciz "PYROXENE READ "
s_wrok:	.asciz "PYROXENE WRITE OK\r\n"
s_derr:	.asciz "PYROXENE DISK ERR\r\n"
c_put:	.asciz "put"
s_note:	.asciz "PYROXENE NOTE OK\n"
s_save:	.asciz "PYROXENE SAVED OK\r\n"
	.balign 8
ctab:	.quad c_help, cmd_help	// (word, handler) pairs;
	.quad c_ticks, cmd_ticks	// mem reprints the
	.quad c_mem, mem_init		// map
	.quad c_peek, cmd_peek
	.quad c_poke, cmd_poke
	.quad c_read, cmd_read
	.quad c_writ, cmd_write
	.quad c_put, cmd_put
	.quad c_ls, cmd_ls
	.quad c_cat, cmd_cat
	.quad c_ps, cmd_ps
	.quad c_kill, cmd_kill
	.quad c_spawn, cmd_spawn
	.quad c_run, cmd_run
	.quad c_send, cmd_send
	.quad c_date, cmd_date
	.quad c_trap, cmd_trap
	.quad 0

	.section .bss
buf:	.skip 64
