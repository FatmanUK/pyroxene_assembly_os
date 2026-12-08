// Pyroxene amd64 CPU discovery via ACPI. The RSDP comes
// from the 0x5ff0 slot when the UEFI loader filled it
// (config table, ACPI 2.0 GUID); the BIOS path zeroes
// that slot and the kernel scans the EBDA and the
// 0xe0000-0xfffff BIOS area for "RSD PTR " (validated by
// the v1 checksum both ways). XSDT (RSDT fallback) leads
// to the MADT, whose enabled type-0 entries fill
// cpu_ids/cpu_total for smp_init. Runs after vm_init: the
// XSDT lives in high RAM. On any failure the QEMU
// defaults (ids 0-3, 4 CPUs) preset in .data survive.

	.code64
	.section .text
	.global acpi_init, cpu_ids, cpu_total

acpi_init:
	pushq %rbx
	movq 0x5ff0, %rax	// the UEFI loader's slot
	call rsdp_ok
	testq %rax, %rax
	jnz 2f
	movzwq 0x40e, %rax	// EBDA, first KiB
	shlq $4, %rax
	leaq 0x400(%rax), %rbx
	call rsdp_scan
	testq %rax, %rax
	jnz 2f
	movq $0xe0000, %rax	// the BIOS area
	movq $0x100000, %rbx
	call rsdp_scan
	testq %rax, %rax
	jz 9f
2:
	call madt_find
	testq %rax, %rax
	jz 9f
	call madt_cpus
9:
	call cpus_report
	popq %rbx
	ret

rsdp_ok:		// %rax candidate -> %rax or 0.
	testq %rax, %rax	// Clobbers %rcx %rdx %rsi.
	jz 2f
	movq $0x2052545020445352, %rcx	// "RSD PTR "
	cmpq (%rax), %rcx
	jne 1f
	movq %rax, %rsi		// v1 checksum: 20 bytes
	movl $20, %ecx
	xorl %edx, %edx
3:
	addb (%rsi), %dl
	incq %rsi
	decl %ecx
	jnz 3b
	testb %dl, %dl
	jz 2f
1:
	xorl %eax, %eax
2:
	ret

rsdp_scan:	// %rax start, %rbx end, 16-byte steps
	pushq %r12	// -> %rax RSDP or 0
	movq %rax, %r12
1:
	cmpq %rbx, %r12
	jae 2f
	movq %r12, %rax
	call rsdp_ok
	testq %rax, %rax
	jnz 3f
	addq $16, %r12
	jmp 1b
2:
	xorl %eax, %eax
3:
	popq %r12
	ret

madt_find:	// %rax RSDP -> %rax MADT or 0
	pushq %rbx
	pushq %r12
	pushq %r13
	movl $8, %ebx		// XSDT: 8-byte entries
	cmpb $2, 15(%rax)
	jb 1f
	movq 24(%rax), %r12
	testq %r12, %r12
	jnz 2f
1:
	movl $4, %ebx		// RSDT fallback
	movl 16(%rax), %r12d
	testl %r12d, %r12d
	jz 4f
2:
	movl 4(%r12), %ecx	// SDT length
	leaq (%r12,%rcx), %r13	// table end
	leaq 36(%r12), %r12	// first entry
3:
	cmpq %r13, %r12
	jae 4f
	movl (%r12), %eax
	cmpl $4, %ebx
	je 5f
	movq (%r12), %rax	// XSDT entries are quads
5:
	cmpl $0x43495041, (%rax)	// "APIC"
	je 6f
	addq %rbx, %r12
	jmp 3b
4:
	xorl %eax, %eax
6:
	popq %r13
	popq %r12
	popq %rbx
	ret

madt_cpus:	// %rax MADT: enabled type-0 LAPIC ids
	movl 4(%rax), %ecx	// -> cpu_ids + cpu_total.
	leaq (%rax,%rcx), %rdx	// Clobbers %rbx (caller
	leaq 44(%rax), %rax	// saves).
	xorl %ecx, %ecx
	leaq cpu_ids(%rip), %rsi
1:
	cmpq %rdx, %rax
	jae 2f
	cmpl $8, %ecx		// id array cap
	jae 2f
	cmpb $0, (%rax)		// type 0: local APIC
	jne 3f
	testb $1, 4(%rax)	// enabled flag
	jz 3f
	movb 3(%rax), %bl
	movb %bl, (%rsi,%rcx)
	incl %ecx
3:
	movzbl 1(%rax), %ebx	// entry length
	addq %rbx, %rax
	jmp 1b
2:
	testl %ecx, %ecx	// none found: keep defaults
	jz 4f
	movl %ecx, cpu_total(%rip)
4:
	ret

cpus_report:
	pushq %rbx
	leaq s_cpus(%rip), %rsi
	call con_puts
	movl cpu_total(%rip), %ebx
	addl $'0', %ebx
	call con_putc
	leaq s_nl(%rip), %rsi
	call con_puts
	popq %rbx
	ret

	.section .rodata
s_cpus:	.asciz "PYROXENE CPUS "
s_nl:	.asciz "\r\n"

	.section .data
	.balign 8
cpu_ids:
	.byte 0, 1, 2, 3, 0, 0, 0, 0	// QEMU defaults: a
cpu_total:				// failed walk still
	.long 4				// boots -smp 4
