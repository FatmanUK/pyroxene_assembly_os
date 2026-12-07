; Pyroxene x86 boot sector.
; Loads the kernel from disk sectors 2..33 to 0x8000,
; enables A20, enters protected mode and jumps to it.

	bits 16
	org 0x7c00

KLOAD	equ 0x8000
KSECT	equ 32

start:
	xor ax, ax
	mov ds, ax
	mov es, ax
	mov ss, ax
	mov sp, 0x7c00
	mov [disk], dl

	mov ah, 0x02		; BIOS: read sectors (CHS)
	mov al, KSECT
	mov ch, 0		; cylinder 0
	mov cl, 2		; first sector after MBR
	mov dh, 0		; head 0
	mov bx, KLOAD
	int 0x13
	jc fail

	in al, 0x92		; fast A20 gate
	or al, 2
	out 0x92, al

	cli
	lgdt [gdtr]
	mov eax, cr0
	or eax, 1		; CR0.PE
	mov cr0, eax
	jmp 0x08:pm32

fail:
	mov si, emsg
.loop:
	lodsb
	test al, al
	jz .halt
	mov ah, 0x0e		; BIOS teletype
	int 0x10
	jmp .loop
.halt:
	hlt
	jmp .halt

	bits 32
pm32:
	mov ax, 0x10
	mov ds, ax
	mov es, ax
	mov ss, ax
	mov fs, ax
	mov gs, ax
	mov esp, 0x7c00
	jmp KLOAD

	align 8
gdt:
	dq 0
	dq 0x00cf9a000000ffff	; ring0 32-bit code, flat
	dq 0x00cf92000000ffff	; ring0 data, flat
gdtr:
	dw gdtr - gdt - 1
	dd gdt

disk:	db 0
emsg:	db "DISK ERR", 0

	times 510-($-$$) db 0
	dw 0xaa55
