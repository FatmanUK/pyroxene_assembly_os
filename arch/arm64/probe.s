// Pyroxene arm64 probe.bin: the first program the OS
// runs that it did not boot with. Loaded from the ustar
// disk by fs_load into its own page and entered at the
// page base, so it must stay PC-relative. It marks
// cnt_c — the proof that LOADED code ran — and exits.
// Syscalls by svc #0: nr x8, arg x0.

	.section .text
	.global _start

_start:
	mov x8, #2		// mark(2): cnt_c++
	mov x0, #2
	svc #0
	mov x8, #3		// exit(3): ZOMBIE, reaped by
	svc #0			// exec_check
1:
	b 1b			// unreachable
