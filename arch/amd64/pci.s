// Pyroxene amd64 PCI: config mechanism #1 (ports
// 0xcf8/0xcfc), bus 0 only — QEMU's pc machine puts every
// device there. pci_init scans dev 0-31 fn 0 for
// virtio-blk: transitional 1af4:1001 OR modern-only
// 1af4:1042. The driver speaks only the virtio 1.0
// capability transport (the transitional device carries
// it too, in the same BAR). BAR4 — the modern register
// window — is REWRITTEN to the fixed BAR_WIN with memory
// decode disabled across the move: SeaBIOS already
// assigns 0xfe000000, but OVMF parks the 64-bit BAR at
// 0xc000000000, above the kernel's 64 GiB identity map.
// vm_init maps the window with one uncached global PDE
// (GiB-3 pool PD entry 496 — the LAPIC recipe). pci_caps
// walks the capability list for vendor caps (id 0x09):
// cfg_type 1 (common) / 2 (notify) / 4 (device config),
// BAR 4 only, first of a type wins (transitional lists
// also carry MSI-X and duplicates). Results are absolute
// addresses in blk_cmn/blk_ntf/blk_dev (.long — the
// window sits below 4 GiB); the notify cap's dword at
// +16 is blk_mul. blk_cmn 0 = no usable device.

	.set BAR_WIN, 0xfe000000

	.code64
	.section .text
	.global pci_init
	.global blk_cmn, blk_ntf, blk_dev, blk_mul

pci_init:
	pushq %rbx
	xorl %ebx, %ebx		// device number
1:
	movl %ebx, %eax
	shll $11, %eax		// bus 0, fn 0, reg 0
	call pci_rd
	cmpl $0x10011af4, %eax	// transitional blk
	je 2f
	cmpl $0x10421af4, %eax	// modern-only blk
	je 2f
	incl %ebx
	cmpl $32, %ebx
	jb 1b
	jmp 9f			// absent: blk_cmn stays 0
2:
	call pci_bar4
	call pci_caps
9:
	popq %rbx
	ret

pci_bar4:	// %ebx dev: move BAR4 to BAR_WIN with
	movl %ebx, %eax		// memory decode off, then
	shll $11, %eax		// decode + bus master on
	orl $4, %eax		// (the I/O bit is history)
	call pci_rd
	movl %eax, %ecx
	andl $0xfffffffd, %ecx
	movl %ebx, %eax
	shll $11, %eax
	orl $4, %eax
	call pci_wr
	movl %ebx, %eax
	shll $11, %eax
	orl $0x20, %eax		// BAR4: low half
	movl $BAR_WIN, %ecx
	call pci_wr
	movl %ebx, %eax
	shll $11, %eax
	orl $0x24, %eax		// BAR5 = the high half
	xorl %ecx, %ecx
	call pci_wr
	movl %ebx, %eax
	shll $11, %eax
	orl $4, %eax
	call pci_rd
	movl %eax, %ecx
	orl $6, %ecx
	movl %ebx, %eax
	shll $11, %eax
	orl $4, %eax
	jmp pci_wr

pci_caps:	// %ebx dev: walk the capability list,
	pushq %rbp		// classify vendor caps
	movl %ebx, %eax
	shll $11, %eax
	orl $4, %eax
	call pci_rd
	testl $0x100000, %eax	// status bit 4: has caps
	jz 9f
	movl %ebx, %eax
	shll $11, %eax
	orl $0x34, %eax
	call pci_rd
	movzbl %al, %ebp	// cap cursor
	andl $0xfc, %ebp	// dword-aligned by spec
	movl $48, %edi		// malformed-list bound
1:
	testl %ebp, %ebp
	jz 9f
	movl %ebx, %eax
	shll $11, %eax
	orl %ebp, %eax
	call pci_rd		// id, next, len, cfg_type
	movzbl %ah, %esi	// next cap
	andl $0xfc, %esi
	cmpb $9, %al		// vendor-specific?
	jne 2f
	shrl $24, %eax
	movl %eax, %ecx		// cfg_type
	call pci_cap1
2:
	movl %esi, %ebp
	decl %edi
	jnz 1b
9:
	popq %rbp
	ret

pci_cap1:	// %ebx dev, %ebp cap, %ecx cfg_type:
	movl %ecx, %r8d		// claim a BAR4 structure
	movl %ebx, %eax
	shll $11, %eax
	orl %ebp, %eax
	orl $4, %eax
	call pci_rd
	cmpb $4, %al		// BAR 4 only
	jne 9f
	movl %ebx, %eax
	shll $11, %eax
	orl %ebp, %eax
	orl $8, %eax
	call pci_rd		// offset into the BAR
	addl $BAR_WIN, %eax
	movl %eax, %r9d		// absolute address
	cmpl $1, %r8d		// common cfg
	jne 2f
	leaq blk_cmn(%rip), %rdx
	jmp 5f
2:
	cmpl $2, %r8d		// notify
	jne 3f
	cmpl $0, blk_ntf(%rip)	// first cap wins
	jne 9f
	movl %ebx, %eax
	shll $11, %eax
	orl %ebp, %eax
	orl $16, %eax
	call pci_rd
	movl %eax, blk_mul(%rip)
	leaq blk_ntf(%rip), %rdx
	jmp 5f
3:
	cmpl $4, %r8d		// device cfg (capacity)
	jne 9f
	leaq blk_dev(%rip), %rdx
5:
	cmpl $0, (%rdx)		// first cap of a type wins
	jne 9f
	movl %r9d, (%rdx)
9:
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
blk_cmn:
	.long 0
blk_ntf:
	.long 0
blk_dev:
	.long 0
blk_mul:
	.long 0
