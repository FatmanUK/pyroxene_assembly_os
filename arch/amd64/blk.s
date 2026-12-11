// Pyroxene amd64 virtio-blk: legacy PCI transport over
// BAR0's I/O ports (QEMU's virtio-blk-pci is transitional,
// so the legacy interface is always there). pci.s leaves
// the port base in blk_io; 0 = no device. Legacy BAR0
// layout: 0x00 host features, 0x04 guest features, 0x08
// queue PFN, 0x0c queue size, 0x0e queue sel, 0x10 notify,
// 0x12 status, 0x13 ISR, 0x14 device config — for blk the
// config starts with the u64 capacity in sectors.
// M33: one legacy split virtqueue in .bss (sized for a
// queue of <=256 — QEMU's default is 256 and legacy PCI
// cannot shrink it), polled: blk_read/blk_write (M41)
// post the same 3-descriptor chain (header / 512-byte
// data / status; a write flips the header type to T_OUT
// and drops d1's WRITE flag — the device READS the data
// of a write) and wait on used.idx with a tick bound.
// Single caller (BSP main thread: boot checks, shell) —
// no locking, one request in flight. x86 stores are
// ordered and OUT serialises, so no barriers are needed
// before the notify.

	.code64
	.section .text
	.global blk_init, blk_check, blk_read, blk_buf
	.global blk_write, wblk_check, blk_cap
	.global bfill, bcmp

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
	movq %rbp, blk_cap(%rip)
	leaq s_blk(%rip), %rsi
	call con_puts
	movq %rbp, %rax
	call con_puthex
	leaq s_nl(%rip), %rsi
	call con_puts
	call blk_q
9:
	popq %rbp
	ret

blk_q:			// queue 0: read its size, lay the
	movl blk_io(%rip), %edx	// ring out, hand the PFN
	addw $0x0e, %dx		// over, go DRIVER_OK
	xorl %eax, %eax
	outw %ax, %dx		// queue select 0
	movl blk_io(%rip), %edx
	addw $0x0c, %dx
	inw %dx, %ax		// queue size
	movzwl %ax, %eax
	testl %eax, %eax
	jz 8f
	cmpl $256, %eax		// vq_ring is sized for 256
	ja 8f
	movl %eax, %ecx
	decl %ecx
	movl %ecx, vq_mask(%rip)
	shll $4, %eax		// avail = ring + 16*size
	leaq vq_ring(%rip), %rcx
	addq %rcx, %rax
	movq %rax, vq_avail(%rip)
	movw $0, (%rax)		// avail.flags/idx: .bss is
	movw $0, 2(%rax)	// NOT zeroed at load
	movl vq_mask(%rip), %edx
	incl %edx
	leaq 6(%rax,%rdx,2), %rax	// + 6 + 2*size,
	addq $4095, %rax		// page-aligned
	andq $-4096, %rax
	movq %rax, vq_used(%rip)
	movw $0, (%rax)		// used.flags/idx
	movw $0, 2(%rax)
	movw $0, vq_idx(%rip)
	leaq vq_ring(%rip), %rax
	shrq $12, %rax
	movl blk_io(%rip), %edx
	addw $8, %dx
	outl %eax, %dx		// queue PFN
	movl blk_io(%rip), %edx
	addw $0x12, %dx
	movb $7, %al		// + DRIVER_OK
	outb %al, %dx
	ret
8:
	movl $0, blk_io(%rip)	// unusable: forget the disk
	ret

blk_desc:	// %rdi sector, %esi type (0 T_IN / 1
	leaq blk_hdr(%rip), %rax	// T_OUT): header +
	movl %esi, (%rax)	// the fixed 3-desc chain
	movl $0, 4(%rax)
	movq %rdi, 8(%rax)
	movb $0xff, blk_sts(%rip)
	leaq vq_ring(%rip), %rcx
	movq %rax, (%rcx)	// d0: header, device-read
	movl $16, 8(%rcx)
	movw $1, 12(%rcx)	// NEXT
	movw $1, 14(%rcx)
	leaq blk_buf(%rip), %rax
	movq %rax, 16(%rcx)	// d1: data — the device
	movl $512, 24(%rcx)	// WRITES a read, READS a
	movl $3, %eax		// write: NEXT|WRITE vs NEXT
	testl %esi, %esi
	jz 2f
	movl $1, %eax
2:
	movw %ax, 28(%rcx)
	movw $2, 30(%rcx)
	leaq blk_sts(%rip), %rax
	movq %rax, 32(%rcx)	// d2: status, device-written
	movl $1, 40(%rcx)
	movw $2, 44(%rcx)	// WRITE
	movw $0, 46(%rcx)
	ret

blk_read:		// %rdi sector -> %rax 0 ok / else
	xorl %esi, %esi	// err; data lands in blk_buf
	jmp blk_rw

blk_write:		// %rdi sector -> %rax 0 ok / else
	movl $1, %esi	// err; blk_buf's 512 B hit disk
	jmp blk_rw

blk_rw:			// %rdi sector, %esi type
	movl blk_io(%rip), %edx
	testl %edx, %edx
	jnz 1f
	movl $1, %eax
	ret
1:
	call blk_desc
	movq vq_avail(%rip), %rcx
	movzwl vq_idx(%rip), %eax
	movl %eax, %esi
	andl vq_mask(%rip), %esi
	movw $0, 4(%rcx,%rsi,2)	// ring entry: head desc 0
	incl %eax
	movw %ax, vq_idx(%rip)
	movw %ax, 2(%rcx)	// publish avail.idx
	movl blk_io(%rip), %edx
	addw $0x10, %dx
	xorl %eax, %eax
	outw %ax, %dx		// notify queue 0
	movl ticks(%rip), %esi
	addl $300, %esi		// ~3 s bound
2:
	movq vq_used(%rip), %rcx
	movzwl 2(%rcx), %eax
	cmpw vq_idx(%rip), %ax
	je 3f
	pause
	cmpl ticks(%rip), %esi
	ja 2b
	movl $1, %eax		// timed out
	ret
3:
	movzbl blk_sts(%rip), %eax
	ret

bfill:		// %rax qword: fill blk_buf with 64 of
	leaq blk_buf(%rip), %rdi	// it
	movl $64, %ecx
	rep stosq
	ret

bcmp:		// %rax qword -> %eax 1 if blk_buf is
	leaq blk_buf(%rip), %rcx	// 64 of it / 0
	movl $64, %edx
1:
	cmpq %rax, (%rcx)
	jne 2f
	addq $8, %rcx
	decl %edx
	jnz 1b
	movl $1, %eax
	ret
2:
	xorl %eax, %eax
	ret

wblk_check:	// the proof: a pattern written to the
	pushq %rbp	// LAST sector reads back equal.
	movl blk_io(%rip), %edx	// That sector is scratch,
	testl %edx, %edx	// outside the archive.
	jz 9f
	movabsq $0xb10cda7ab10cda7a, %rax
	call bfill
	movq blk_cap(%rip), %rbp
	decq %rbp
	movq %rbp, %rdi
	call blk_write
	testl %eax, %eax
	jnz 9f
	xorl %eax, %eax		// scrub before the re-read
	call bfill
	movq %rbp, %rdi
	call blk_read
	testl %eax, %eax
	jnz 9f
	movabsq $0xb10cda7ab10cda7a, %rax
	call bcmp
	testl %eax, %eax
	jz 9f
	leaq s_wblk(%rip), %rsi
	call con_puts
9:
	popq %rbp
	ret

blk_check:	// the proof: sector 0 is a ustar header
	movl blk_io(%rip), %edx
	testl %edx, %edx
	jz 9f
	xorl %edi, %edi
	call blk_read
	testl %eax, %eax
	jnz 9f
	cmpl $0x61747375, blk_buf+257(%rip)	// "usta"
	jne 9f
	cmpb $0x72, blk_buf+261(%rip)		// "r"
	jne 9f
	leaq s_disk(%rip), %rsi
	call con_puts
9:
	ret

	.section .rodata
s_blk:	.asciz "PYROXENE BLK "
s_disk:	.asciz "PYROXENE DISK OK\r\n"
s_wblk:	.asciz "PYROXENE WBLK OK\r\n"
s_nl:	.asciz "\r\n"

	.section .data
	.balign 8
blk_cap:
	.quad 0
vq_avail:
	.quad 0
vq_used:
	.quad 0
vq_mask:
	.long 0
vq_idx:	.word 0

	.section .bss
	.balign 4096
vq_ring:
	.skip 12288		// desc+avail+used, size<=256
	.balign 64
blk_hdr:
	.skip 16
	.balign 64
blk_buf:
	.skip 512
	.balign 64
blk_sts:
	.skip 64
