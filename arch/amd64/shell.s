// Pyroxene amd64 serial monitor shell. Polled RX, echo,
// CR ends the line, DEL/BS edits. Commands: help, ticks,
// mem, peek <hex>, poke <hex> <hex>, trap. trap raises
// the deliberate breakpoint (dump-and-halt), which is
// also the smoke test's exit path. Never returns.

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
	leaq c_help(%rip), %rax
	call word_is
	testb %al, %al
	jnz cmd_help
	leaq c_ticks(%rip), %rax
	call word_is
	testb %al, %al
	jnz cmd_ticks
	leaq c_mem(%rip), %rax
	call word_is
	testb %al, %al
	jnz mem_init		// tail call: reprint the map
	leaq c_peek(%rip), %rax
	call word_is
	testb %al, %al
	jnz cmd_peek
	leaq c_poke(%rip), %rax
	call word_is
	testb %al, %al
	jnz cmd_poke
	leaq c_trap(%rip), %rax
	call word_is
	testb %al, %al
	jnz cmd_trap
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

cmd_trap:
	int3			// deliberate: dump and halt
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
