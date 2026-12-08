// Pyroxene amd64 UEFI loader (BOOTX64.EFI). The PE/COFF
// headers are hand-written data (llvm-objcopy cannot emit
// PE): MZ + PE32+ + one RWX section, subsystem 10, no
// relocations — the code is position-independent (RIP-
// relative only), so firmware may load it anywhere. The
// entry (MS x64 ABI: rcx=ImageHandle, rdx=SystemTable)
// takes the memory map, calls ExitBootServices (retrying
// while the map key is stale), translates the map into the
// E820-format buffer at 0x4000 that mem.s already reads,
// copies the embedded kernel.bin to 0x8000, mirrors the
// BIOS path's 0x7c00 stack and jumps. Everything lives in
// .text so label arithmetic stays assembly-constant.

	.code64
	.section .text
	.global _start

	.set BUFSZ, 0x4000	// memory-map scratch size
	.set EMAX, 256		// E820 entry cap at 0x4008
				// (ends 0x5808, below the
				// 0x6f00 SMP mailbox)

_start:
	.ascii "MZ"
	.org 0x3c
	.long pe - _start	// PE header offset

pe:
	.ascii "PE\0\0"
	.word 0x8664		// machine: x86-64
	.word 1			// one section
	.long 0			// timestamp
	.long 0, 0		// no symbol table
	.word secs - opt	// optional header size
	.word 0x0206		// exec, no line nums/debug

opt:
	.word 0x20b		// PE32+
	.byte 0, 0		// linker version
	.long filesz - code	// SizeOfCode
	.long 0, 0		// init'd/uninit'd data
	.long efi_main - _start	// entry RVA
	.long code - _start	// BaseOfCode
	.quad 0			// ImageBase (relocatable PIC)
	.long 8, 8		// section/file alignment
	.word 0, 0, 0, 0, 0, 0	// OS/image/subsys versions
	.long 0			// Win32 version
	.long filesz - _start	// SizeOfImage
	.long code - _start	// SizeOfHeaders
	.long 0			// checksum
	.word 10		// subsystem: EFI application
	.word 0			// DLL characteristics
	.quad 0, 0, 0, 0	// stack/heap reserve+commit
	.long 0			// loader flags
	.long 0			// no data directories

secs:
	.ascii ".text\0\0\0"
	.long filesz - code	// VirtualSize
	.long code - _start	// VirtualAddress
	.long filesz - code	// SizeOfRawData
	.long code - _start	// PointerToRawData
	.long 0, 0		// no relocs/line numbers
	.word 0, 0
	.long 0xe0000020	// code | exec | read | write
	.balign 16
code:

efi_main:			// rcx handle, rdx SystemTable
	movq %rcx, %r12
	movq %rdx, %r14
	movq 96(%rdx), %r13	// BootServices
1:
	leaq mapsz(%rip), %rcx	// GetMemoryMap(&sz, buf,
	movq $BUFSZ, (%rcx)	//   &key, &descsz, &descver)
	leaq mapbuf(%rip), %rdx
	leaq mapkey(%rip), %r8
	leaq descsz(%rip), %r9
	subq $40, %rsp		// shadow space + 5th arg
	leaq descver(%rip), %rax
	movq %rax, 32(%rsp)
	call *56(%r13)
	addq $40, %rsp
	movq %r12, %rcx		// ExitBootServices(h, key)
	movq mapkey(%rip), %rdx
	subq $40, %rsp
	call *232(%r13)
	addq $40, %rsp
	testq %rax, %rax
	jnz 1b			// stale map key: take it again
	cli
	movq 104(%r14), %rcx	// config table: the ACPI 2.0
	movq 112(%r14), %rsi	// RSDP -> the 0x5ff0 slot
	leaq acpi_guid(%rip), %rdx	// (BIOS zeroes it)
	movq (%rdx), %r8
	movq 8(%rdx), %r9
7:
	testq %rcx, %rcx
	jz 9f
	cmpq (%rsi), %r8
	jne 8f
	cmpq 8(%rsi), %r9
	jne 8f
	movq 16(%rsi), %rax
	movq %rax, 0x5ff0
	jmp 9f
8:
	addq $24, %rsi
	decq %rcx
	jmp 7b
9:
	call e820_fill
	leaq kernel(%rip), %rsi	// kernel to its link address
	movl $0x8000, %edi
	movl $(kernel_end - kernel), %ecx
	rep movsb
	movq $0x7c00, %rsp	// the BIOS path's stack
	movl $0x8000, %eax
	jmp *%rax

e820_fill:			// UEFI map -> E820 at 0x4000.
	leaq mapbuf(%rip), %rsi	// Adjacent same-type regions
	movq mapsz(%rip), %rcx	// merge: UEFI maps are so
	xorl %ebx, %ebx		// fragmented that the >4 GiB
	movl $0x4008, %edi	// RAM fell off a raw-copy cap
1:
	cmpq descsz(%rip), %rcx
	jb 6f
	cmpl $EMAX, %ebx
	jae 6f
	movl $2, %r8d		// E820 reserved, unless...
	movl (%rsi), %eax	// EFI type: loader/boot-
	cmpl $7, %eax		// services/conventional are
	je 2f			// free after ExitBootServices
	testl %eax, %eax
	jz 3f
	cmpl $4, %eax
	ja 3f
2:
	movl $1, %r8d		// E820 usable
3:
	movq 8(%rsi), %rax	// PhysicalStart
	movq 24(%rsi), %rdx	// NumberOfPages -> bytes
	shlq $12, %rdx
	testl %ebx, %ebx	// merge into the previous
	jz 4f			// entry when contiguous and
	cmpl %r8d, -8(%rdi)	// same type
	jne 4f
	movq -24(%rdi), %r9
	addq -16(%rdi), %r9
	cmpq %rax, %r9
	jne 4f
	addq %rdx, -16(%rdi)
	jmp 5f
4:
	movq %rax, (%rdi)	// append
	movq %rdx, 8(%rdi)
	movl %r8d, 16(%rdi)
	movl $0, 20(%rdi)
	addq $24, %rdi
	incl %ebx
5:
	addq descsz(%rip), %rsi
	subq descsz(%rip), %rcx
	jmp 1b
6:
	movl %ebx, 0x4000	// entry count
	ret

	.balign 8
acpi_guid:			// EFI_ACPI_20_TABLE_GUID
	.quad 0x11d3e4f18868e871
	.quad 0x81883cc7800022bc
mapsz:	.quad 0
mapkey:	.quad 0
descsz:	.quad 0
descver:
	.quad 0
mapbuf:	.skip BUFSZ
	.balign 16
kernel:
	.incbin "build/amd64/kernel.bin"
kernel_end:
filesz:
