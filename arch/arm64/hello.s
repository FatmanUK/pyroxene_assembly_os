// Pyroxene arm64 hello.bin: a disk program that speaks.
// PC-relative (loaded anywhere); prints its own proof
// line one char at a time through the putc syscall, then
// exits. Syscalls by svc #0: nr x8, arg x0; the handlers
// preserve every register they use (x19 saved by
// sys_putc).

	.section .text
	.global _start

_start:
	adr x19, msg
1:
	ldrb w0, [x19], #1
	cbz w0, 2f
	mov x8, #7		// putc(char)
	svc #0
	b 1b
2:
	mov x8, #3		// exit(3)
	svc #0
3:
	b 3b			// unreachable

msg:	.asciz "PYROXENE HELLO OK\r\n"
