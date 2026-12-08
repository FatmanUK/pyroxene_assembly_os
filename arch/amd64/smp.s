// Pyroxene amd64 SMP bring-up: copy the real-mode
// trampoline (tramp.s, .incbin'd from its own 0x7000 link)
// below 1 MiB, then wake each AP the MADT discovered
// (acpi.s: cpu_ids/cpu_total; our own id is skipped, 3
// secondaries at most — the scheduler has 3 idle slots)
// with INIT + SIPI + SIPI
// through the LAPIC ICR, one at a time so the single
// mailbox stack slot (0x6f08) is race-free. Each AP climbs
// to long mode on the BSP's page tables, takes the kernel
// GDT/IDT and its own TSS (ltr marks a descriptor busy, so
// each CPU owns one), bumps cpu_count, starts its LAPIC
// timer from the BSP's calibration and idles with IRQs on
// — from there the shared scheduler picks it up. Delays
// and timeouts ride the LAPIC tick (BSP IRQs are on).

	.code64
	.section .text
	.global smp_init

	.set LAPIC, 0xfee00000
	.set MBOX, 0x6f00

smp_init:
	pushq %rbx
	pushq %rbp
	pushq %r12
	pushq %r13
	leaq tramp(%rip), %rsi	// trampoline to 0x7000
	movl $0x7000, %edi
	movl $(tramp_end - tramp), %ecx
	rep movsb
	movq %cr3, %rax		// mailbox: CR3 and entry
	movq %rax, MBOX
	leaq ap_entry(%rip), %rax
	movq %rax, MBOX + 16
	movl $LAPIC, %edx	// our own APIC id: skip it
	movl 0x20(%rdx), %r12d
	shrl $24, %r12d
	xorl %ebp, %ebp		// cpu_ids index
	movl $1, %r13d		// CPUs up so far
1:
	cmpl cpu_total(%rip), %ebp
	jae 2f
	cmpl $4, %r13d		// slot cap: 3 secondaries
	jae 2f
	leaq cpu_ids(%rip), %rax
	movzbl (%rax,%rbp), %ebx
	cmpl %r12d, %ebx
	je 3f
	call ap_start
	incl %r13d
3:
	incl %ebp
	jmp 1b
2:
	call smp_report
	popq %r13
	popq %r12
	popq %rbp
	popq %rbx
	ret

smp_report:
	leaq s_smp(%rip), %rsi
	call con_puts
	movb cpu_count(%rip), %bl
	addb $'0', %bl
	call con_putc
	leaq s_ok(%rip), %rsi
	call con_puts
	ret

ap_start:			// %ebx: target APIC id
	call pmm_alloc		// this AP's stack
	addq $4096, %rax
	movq %rax, MBOX + 8
	movl $LAPIC, %edx
	movl %ebx, %eax
	shll $24, %eax
	movl %eax, 0x310(%rdx)	// ICR high: destination
	movl $0x4500, 0x300(%rdx)	// INIT, assert
	call tick_pause
	movl $LAPIC, %edx
	movl %ebx, %eax
	shll $24, %eax
	movl %eax, 0x310(%rdx)
	movl $0x4607, 0x300(%rdx)	// SIPI -> 0x7000
	call tick_pause
	movl %ebx, %eax
	shll $24, %eax
	movl %eax, 0x310(%rdx)
	movl $0x4607, 0x300(%rdx)	// spec says twice
	call ap_wait
	ret

tick_pause:			// ~2 LAPIC ticks
	movl ticks(%rip), %eax
	addl $2, %eax
1:
	pause
	cmpl %eax, ticks(%rip)
	jb 1b
	ret

ap_wait:		// cpu_count > %r13d (CPUs up so
	movl ticks(%rip), %ecx	// far), or timeout
	addl $50, %ecx
1:
	pause
	movl cpu_count(%rip), %eax
	cmpl %r13d, %eax
	ja 2f
	cmpl %ecx, ticks(%rip)
	jb 1b
2:
	ret

ap_entry:			// 64-bit, BSP tables, own stack
	lgdt gdtr(%rip)		// kernel GDT, not the boot one
	pushq $0x08
	leaq 1f(%rip), %rax
	pushq %rax
	lretq
1:
	movw $0x10, %ax
	movw %ax, %ds
	movw %ax, %es
	movw %ax, %ss
	movl $LAPIC, %edx	// my id -> my TSS selector
	movl 0x20(%rdx), %ecx
	shrl $24, %ecx
	movl %ecx, %eax
	shll $4, %eax
	addl $0x28, %eax
	ltr %ax
	lidt idtr(%rip)		// shared IDT
	movl %ecx, %edi		// my syscall/sysret MSRs
	call sys_fast_init
	lock incl cpu_count(%rip)
	call lapic_init_ap	// own tick; scheduler takes
	sti			// over at sched_start
1:
	hlt
	jmp 1b

	.section .rodata
s_smp:	.asciz "PYROXENE SMP x"
s_ok:	.asciz " OK\r\n"
	.balign 8
tramp:
	.incbin "build/amd64/tramp.bin"
tramp_end:

	.section .data
	.global cpu_count
	.balign 4
cpu_count:
	.long 1			// the BSP
