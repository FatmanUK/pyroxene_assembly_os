// Pyroxene amd64 SMP bring-up: copy the real-mode
// trampoline (tramp.s, .incbin'd from its own 0x7000 link)
// below 1 MiB, then wake each AP with INIT + SIPI + SIPI
// through the LAPIC ICR, one at a time so the single
// mailbox stack slot (0x6f08) is race-free. Each AP climbs
// to long mode on the BSP's page tables, bumps cpu_count
// and parks. Delays and timeouts ride the LAPIC tick (BSP
// IRQs are on by now). The scheduler stays BSP-only.

	.code64
	.section .text
	.global smp_init

	.set LAPIC, 0xfee00000
	.set MBOX, 0x6f00

smp_init:
	pushq %rbx
	leaq tramp(%rip), %rsi	// trampoline to 0x7000
	movl $0x7000, %edi
	movl $(tramp_end - tramp), %ecx
	rep movsb
	movq %cr3, %rax		// mailbox: CR3 and entry
	movq %rax, MBOX
	leaq ap_entry(%rip), %rax
	movq %rax, MBOX + 16
	movl $1, %ebx		// APIC ids 1-3
1:
	cmpl $4, %ebx
	jae 2f
	call ap_start
	incl %ebx
	jmp 1b
2:
	leaq s_smp(%rip), %rsi
	call con_puts
	movb cpu_count(%rip), %bl
	addb $'0', %bl
	call con_putc
	leaq s_ok(%rip), %rsi
	call con_puts
	popq %rbx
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

ap_wait:			// cpu_count > id, or timeout
	movl ticks(%rip), %ecx
	addl $50, %ecx
1:
	pause
	movl cpu_count(%rip), %eax
	cmpl %ebx, %eax
	ja 2f
	cmpl %ecx, ticks(%rip)
	jb 1b
2:
	ret

ap_entry:			// 64-bit, BSP tables, own stack
	lock incl cpu_count(%rip)
1:
	cli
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
	.balign 4
cpu_count:
	.long 1			// the BSP
