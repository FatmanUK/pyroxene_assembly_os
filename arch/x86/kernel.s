// Pyroxene x86 kernel entry.
// Protected mode, flat segments, entered at 0x8000.
// Prints the boot banner on the console and halts.

	.code32
	.section .text
	.global _start

_start:
	call con_init
	call user_init		// kernel GDT + TSS first
	call trap_init
	call sys_init		// int 0x30 gate, DPL3
	movl $banner, %esi
	call con_puts
	call mem_init
	call vm_init
	call vm_test
	call pmm_init
	call pmm_test
	call user_load		// user code page (needs pmm)
	call irq_init
	call irq_wait
	call smp_init		// no-op: x86 stays UP
	call sched_init
	call sched_start
	call sched_check
	call mp_check		// user code on every CPU
	call reap_check		// the dead probe: reclaim +
	call shell_run		// respawn. shell_run never
1:				// returns; its 'trap' command
	hlt			// raises the deliberate
	jmp 1b			// breakpoint

	.section .rodata
banner:	.asciz "PYROXENE X86 BOOT OK\r\n"
