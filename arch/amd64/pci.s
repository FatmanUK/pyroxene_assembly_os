// Pyroxene amd64 PCI: config mechanism #1 (ports
// 0xcf8/0xcfc), bus 0 only — QEMU's pc machine puts every
// device there. pci_init scans dev 0-31 fn 0 for the
// transitional virtio-blk (1af4:1001), enables I/O
// decoding + bus mastering and stores BAR0's I/O port
// base (low flag bits masked) in blk_io; 0 = no device.

	.code64
	.section .text
	.global pci_init, blk_io

pci_init:
	pushq %rbx
	xorl %ebx, %ebx		// device number
1:
	movl %ebx, %eax
	shll $11, %eax		// bus 0, fn 0, reg 0
	call pci_rd
	cmpl $0x10011af4, %eax	// device:vendor
	je 2f
	incl %ebx
	cmpl $32, %ebx
	jb 1b
	jmp 9f			// absent: blk_io stays 0
2:
	movl %ebx, %eax
	shll $11, %eax
	orl $4, %eax		// command register
	call pci_rd
	movl %eax, %ecx
	orl $5, %ecx		// I/O space + bus master
	movl %ebx, %eax
	shll $11, %eax
	orl $4, %eax
	call pci_wr
	movl %ebx, %eax
	shll $11, %eax
	orl $0x10, %eax		// BAR0 (I/O: bit 0 set)
	call pci_rd
	andl $0xfffffffc, %eax
	movl %eax, blk_io(%rip)
9:
	popq %rbx
	ret

pci_rd:			// %eax config addr -> %eax.
	orl $0x80000000, %eax	// Clobbers %edx.
	movw $0xcf8, %dx
	outl %eax, %dx
	movw $0xcfc, %dx
	inl %dx, %eax
	ret

pci_wr:			// %eax config addr, %ecx value.
	orl $0x80000000, %eax	// Clobbers %eax %edx.
	movw $0xcf8, %dx
	outl %eax, %dx
	movl %ecx, %eax
	movw $0xcfc, %dx
	outl %eax, %dx
	ret

	.section .data
	.balign 4
blk_io:	.long 0
