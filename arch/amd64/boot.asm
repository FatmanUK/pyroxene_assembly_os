; Pyroxene amd64 boot sector.
; Loads the kernel from disk sectors 2..33 to 0x8000,
; builds identity page tables for the first 2 MiB, then
; climbs real -> protected -> long mode and jumps to it.

	bits 16
	org 0x7c00

KLOAD	equ 0x8000
KSECT	equ 32
PML4	equ 0x1000		; 0x1000 PML4, 0x2000 PDPT,
				; 0x3000 PD

start:
	xor ax, ax
	mov ds, ax
	mov es, ax
	mov ss, ax
	mov sp, 0x7c00
	mov [disk], dl

	mov ah, 0x02		; BIOS: read sectors (CHS)
	mov al, KSECT
	mov ch, 0
	mov cl, 2
	mov dh, 0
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
	mov ah, 0x0e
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
	mov esp, 0x7c00

	xor eax, eax		; zero the page table area
	mov edi, PML4
	mov ecx, 0x3000 / 4
	rep stosd
	mov dword [PML4], PML4 + 0x1003
	mov dword [PML4 + 0x1000], PML4 + 0x2003
	mov dword [PML4 + 0x2000], 0x83	; 2 MiB page, P+RW

	mov eax, cr4
	or eax, 1 << 5		; CR4.PAE
	mov cr4, eax
	mov eax, PML4
	mov cr3, eax
	mov ecx, 0xc0000080	; IA32_EFER
	rdmsr
	or eax, 1 << 8		; EFER.LME
	wrmsr
	mov eax, cr0
	or eax, 1 << 31		; CR0.PG -> long mode
	mov cr0, eax
	jmp 0x18:lm64

	bits 64
lm64:
	xor ax, ax
	mov ds, ax
	mov es, ax
	mov ss, ax
	mov rsp, 0x7c00
	mov rax, KLOAD
	jmp rax

	align 8
gdt:
	dq 0
	dq 0x00cf9a000000ffff	; ring0 32-bit code, flat
	dq 0x00cf92000000ffff	; ring0 data, flat
	dq 0x00209a0000000000	; ring0 64-bit code
gdtr:
	dw gdtr - gdt - 1
	dd gdt

disk:	db 0
emsg:	db "DISK ERR", 0

	times 510-($-$$) db 0
	dw 0xaa55
