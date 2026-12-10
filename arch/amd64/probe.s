// Pyroxene amd64 probe.bin: the first program the OS
// runs that it did not boot with. Loaded from the ustar
// disk by fs_load into its own page and entered at the
// page base, so it must stay PC-relative. It marks
// cnt_c — the proof that LOADED code ran — and exits.
// Syscalls by the gate (int 0x30): nr %rax, arg %rdi.

	.code64
	.section .text
	.global _start

_start:
	movl $2, %eax		// mark(2): cnt_c++
	movl $2, %edi
	int $0x30
	movl $3, %eax		// exit(3): ZOMBIE, reaped by
	int $0x30		// exec_check
1:
	jmp 1b			// unreachable
