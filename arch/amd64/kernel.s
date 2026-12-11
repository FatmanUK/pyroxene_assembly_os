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
	call acpi_init		// CPU list (XSDT is high RAM:
				// needs the full map)
	call pmm_init
	call pmm_test
	call user_load		// user code page (needs pmm)
	call irq_init
	call irq_wait
	call blk_init		// virtio disk (PCI scan)
	call blk_check		// sector 0 is a ustar header
	call wblk_check		// last-sector write roundtrip
	call fs_check		// cat boot.txt -> FS OK
	call put_check		// create note.txt -> PUT OK
	call rtc_check		// CMOS -> the DATE line
	call smp_init		// APs up (needs ticks + pmm)
	call sched_init
	call sched_start
	call sched_check
	call mp_check		// user code on every CPU
	call reap_check		// the dead probe: reclaim +
	call sleep_check	// respawn; then task B seen
	call ipc_check		// parked; then a recv task
	call exec_check		// woken by ksend; then a disk
	call shell_run		// program runs. shell_run
1:				// never returns; its 'trap'
	hlt			// raises the deliberate
	jmp 1b			// breakpoint

	.section .rodata
banner:	.asciz "PYROXENE AMD64 BOOT OK\r\n"
