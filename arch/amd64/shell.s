// Pyroxene amd64 serial monitor shell. Polled RX, echo,
// CR ends the line, DEL/BS edits. Commands: help, ticks,
// mem, peek <hex>, poke <hex> <hex>, read <sector>, ps,
// kill <slot>, spawn <sel>, send <slot> <val>, trap.
// trap raises the deliberate
// breakpoint (dump-and-halt), which is also the smoke
// test's exit path. Never returns. Dispatch walks ctab
// ((word, handler) pairs); word_is leaves %rsi on the
// arguments. The shell runs on the BSP main thread, so
// spawn/kill keep the pmm single-caller contract.

	.code64
	.section .text
	.global shell_run

shell_run:
	leaq prompt(%rip), %rsi
	call con_puts
	call read_line
	call do_cmd
	jmp shell_run

read_line:			// fill buf, NUL-terminated
	xorl %edi, %edi
1:
	call con_getc		// char in %al
	cmpb $0x0d, %al		// CR: done
	je 4f
	cmpb $0x7f, %al		// DEL / backspace
	je 2f
	cmpb $0x08, %al
	je 2f
	cmpl $62, %edi		// buffer full: drop
	jae 1b
	leaq buf(%rip), %rdx
	movb %al, (%rdx,%rdi)
	movb %al, %bl
	call con_putc		// echo
	incl %edi
	jmp 1b
2:
	testl %edi, %edi
	jz 1b
	decl %edi
	leaq bs_seq(%rip), %rsi
	call con_puts
	jmp 1b
4:
	leaq buf(%rip), %rdx
	movb $0, (%rdx,%rdi)
	leaq crlf(%rip), %rsi
	call con_puts
	ret

word_is:			// %rax cmd -> %al 1/0,
	leaq buf(%rip), %rdx	// %rsi past word + space
1:
	movb (%rax), %cl
	testb %cl, %cl
	jz 2f
	cmpb (%rdx), %cl
	jne 5f
	incq %rax
	incq %rdx
	jmp 1b
2:
	movb (%rdx), %cl	// word must end here
	testb %cl, %cl
	jz 3f
	cmpb $' ', %cl
	jne 5f
	incq %rdx
3:
	movq %rdx, %rsi
	movb $1, %al
	ret
5:
	xorb %al, %al
	ret

parse_hex:			// %rsi -> %rax value, %rsi on
	xorq %rax, %rax
1:
	movb (%rsi), %cl
	cmpb $'0', %cl
	jb 9f
	cmpb $'9', %cl
	jbe 2f
	orb $0x20, %cl
	cmpb $'a', %cl
	jb 9f
	cmpb $'f', %cl
	ja 9f
	subb $('a' - 10), %cl
	jmp 3f
2:
	subb $'0', %cl
3:
	shlq $4, %rax
	movzbq %cl, %rdx
	orq %rdx, %rax
	incq %rsi
	jmp 1b
9:
	cmpb $' ', (%rsi)	// swallow one separator
	jne 8f
	incq %rsi
8:
	ret

do_cmd:
	cmpb $0, buf(%rip)
	je 9f
	leaq ctab(%rip), %rbp
1:
	movq (%rbp), %rax	// next command word
	testq %rax, %rax
	jz 2f
	call word_is
	testb %al, %al
	jnz 3f
	addq $16, %rbp
	jmp 1b
3:
	jmp *8(%rbp)		// tail: %rsi = arguments
2:
	leaq e_what(%rip), %rsi
	call con_puts
9:
	ret

cmd_help:
	leaq h_txt(%rip), %rsi
	call con_puts
	ret

cmd_ticks:
	movl ticks(%rip), %eax
	call con_puthex
	leaq crlf(%rip), %rsi
	call con_puts
	ret

cmd_peek:			// peek <hexaddr>: qword
	call parse_hex
	movq (%rax), %rax
	call con_puthex
	leaq crlf(%rip), %rsi
	call con_puts
	ret

cmd_poke:			// poke <hexaddr> <hexval>
	call parse_hex
	movq %rax, %rdi
	call parse_hex
	movq %rax, (%rdi)
	ret

cmd_read:		// read <hexsector>: the sector's
	call parse_hex		// first qword, or the error
	movq %rax, %rdi		// line (negative test)
	call blk_read
	testl %eax, %eax
	jnz 1f
	leaq s_read(%rip), %rsi
	call con_puts
	movq blk_buf(%rip), %rax
	call con_puthex
	leaq crlf(%rip), %rsi
	call con_puts
	ret
1:
	leaq s_derr(%rip), %rsi
	call con_puts
	ret

cmd_put:	// put <name>: append a one-line file
	cmpb $0, (%rsi)	// (fixed content) to the archive;
	jz 8f		// no name is the negative test
	leaq s_note(%rip), %rdi
	movl $17, %edx
	call fs_new
	testl %eax, %eax
	jnz 8f
	leaq s_save(%rip), %rsi
	call con_puts
	ret
8:
	leaq e_what(%rip), %rsi
	call con_puts
	ret

cmd_write:	// write <hexsector> <hexqword>: fill a
	pushq %rbp	// sector with the qword and read it
	pushq %r12	// back — the roundtrip proof, or
	call parse_hex	// the error line (negative test)
	movq %rax, %rbp		// sector
	call parse_hex
	movq %rax, %r12		// pattern
	call bfill		// %rax = the pattern
	movq %rbp, %rdi
	call blk_write
	testl %eax, %eax
	jnz 8f
	xorl %eax, %eax		// scrub before the re-read
	call bfill
	movq %rbp, %rdi
	call blk_read
	testl %eax, %eax
	jnz 8f
	movq %r12, %rax
	call bcmp
	testl %eax, %eax
	jz 8f
	leaq s_wrok(%rip), %rsi
	call con_puts
	jmp 7f
8:
	leaq s_derr(%rip), %rsi
	call con_puts
7:
	popq %r12
	popq %rbp
	ret

cmd_trap:
	int3			// deliberate: dump and halt
	ret

cmd_ps:			// slot + state digit per line,
	pushq %rbp	// then the mark counters
	xorl %ebp, %ebp
1:
	leal '0'(%rbp), %ebx
	call con_putc
	movb $' ', %bl
	call con_putc
	leaq state(%rip), %rax
	movl (%rax,%rbp,4), %eax
	leal '0'(%rax), %ebx
	call con_putc
	leaq crlf(%rip), %rsi
	call con_puts
	incl %ebp
	cmpl $7, %ebp
	jb 1b
	popq %rbp
	jmp ps_cnts

ps_cnts:		// the a/b/c mark counters
	leaq s_ca(%rip), %rsi
	call con_puts
	movl cnt_a(%rip), %eax
	call con_puthex
	leaq s_cb(%rip), %rsi
	call con_puts
	movl cnt_b(%rip), %eax
	call con_puthex
	leaq s_cc(%rip), %rsi
	call con_puts
	movl cnt_c(%rip), %eax
	call con_puthex
	leaq crlf(%rip), %rsi
	jmp con_puts

cmd_kill:		// kill <slot> (1-3): bounded wait —
	call parse_hex	// a RUNNING target is off-CPU
	cmpq $1, %rax	// within one tick
	jb 9f
	cmpq $3, %rax
	ja 9f
	pushq %rbp
	movq %rax, %rbp
	movl ticks(%rip), %edx
	addl $100, %edx
1:
	cli
	call slot_lock
	leaq state(%rip), %rax
	movl (%rax,%rbp,4), %ecx
	cmpl $1, %ecx		// READY or WAITING: nobody
	je 2f			// is on its frame
	cmpl $4, %ecx
	je 2f
	movl $0, slock(%rip)
	sti
	hlt
	cmpl %edx, ticks(%rip)
	jb 1b
	popq %rbp		// FREE or stuck: refused
9:
	leaq e_what(%rip), %rsi
	jmp con_puts
2:
	movl $3, (%rax,%rbp,4)	// ZOMBIE under slock
	movl $0, slock(%rip)
	sti
	jmp kill_free

kill_free:	// flush everywhere, free, say so
	call tlb_shoot
	movl %ebp, %edi
	call reap_free
	leaq s_kill(%rip), %rsi
	call con_puts
	leal '0'(%rbp), %ebx
	call con_putc
	leaq crlf(%rip), %rsi
	call con_puts
	popq %rbp
	ret

cmd_spawn:		// spawn <sel>: uloop in the first
	call parse_hex	// FREE slot of 1-3, marking the
	pushq %rbp	// <sel> counter
	pushq %rbx
	pushq %r12
	pushq %r13
	pushq %r15
	movq %rax, %r13		// mktask's %r12 seed
	movl $1, %ebx
1:
	leaq state(%rip), %rax
	cmpl $0, (%rax,%rbx,4)	// FREE?
	je 2f
	incl %ebx
	cmpl $4, %ebx
	jb 1b
	leaq e_what(%rip), %rsi	// no free slot
	call con_puts
	jmp 8f
2:
	movq ucode(%rip), %rbp	// the uloop blob, on the
	movq %rbp, %r12		// shared code page
	xorl %r15d, %r15d
	call spawn_go
8:
	popq %r15
	popq %r13
	popq %r12
	popq %rbx
	popq %rbp
	ret

spawn_go:	// %ebx slot, %rbp entry, %r13 seed, %r12
	call mktask	// code page: build it, READY it,
	cli		// print SPAWNED <slot>
	call slot_lock
	leaq state(%rip), %rax
	movl $1, (%rax,%rbx,4)	// READY
	movl $0, slock(%rip)
	sti
	movl %ebx, %ebp		// con_puts clobbers %rbx:
	leaq s_spwn(%rip), %rsi	// the digit waits in a
	call con_puts		// preserved register
	leal '0'(%rbp), %ebx
	call con_putc
	leaq crlf(%rip), %rsi
	jmp con_puts		// tail

zsweep:		// reap any finished rider in slots 1-3:
	pushq %rbx	// a ZOMBIE otherwise pins its slot
	movl $1, %ebx	// forever. BSP main thread — the
1:			// boot reaper's own freeing path.
	leaq state(%rip), %rax
	cmpl $3, (%rax,%rbx,4)
	jne 2f
	call tlb_shoot
	movl %ebx, %edi
	call reap_free
2:
	incl %ebx
	cmpl $4, %ebx
	jb 1b
	popq %rbx
	ret

cmd_run:	// run <file>: a disk program in the first
	pushq %rbp	// FREE slot of 1-3, finished riders
	pushq %rbx	// reaped first so run is repeatable
	pushq %r12
	pushq %r13
	pushq %r15
	movq %rsi, %rbp		// the <file> argument
	call zsweep
	movl $1, %ebx
1:
	leaq state(%rip), %rax	// a FREE slot BEFORE the
	cmpl $0, (%rax,%rbx,4)	// load (load-first would
	je 2f			// leak the page)
	incl %ebx
	cmpl $4, %ebx
	jb 1b
	jmp 8f			// no free slot
2:
	movq %rbp, %rsi
	call fs_load
	testq %rax, %rax
	jz 8f			// missing / too big / no pmm
	movq %rax, %r15		// the loaded pages...
	leaq plist(%rip), %r12
	movabsq $0x4000000000, %rbp	// ...entered at UBASE
	xorl %r13d, %r13d
	call spawn_go
	jmp 7f
8:
	leaq e_what(%rip), %rsi
	call con_puts
7:
	popq %r15
	popq %r13
	popq %r12
	popq %rbx
	popq %rbp
	ret

cmd_send:	// send <slot> <hexval>: one word into a
	call parse_hex		// task's mailbox
	movq %rax, %rdi
	call parse_hex
	movq %rax, %rsi
	call ksend
	testl %eax, %eax
	jz 1f
	leaq e_what(%rip), %rsi	// bad slot, dead, or busy
	jmp con_puts
1:
	leaq s_sent(%rip), %rsi
	jmp con_puts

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
c_date:	.asciz "date"
c_run:	.asciz "run"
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
	.quad c_mem, mem_init		// E820 map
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
