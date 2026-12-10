// Pyroxene amd64 hello.bin: a disk program that speaks.
// PC-relative (loaded anywhere); prints its own proof
// line one char at a time through the putc syscall, then
// exits. Syscalls by the gate (int 0x30): nr %rax,
// arg %rdi; the gate preserves every register it uses.

	.code64
	.section .text
	.global _start

_start:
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

msg:	.asciz "PYROXENE HELLO OK\r\n"
