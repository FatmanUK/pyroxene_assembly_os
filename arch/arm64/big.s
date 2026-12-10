// Pyroxene arm64 big.bin: a program bigger than one
// page. The entry branch clears a page of padding, so
// the code that prints runs on the SECOND page — mapped
// at UBASE+4096 from a physical page that is nowhere
// near the first: executing it IS the multi-page proof.
// Syscalls by svc #0: nr x8, arg x0.

	.section .text
	.global _start

_start:
	b go			// over the padding, onto
	.fill 4600, 1, 0	// page 2

go:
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

msg:	.asciz "PYROXENE BIG OK\r\n"
