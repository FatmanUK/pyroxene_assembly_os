// Pyroxene amd64 boot sector (GAS syntax, clang IAS).
// Loads the kernel from disk sectors 2..33 to 0x8000,
// builds identity page tables for the first 2 MiB, then
// climbs real -> protected -> long mode and jumps to it.
// BIOS hands the boot drive in %dl; it is not clobbered
// before the INT 13h read, so it is never saved.

	.code16
	.section .text
	.global _start

	.set KLOAD, 0x8000
	.set KSECT, 32
	.set PML4, 0x1000	// 0x1000 PML4, 0x2000 PDPT,
				// 0x3000 PD

_start:
	xorw %ax, %ax
	movw %ax, %ds
	movw %ax, %es
	movw %ax, %ss
	movw $0x7c00, %sp

	movb $0x02, %ah		// BIOS: read sectors (CHS)
	movb $KSECT, %al
	movb $0, %ch
	movb $2, %cl
	movb $0, %dh
	movw $KLOAD, %bx
	int $0x13
	jc fail

	// Zero the RSDP hand-off slot: only the UEFI loader
	// fills it; the kernel scans low memory when it is 0.
	movl $0, 0x5ff0
	movl $0, 0x5ff4

	// E820 memory map: dword count at 0x4000, 24-byte
	// entries from 0x4008 — read by the kernel's mem_init.
	// (Page tables stop at 0x3fff, so 0x4000+ is free.)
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
	movb $0x0e, %ah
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
	movl $0x7c00, %esp

	xorl %eax, %eax		// zero the page table area
	movl $PML4, %edi
	movl $(0x3000 / 4), %ecx
	rep stosl
	movl $(PML4 + 0x1003), PML4
	movl $(PML4 + 0x2003), PML4 + 0x1000
	movl $0x83, PML4 + 0x2000	// 2 MiB page, P+RW

	movl %cr4, %eax
	orl $(1 << 5), %eax	// CR4.PAE
	movl %eax, %cr4
	movl $PML4, %eax
	movl %eax, %cr3
	movl $0xc0000080, %ecx	// IA32_EFER
	rdmsr
	orl $(1 << 8), %eax	// EFER.LME
	wrmsr
	movl %cr0, %eax
	orl $(1 << 31), %eax	// CR0.PG -> long mode
	movl %eax, %cr0
	ljmpl $0x18, $lm64

	.code64
lm64:
	xorw %ax, %ax
	movw %ax, %ds
	movw %ax, %es
	movw %ax, %ss
	movq $0x7c00, %rsp
	movq $KLOAD, %rax
	jmpq *%rax

	.align 8
gdt:
	.quad 0
	.quad 0x00cf9a000000ffff	// ring0 32-bit code
	.quad 0x00cf92000000ffff	// ring0 data, flat
	.quad 0x00209a0000000000	// ring0 64-bit code
gdtr:
	.word gdtr - gdt - 1
	.long gdt

emsg:	.asciz "DISK ERR"

	.org 510
	.word 0xaa55
