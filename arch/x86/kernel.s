// Pyroxene x86 kernel entry (GAS syntax, clang IAS).
// Protected mode, flat segments, entered at 0x8000.
// Prints the boot banner on COM1 and halts.

	.code32
	.section .text
	.global _start

	.set COM1, 0x3f8

_start:
	call serial_init
	movl $banner, %esi
	call serial_puts
1:
	hlt
	jmp 1b

serial_init:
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

serial_putc:			// char in %bl
	movw $COM1+5, %dx
1:
	inb %dx, %al
	testb $0x20, %al	// THR empty?
	jz 1b
	movw $COM1, %dx
	movb %bl, %al
	outb %al, %dx
	ret

serial_puts:			// %esi -> NUL-terminated
	lodsb
	testb %al, %al
	jz 1f
	movb %al, %bl
	call serial_putc
	jmp serial_puts
1:
	ret

	.section .rodata
banner:	.asciz "PYROXENE X86 BOOT OK\r\n"
