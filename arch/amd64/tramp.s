// Pyroxene amd64 AP trampoline. APs start in real mode at
// the SIPI vector (0x07 -> 0x7000); this is linked at
// 0x7000 and copied there at runtime, so absolute symbol
// references work. It climbs to long mode reusing the
// BSP's page tables and jumps to the 64-bit entry, both
// read from the mailbox at 0x6f00:
//   0x6f00 CR3, 0x6f08 stack top, 0x6f10 entry pointer.

	.code16
	.section .text
	.global _start

_start:
	cli
	lgdtl gdt_desc
	movl %cr0, %eax
	orl $1, %eax		// PE
	movl %eax, %cr0
	ljmpl $0x08, $pm32

	.code32
pm32:
	movw $0x10, %ax
	movw %ax, %ds
	movw %ax, %es
	movw %ax, %ss
	movl 0x6f00, %eax	// BSP's CR3
	movl %eax, %cr3
	movl %cr4, %eax
	orl $0xa0, %eax		// PAE | PGE (match the BSP)
	movl %eax, %cr4
	movl $0xc0000080, %ecx	// EFER.LME
	rdmsr
	orl $0x100, %eax
	wrmsr
	movl %cr0, %eax
	orl $0x80000000, %eax	// PG
	movl %eax, %cr0
	ljmpl $0x18, $lm64

	.code64
lm64:
	movq 0x6f08, %rsp	// per-AP stack
	movq 0x6f10, %rax	// ap_entry in the kernel
	jmp *%rax

	.balign 8
gdt:
	.quad 0
	.quad 0x00cf9a000000ffff	// 0x08 code32
	.quad 0x00cf92000000ffff	// 0x10 data
	.quad 0x00af9a000000ffff	// 0x18 code64
gdt_desc:
	.word 4 * 8 - 1
	.long gdt
