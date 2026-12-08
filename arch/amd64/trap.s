// Pyroxene amd64 exceptions.
// 32 ISR stubs normalise the frame to [vector][error]
// [rip...]; the IDT (16-byte gates) is filled at runtime.
// trap_common dumps state and halts — no recovery this
// milestone.

	.code64
	.section .text
	.global trap_init

// ec=1: CPU pushes an error code; ec=0: push a dummy.
.macro ISR n, ec
	.balign 4
isr\n:
	.if \ec == 0
	pushq $0
	.endif
	pushq $\n
	jmp trap_common
.endm

	ISR 0,0
	ISR 1,0
	ISR 2,0
	ISR 3,0
	ISR 4,0
	ISR 5,0
	ISR 6,0
	ISR 7,0
	ISR 8,1
	ISR 9,0
	ISR 10,1
	ISR 11,1
	ISR 12,1
	ISR 13,1
	ISR 14,1
	ISR 15,0
	ISR 16,0
	ISR 17,1
	ISR 18,0
	ISR 19,0
	ISR 20,0
	ISR 21,1
	ISR 22,0
	ISR 23,0
	ISR 24,0
	ISR 25,0
	ISR 26,0
	ISR 27,0
	ISR 28,0
	ISR 29,0
	ISR 30,0
	ISR 31,0

	.global idt_set
idt_set:			// %ecx vector, %rax handler;
	movl %ecx, %edx		// clobbers %rax %rdx %rdi
	shll $4, %edx
	leaq idt(%rip), %rdi
	addq %rdx, %rdi
	movw %ax, (%rdi)	// offset 15:0
	movw $0x08, 2(%rdi)	// 64-bit code selector
				// (kernel GDT from user.s)
	movw $0x8e00, 4(%rdi)	// P, DPL0, intr gate, IST=0
	shrq $16, %rax
	movw %ax, 6(%rdi)	// offset 31:16
	shrq $16, %rax
	movl %eax, 8(%rdi)	// offset 63:32
	movl $0, 12(%rdi)	// reserved
	ret

trap_init:
	leaq idt(%rip), %rdi	// zero the IDT (.bss is not
	xorl %eax, %eax		// zeroed at load)
	movl $128, %ecx
	rep stosq
	leaq vectab(%rip), %rsi
	xorl %ecx, %ecx
1:
	lodsq			// stub address
	call idt_set
	incl %ecx
	cmpl $32, %ecx
	jb 1b
	lidt idtr(%rip)
	ret

trap_common:
	// frame: [rsp]=vector [rsp+8]=error [rsp+16]=rip
	testb $3, 24(%rsp)	// cs RPL3: a user fault is
	jnz ufault		// contained, not fatal
	leaq t_v(%rip), %rsi
	call con_puts
	movq 0(%rsp), %rax
	call con_puthex
	leaq t_e(%rip), %rsi
	call con_puts
	movq 8(%rsp), %rax
	call con_puthex
	leaq t_ip(%rip), %rsi
	call con_puts
	movq 16(%rsp), %rax
	call con_puthex
	leaq t_nl(%rip), %rsi
	call con_puts
1:
	hlt
	jmp 1b

	.section .rodata
vectab:
	.irp n,0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15
	.quad isr\n
	.endr
	.irp n,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
	.quad isr\n
	.endr
t_v:	.asciz "PYROXENE TRAP v="
t_e:	.asciz " e="
t_ip:	.asciz " ip="
t_nl:	.asciz "\r\n"

	.section .data
	.global idtr		// APs lidt the shared IDT
	.balign 8
idtr:	.word 64 * 16 - 1	// exceptions, IRQs, syscall
	.quad idt

	.section .bss
	.global idt
	.balign 16
idt:	.skip 64 * 16
