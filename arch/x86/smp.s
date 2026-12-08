// Pyroxene x86 SMP: uniprocessor by design — the 32-bit
// target is legacy hardware and keeps the PIC/PIT path.
// smp_init is a no-op so the kernel call sequence stays
// uniform across arches (and smoke expects no SMP line
// on x86).

	.code32
	.section .text
	.global smp_init

smp_init:
	ret

	.section .data
	.global cpu_count	// mp_check wants a CPU count
	.balign 4
cpu_count:
	.long 1
