// Pyroxene amd64 big.bin: a program bigger than one
// page. The entry jump clears a page of padding, so the
// code that prints runs on the SECOND page — mapped at
// UBASE+4096 from a physical page that is nowhere near
// the first: executing it IS the multi-page proof.
// Syscalls by the gate (int 0x30): nr %rax, arg %rdi.

	.code64
	.section .text
	.global _start

_start:
	jmp go			// over the padding, onto
	.fill 4600, 1, 0	// page 2

go:
	leaq msg(%rip), %rbx
1:
	movzbl (%rbx), %edi
	testl %edi, %edi
	jz 2f
	movl $7, %eax		// putc(char)
	int $0x30
	incq %rbx
	jmp 1b
2:
	movl $3, %eax		// exit(3)
	int $0x30
3:
	jmp 3b			// unreachable

msg:	.asciz "PYROXENE BIG OK\r\n"
