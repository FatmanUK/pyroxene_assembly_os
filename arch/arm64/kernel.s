// Pyroxene arm64 kernel entry.
// QEMU virt loads the ELF at its link address (RAM base
// 0x40000000). Sets up a stack (nested bl needs one),
// prints the boot banner on the console and parks.

	.section .text
	.global _start

_start:
	ldr x0, =stack_top
	mov sp, x0
	bl con_init
	bl trap_init
	ldr x0, =banner
	bl con_puts
	brk #0			// trap-path self-test
1:
	wfe
	b 1b

	.section .rodata
banner:	.asciz "PYROXENE ARM64 BOOT OK\r\n"

	.section .bss
	.balign 16
stack:	.skip 4096
stack_top:
