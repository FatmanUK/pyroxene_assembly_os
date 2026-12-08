// Pyroxene x86 serial monitor shell. Polled RX, echo,
// CR ends the line, DEL/BS edits. Commands: help, ticks,
// mem, peek <hex>, poke <hex> <hex>, trap. trap raises
// the deliberate breakpoint (dump-and-halt), which is
// also the smoke test's exit path. Never returns.

	.code32
	.section .text
	.global shell_run

shell_run:
	movl $prompt, %esi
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
	movb %al, buf(%edi)
	movb %al, %bl
	call con_putc		// echo
	incl %edi
	jmp 1b
2:
	testl %edi, %edi
	jz 1b
	decl %edi
	movl $bs_seq, %esi
	call con_puts
	jmp 1b
4:
	movb $0, buf(%edi)
	movl $crlf, %esi
	call con_puts
	ret

word_is:			// %eax cmd -> %al 1/0,
	movl $buf, %edx		// %esi past word + space
1:
	movb (%eax), %cl
	testb %cl, %cl
	jz 2f
	cmpb (%edx), %cl
	jne 5f
	incl %eax
	incl %edx
	jmp 1b
2:
	movb (%edx), %cl	// word must end here
	testb %cl, %cl
	jz 3f
	cmpb $' ', %cl
	jne 5f
	incl %edx
3:
	movl %edx, %esi
	movb $1, %al
	ret
5:
	xorb %al, %al
	ret

parse_hex:			// %esi -> %eax value, %esi on
	xorl %eax, %eax
1:
	movb (%esi), %cl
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
	shll $4, %eax
	movzbl %cl, %edx
	orl %edx, %eax
	incl %esi
	jmp 1b
9:
	cmpb $' ', (%esi)	// swallow one separator
	jne 8f
	incl %esi
8:
	ret

do_cmd:
	cmpb $0, buf
	je 9f
	movl $c_help, %eax
	call word_is
	testb %al, %al
	jnz cmd_help
	movl $c_ticks, %eax
	call word_is
	testb %al, %al
	jnz cmd_ticks
	movl $c_mem, %eax
	call word_is
	testb %al, %al
	jnz mem_init		// tail call: reprint the map
	movl $c_peek, %eax
	call word_is
	testb %al, %al
	jnz cmd_peek
	movl $c_poke, %eax
	call word_is
	testb %al, %al
	jnz cmd_poke
	movl $c_trap, %eax
	call word_is
	testb %al, %al
	jnz cmd_trap
	movl $e_what, %esi
	call con_puts
9:
	ret

cmd_help:
	movl $h_txt, %esi
	call con_puts
	ret

cmd_ticks:
	movl ticks, %eax
	call con_puthex
	movl $crlf, %esi
	call con_puts
	ret

cmd_peek:			// peek <hexaddr>: dword
	call parse_hex
	movl (%eax), %eax
	call con_puthex
	movl $crlf, %esi
	call con_puts
	ret

cmd_poke:			// poke <hexaddr> <hexval>
	call parse_hex
	movl %eax, %edi
	call parse_hex
	movl %eax, (%edi)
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
