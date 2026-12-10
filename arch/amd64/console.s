// Pyroxene amd64 console: COM1 serial backend.
// Convention: con_putc char in %bl; con_puts string in
// %rsi; con_puthex value in %rax, 16 digits, leading zeros
// kept. All con_* may clobber %rax %rbx %rcx %rdx %rsi;
// they preserve %rbp %rdi and the stack.
// RX is interrupt-fed (M36): rx_stub (irq.s, BSP only)
// drains the FIFO into a 256-byte SPSC ring; con_getc is
// the consumer on whichever CPU runs the shell — the ISR
// owns rxhd, the consumer owns rxtl, TSO orders the rest.

	.code64
	.section .text
	.global con_init, con_putc, con_puts, con_puthex
	.global con_getc, con_lock, con_unlock
	.global rxbuf, rxhd, rxtl

	.set COM1, 0x3f8

con_lock:			// MP print lock: take only
1:	movl $1, %eax		// with IRQs off (a preempted
	xchgl %eax, conlk(%rip)	// holder deadlocks spinners).
	testl %eax, %eax	// Clobbers %eax.
	jz 2f
	pause
	jmp 1b
2:	ret

con_unlock:
	movl $0, conlk(%rip)
	ret

con_init:
	movw $COM1+1, %dx
	xorb %al, %al
	outb %al, %dx		// mask UART interrupts
	movw $COM1+3, %dx
	movb $0x80, %al
	outb %al, %dx		// DLAB on
	movw $COM1, %dx
	movb $1, %al
	outb %al, %dx		// divisor 1 = 115200 baud
	movw $COM1+1, %dx
	xorb %al, %al
	outb %al, %dx
	movw $COM1+3, %dx
	movb $0x03, %al
	outb %al, %dx		// 8N1, DLAB off
	movw $COM1+2, %dx
	movb $0xc7, %al
	outb %al, %dx		// FIFO on and clear
	ret

con_putc:			// char in %bl
	movw $COM1+5, %dx
1:
	inb %dx, %al
	testb $0x20, %al	// THR empty?
	jz 1b
	movw $COM1, %dx
	movb %bl, %al
	outb %al, %dx
	ret

con_puts:			// %rsi -> NUL-terminated
	lodsb
	testb %al, %al
	jz 1f
	movb %al, %bl
	call con_putc
	jmp con_puts
1:
	ret

con_getc:	// IRQ-fed RX ring -> char in %al; the
1:		// one-shot RX OK line proves the path
	movl rxtl(%rip), %ecx
	cmpl rxhd(%rip), %ecx
	jne 2f
	sti			// nothing yet: sleep a tick
	hlt
	jmp 1b
2:
	leaq rxbuf(%rip), %rdx
	movzbl (%rdx,%rcx), %eax
	incl %ecx
	andl $255, %ecx
	movl %ecx, rxtl(%rip)
	cmpl $0, rxmsg(%rip)
	jne 3f
	movl $1, rxmsg(%rip)
	pushq %rax		// one-shot proof line
	cli
	call con_lock
	leaq s_rx(%rip), %rsi
	call con_puts
	call con_unlock
	sti
	popq %rax
3:
	ret

con_puthex:			// %rax value, 16 hex digits
	movq %rax, %rsi
	movl $16, %ecx
1:
	rolq $4, %rsi
	movq %rsi, %rbx
	andq $0xf, %rbx
	movb hexdig(%rbx), %bl
	call con_putc
	loop 1b
	ret

	.section .rodata
hexdig:	.ascii "0123456789abcdef"
s_rx:	.asciz "PYROXENE RX OK\r\n"

	.section .data
	.balign 4
conlk:	.long 0
rxhd:	.long 0			// ISR writes (BSP only)
rxtl:	.long 0			// consumer owns
rxmsg:	.long 0

	.section .bss
rxbuf:	.skip 256
