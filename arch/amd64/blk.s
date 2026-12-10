// Pyroxene amd64 virtio-blk: legacy PCI transport over
// BAR0's I/O ports (QEMU's virtio-blk-pci is transitional,
// so the legacy interface is always there). pci.s leaves
// the port base in blk_io; 0 = no device. Legacy BAR0
// layout: 0x00 host features, 0x04 guest features, 0x08
// queue PFN, 0x0c queue size, 0x0e queue sel, 0x10 notify,
// 0x12 status, 0x13 ISR, 0x14 device config — for blk the
// config starts with the u64 capacity in sectors.
// M32 scope: discovery, ACKNOWLEDGE|DRIVER, no features,
// capacity -> "PYROXENE BLK <16-hex sectors>".

	.code64
	.section .text
	.global blk_init

blk_init:
	pushq %rbp
	call pci_init
	movl blk_io(%rip), %edx
	testl %edx, %edx
	jz 9f
	addw $0x12, %dx		// status: reset first
	xorl %eax, %eax
	outb %al, %dx
	movb $1, %al		// ACKNOWLEDGE
	outb %al, %dx
	movb $3, %al		// + DRIVER
	outb %al, %dx
	movl blk_io(%rip), %edx
	addw $4, %dx		// guest features: none
	xorl %eax, %eax
	outl %eax, %dx
	movl blk_io(%rip), %edx
	addw $0x14, %dx		// capacity, two LE halves
	inl %dx, %eax
	movl %eax, %ebp
	addw $4, %dx
	inl %dx, %eax
	shlq $32, %rax
	orq %rax, %rbp
	leaq s_blk(%rip), %rsi
	call con_puts
	movq %rbp, %rax
	call con_puthex
	leaq s_nl(%rip), %rsi
	call con_puts
9:
	popq %rbp
	ret

	.section .rodata
s_blk:	.asciz "PYROXENE BLK "
s_nl:	.asciz "\r\n"
