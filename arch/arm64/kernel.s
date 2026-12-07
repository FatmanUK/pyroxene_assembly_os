// Pyroxene arm64 kernel entry.
// QEMU virt machine loads the ELF at its link address
// (RAM base 0x40000000). Prints the boot banner on the
// PL011 UART at 0x09000000 and parks the core.

	.section .text
	.global _start

_start:
	ldr x0, =0x09000000	// PL011 data register
	ldr x1, =banner
1:
	ldrb w2, [x1], #1
	cbz w2, 2f
	str w2, [x0]
	b 1b
2:
	wfe
	b 2b

	.section .rodata
banner:
	.asciz "PYROXENE ARM64 BOOT OK\n"
