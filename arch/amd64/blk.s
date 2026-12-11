// Pyroxene amd64 virtio-blk: modern (virtio 1.0) PCI
// transport (M45) over the BAR4 window pci.s pins at
// 0xfe000000 — blk_cmn/blk_ntf/blk_dev hold the common,
// notify and device-config structures; blk_cmn 0 = no
// device. Common cfg fields used (le64s accessed as TWO
// le32 halves — spec, not convenience): feature selects
// 0x00/0x08, features 0x04/0x0c, status byte 0x14, queue
// select 0x16, size 0x18, enable 0x1c, notify_off 0x1e,
// desc 0x20, driver 0x28, device 0x30. VERSION_1 (bit 32)
// is required and acknowledged, then FEATURES_OK (status
// bit 3) must read back set; DRIVER_OK is written as 0x0f
// so FEATURES_OK stays up (never plain 7). The notify
// address is blk_ntf + queue_notify_off * blk_mul.
// M33: one split virtqueue in .bss (clamped to 256 —
// modern CAN shrink the device's size), polled:
// blk_read/blk_write (M41) post the same 3-descriptor
// chain (header / 512-byte data / status; a write flips
// the header type to T_OUT and drops d1's WRITE flag —
// the device READS the data of a write) and wait on
// used.idx with a tick bound. Single caller (BSP main
// thread: boot checks, shell) — no locking, one request
// in flight. x86 stores are ordered and the notify is an
// UC-mapped store (PCD|PWT), which cannot pass earlier
// WB stores, so no barriers are needed before it.

	.code64
	.section .text
	.global blk_init, blk_check, blk_read, blk_buf
	.global blk_write, wblk_check, blk_cap
	.global bfill, bcmp

blk_init:
	pushq %rbp
	call pci_init
	movl blk_cmn(%rip), %edx
	testl %edx, %edx
	jz 9f
	movb $0, 0x14(%rdx)	// status: reset (QEMU
	movb $1, 0x14(%rdx)	// completes it in the
	movb $3, 0x14(%rdx)	// write), ACK, + DRIVER
	call blk_feat
	testl %eax, %eax
	jnz 8f
	movl blk_dev(%rip), %edx
	movl (%rdx), %eax	// capacity: a le64 read as
	movl %eax, %ebp		// two le32 halves
	movl 4(%rdx), %eax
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
8:
	movl $0, blk_cmn(%rip)	// no VERSION_1: no disk
	popq %rbp
	ret

blk_feat:	// -> %eax 0 ok / 1 reject. Require and
	movl blk_cmn(%rip), %edx	// accept VERSION_1
	movl $1, 0(%rdx)	// (bit 32), nothing else,
	movl 4(%rdx), %eax	// then FEATURES_OK must
	testl $1, %eax		// read back set
	jz 8f
	movl $0, 8(%rdx)	// select ALWAYS before the
	movl $0, 0xc(%rdx)	// feature access
	movl $1, 8(%rdx)
	movl $1, 0xc(%rdx)
	movb $0x0b, 0x14(%rdx)	// ACK|DRIVER|FEATURES_OK
	movzbl 0x14(%rdx), %eax
	testl $8, %eax
	jz 8f
	xorl %eax, %eax
	ret
8:
	movl $1, %eax
	ret

blk_q:			// queue 0: clamp its size, lay the
	movl blk_cmn(%rip), %edx	// ring out, program
	movw $0, 0x16(%rdx)	// the addresses, enable
	movzwl 0x18(%rdx), %eax	// queue size
	testl %eax, %eax
	jz 8f
	cmpl $256, %eax		// vq_ring is sized for 256;
	jbe 1f			// modern CAN shrink the
	movl $256, %eax		// device's queue
	movw %ax, 0x18(%rdx)
1:
	movl %eax, %ecx
	decl %ecx
	movl %ecx, vq_mask(%rip)
	shll $4, %eax		// avail = ring + 16*size
	leaq vq_ring(%rip), %rcx
	addq %rcx, %rax
	movq %rax, vq_avail(%rip)
	movw $0, (%rax)		// avail.flags/idx: .bss is
	movw $0, 2(%rax)	// NOT zeroed at load
	movl vq_mask(%rip), %esi
	incl %esi
	leaq 6(%rax,%rsi,2), %rax	// + 6 + 2*size,
	addq $4095, %rax		// page-aligned
	andq $-4096, %rax
	movq %rax, vq_used(%rip)
	movw $0, (%rax)		// used.flags/idx
	movw $0, 2(%rax)
	movw $0, vq_idx(%rip)
	call blk_qa
	call blk_qn
	movl blk_cmn(%rip), %edx
	movw $1, 0x1c(%rdx)	// queue_enable
	movb $0x0f, 0x14(%rdx)	// + DRIVER_OK: FEATURES_OK
	ret			// stays set (never plain 7)
8:
	movl $0, blk_cmn(%rip)	// unusable: forget the disk
	ret

blk_qa:		// desc/driver/device addresses: le64
	movl blk_cmn(%rip), %edx	// fields as TWO le32
	leaq vq_ring(%rip), %rax	// halves (spec, not
	movl %eax, 0x20(%rdx)		// convenience)
	shrq $32, %rax
	movl %eax, 0x24(%rdx)
	movq vq_avail(%rip), %rax
	movl %eax, 0x28(%rdx)
	shrq $32, %rax
	movl %eax, 0x2c(%rdx)
	movq vq_used(%rip), %rax
	movl %eax, 0x30(%rdx)
	shrq $32, %rax
	movl %eax, 0x34(%rdx)
	ret

blk_qn:		// notify address for queue 0
	movl blk_cmn(%rip), %edx
	movzwl 0x1e(%rdx), %eax	// queue_notify_off
	imull blk_mul(%rip), %eax
	addl blk_ntf(%rip), %eax
	movl %eax, blk_nta(%rip)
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
	movl blk_cmn(%rip), %edx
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
	movl blk_nta(%rip), %edx
	movw $0, (%rdx)		// notify: queue index 0 (an
				// UC store — ordered after
				// the WB ring writes)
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
	movl blk_cmn(%rip), %edx	// That sector is
	testl %edx, %edx	// scratch, outside the
	jz 9f			// archive.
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
	movl blk_cmn(%rip), %edx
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
s_blk:	.asciz "PYROXENE BLK m="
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
blk_nta:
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
