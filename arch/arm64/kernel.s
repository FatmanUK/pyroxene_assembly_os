// Pyroxene arm64 kernel entry.
// The flat binary starts with a Linux arm64 Image header:
// loaders (QEMU -kernel, U-Boot booti) then place it at
// RAM base + text_offset = 0x40080000 (the link address)
// and pass the DTB address in x0. A bare ELF boot gets no
// DTB from QEMU, which is why the Image path is used.
// Sets up a stack (nested bl needs one), prints the boot
// banner and parks.

	.section .text
	.global _start

_start:
	b entry			// code0: jump over header
	.long 0			// code1
	.quad 0x80000		// text_offset from RAM base
	.quad 0x10000		// image_size (generous)
	.quad 0			// flags: LE, 4K pages
	.quad 0			// reserved
	.quad 0			// reserved
	.quad 0			// reserved
	.ascii "ARM\x64"	// magic
	.long 0			// reserved

entry:
	ldr x1, =dtb_ptr	// loader passes the DTB in x0
	str x0, [x1]
	ldr x0, =stack_top
	mov sp, x0
	bl con_init
	bl trap_init
	ldr x0, =banner
	bl con_puts
	bl mem_init
	bl vm_init
	bl vm_test
	bl pmm_init
	bl pmm_test
	bl user_init		// copy EL0 code (needs pmm)
	bl irq_init
	bl irq_wait
	bl smp_init		// secondaries up (PSCI)
	bl sched_init
	bl sched_start
	bl sched_check
	bl shell_run		// never returns; its 'trap'
1:				// command raises the
	wfe			// deliberate breakpoint
	b 1b

	.section .rodata
banner:	.asciz "PYROXENE ARM64 BOOT OK\r\n"

	.section .bss
	.balign 16
stack:	.skip 4096
stack_top:
