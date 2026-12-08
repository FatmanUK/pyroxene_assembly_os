// Pyroxene amd64 console: COM1 serial backend.
// Convention: con_putc char in %bl; con_puts string in
// %rsi; con_puthex value in %rax, 16 digits, leading zeros
// kept. All con_* may clobber %rax %rbx %rcx %rdx %rsi;
// they preserve %rbp %rdi and the stack.

	.code64
	.section .text
	.global con_init, con_putc, con_puts, con_puthex
	.global con_getc, con_lock, con_unlock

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

con_getc:			// polled RX -> char in %al
	movw $COM1+5, %dx
1:
	inb %dx, %al
	testb $1, %al		// data ready?
	jz 1b
	movw $COM1, %dx
	inb %dx, %al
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

	.section .data
	.balign 4
conlk:	.long 0
