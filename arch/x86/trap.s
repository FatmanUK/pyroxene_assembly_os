// Pyroxene x86 exceptions.
// 32 ISR stubs normalise the frame to [vector][error]
// [eip...]; the IDT is filled at runtime (static gate
// encoding splits the offset into two halves, not worth
// hand-assembling). trap_common dumps state and halts —
// no recovery this milestone.

	.code32
	.section .text
	.global trap_init

// ec=1: CPU pushes an error code; ec=0: push a dummy.
.macro ISR n, ec
	.balign 4
isr\n:
	.if \ec == 0
	pushl $0
	.endif
	pushl $\n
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
idt_set:			// %ecx vector, %eax handler;
	leal idt(,%ecx,8), %edx	// clobbers %eax %edx
	movw %ax, (%edx)	// offset 15:0
	movw $0x08, 2(%edx)	// code selector
	movw $0x8e00, 4(%edx)	// P, DPL0, 32-bit intr gate
	shrl $16, %eax
	movw %ax, 6(%edx)	// offset 31:16
	ret

trap_init:
	movl $idt, %edi		// zero the IDT (.bss is not
	xorl %eax, %eax		// zeroed at load)
	movl $128, %ecx
	rep stosl
	movl $vectab, %esi
	xorl %ecx, %ecx
1:
	lodsl			// stub address
	call idt_set
	incl %ecx
	cmpl $32, %ecx
	jb 1b
	lidtl idtr
	ret

trap_common:
	// frame: [esp]=vector [esp+4]=error [esp+8]=eip
	testb $3, 12(%esp)	// cs RPL3: a user fault is
	jnz ufault		// contained, not fatal
	movl $t_v, %esi
	call con_puts
	movl 0(%esp), %eax
	call con_puthex
	movl $t_e, %esi
	call con_puts
	movl 4(%esp), %eax
	call con_puthex
	movl $t_ip, %esi
	call con_puts
	movl 8(%esp), %eax
	call con_puthex
	movl $t_nl, %esi
	call con_puts
1:
	hlt
	jmp 1b

	.section .rodata
vectab:
	.irp n,0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15
	.long isr\n
	.endr
	.irp n,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
	.long isr\n
	.endr
t_v:	.asciz "PYROXENE TRAP v="
t_e:	.asciz " e="
t_ip:	.asciz " ip="
t_nl:	.asciz "\r\n"

	.section .data
	.balign 4
idtr:	.word 64 * 8 - 1	// exceptions, IRQs, syscall
	.long idt

	.section .bss
	.global idt
	.balign 8
idt:	.skip 64 * 8
