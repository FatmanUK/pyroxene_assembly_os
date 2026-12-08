// Pyroxene x86 kernel entry.
// Protected mode, flat segments, entered at 0x8000.
// Prints the boot banner on the console and halts.

	.code32
	.section .text
	.global _start

_start:
	call con_init
	call trap_init
	movl $banner, %esi
	call con_puts
	call mem_init
	call vm_init
	call vm_test
	call pmm_init
	call pmm_test
	call irq_init
	call irq_wait
	call sched_init
	call sched_start
	call sched_check
	int3			// trap-path self-test
1:
	hlt
	jmp 1b

	.section .rodata
banner:	.asciz "PYROXENE X86 BOOT OK\r\n"
