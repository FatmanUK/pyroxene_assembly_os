; Pyroxene x86 kernel entry.
; Protected mode, flat segments, entered at 0x8000.
; Prints the boot banner on COM1 and halts.

	bits 32

COM1	equ 0x3f8

	section .text
	global _start

_start:
	call serial_init
	mov esi, banner
	call serial_puts
.halt:
	hlt
	jmp .halt

serial_init:
	mov dx, COM1+1
	xor al, al
	out dx, al		; mask UART interrupts
	mov dx, COM1+3
	mov al, 0x80
	out dx, al		; DLAB on
	mov dx, COM1
	mov al, 1
	out dx, al		; divisor 1 = 115200 baud
	mov dx, COM1+1
	xor al, al
	out dx, al
	mov dx, COM1+3
	mov al, 0x03
	out dx, al		; 8N1, DLAB off
	mov dx, COM1+2
	mov al, 0xc7
	out dx, al		; FIFO on and clear
	ret

serial_putc:			; char in bl
	mov dx, COM1+5
.wait:
	in al, dx
	test al, 0x20		; THR empty?
	jz .wait
	mov dx, COM1
	mov al, bl
	out dx, al
	ret

serial_puts:			; esi -> NUL-terminated
	lodsb
	test al, al
	jz .done
	mov bl, al
	call serial_putc
	jmp serial_puts
.done:
	ret

	section .rodata
banner:	db "PYROXENE X86 BOOT OK", 13, 10, 0
