// Pyroxene x86 boot sector (GAS syntax, clang IAS).
// Loads the kernel from disk sectors 2..33 to 0x8000,
// enables A20, enters protected mode and jumps to it.
// BIOS hands the boot drive in %dl; it is not clobbered
// before the INT 13h read, so it is never saved.

	.code16
	.section .text
	.global _start

	.set KLOAD, 0x8000
	.set KSECT, 32

_start:
	xorw %ax, %ax
	movw %ax, %ds
	movw %ax, %es
	movw %ax, %ss
	movw $0x7c00, %sp

	movb $0x02, %ah		// BIOS: read sectors (CHS)
	movb $KSECT, %al
	movb $0, %ch		// cylinder 0
	movb $2, %cl		// first sector after MBR
	movb $0, %dh		// head 0
	movw $KLOAD, %bx
	int $0x13
	jc fail

	// E820 memory map: dword count at 0x4000, 24-byte
	// entries from 0x4008 — read by the kernel's mem_init.
	movl $0, 0x4000
	xorl %ebx, %ebx
	movl $0x4008, %edi
5:
	movl $0xe820, %eax
	movl $0x534d4150, %edx	// 'SMAP'
	movl $24, %ecx
	int $0x15
	jc 6f
	cmpl $0x534d4150, %eax
	jne 6f
	incl 0x4000
	addw $24, %di
	testl %ebx, %ebx
	jnz 5b
6:
	inb $0x92, %al		// fast A20 gate
	orb $2, %al
	outb %al, $0x92

	cli
	lgdtl gdtr
	movl %cr0, %eax
	orl $1, %eax		// CR0.PE
	movl %eax, %cr0
	ljmpl $0x08, $pm32

fail:
	movw $emsg, %si
1:
	lodsb
	testb %al, %al
	jz 2f
	movb $0x0e, %ah		// BIOS teletype
	int $0x10
	jmp 1b
2:
	hlt
	jmp 2b

	.code32
pm32:
	movw $0x10, %ax
	movw %ax, %ds
	movw %ax, %es
	movw %ax, %ss
	movw %ax, %fs
	movw %ax, %gs
	movl $0x7c00, %esp
	movl $KLOAD, %eax
	jmp *%eax

	.align 8
gdt:
	.quad 0
	.quad 0x00cf9a000000ffff	// ring0 32-bit code
	.quad 0x00cf92000000ffff	// ring0 data, flat
gdtr:
	.word gdtr - gdt - 1
	.long gdt

emsg:	.asciz "DISK ERR"

	.org 510
	.word 0xaa55
