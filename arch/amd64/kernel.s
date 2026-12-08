// Pyroxene amd64 kernel entry.
// Long mode, identity-mapped low 2 MiB, entered at 0x8000.
// Prints the boot banner on the console and halts.

	.code64
	.section .text
	.global _start

_start:
	call con_init
	call user_init		// kernel GDT + TSS first
	call trap_init		// (gates use its selectors)
	call sys_init		// int 0x30 gate, DPL3
	leaq banner(%rip), %rsi
	call con_puts
	call mem_init
	call vm_init
	call vm_test
	call pmm_init
	call pmm_test
	call user_load		// user code page (needs pmm)
	call irq_init
	call irq_wait
	call smp_init		// APs up (needs ticks + pmm)
	call sched_init
	call sched_start
	call sched_check
	call mp_check		// user code on every CPU
	call shell_run		// never returns; its 'trap'
1:				// command raises the
	hlt			// deliberate breakpoint
	jmp 1b

	.section .rodata
banner:	.asciz "PYROXENE AMD64 BOOT OK\r\n"
