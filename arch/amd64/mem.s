// Pyroxene amd64 memory discovery report.
// The boot sector leaves the BIOS E820 map at 0x4000
// (dword count, 24-byte entries from 0x4008). mem_init
// prints each entry and records the largest usable
// (type 1) region at or above 1 MiB for the allocator.
// NOTE: only the low 2 MiB are identity-mapped so far;
// the map itself (low memory) is reachable, chosen
// regions may not be until paging grows.

	.code64
	.section .text
	.global mem_init

	.set MAPC, 0x4000
	.set MAPE, 0x4008

mem_init:
	pushq %rbp
	movq $0, best_len(%rip)
	movq $0, ram_end(%rip)
	movq $MAPE, %rdi
	movl MAPC, %ebp
	testl %ebp, %ebp
	jz 2f
1:
	call mem_print_entry
	call mem_consider
	addq $24, %rdi
	decl %ebp
	jnz 1b
2:
	popq %rbp
	ret

mem_print_entry:		// %rdi -> E820 entry
	leaq m_base(%rip), %rsi
	call con_puts
	movq 0(%rdi), %rax
	call con_puthex
	leaq m_size(%rip), %rsi
	call con_puts
	movq 8(%rdi), %rax
	call con_puthex
	leaq m_type(%rip), %rsi
	call con_puts
	movl 16(%rdi), %eax
	call con_puthex
	leaq m_nl(%rip), %rsi
	call con_puts
	ret

mem_consider:			// keep largest usable >=1MiB
	cmpl $1, 16(%rdi)	// type: usable RAM
	jne 1f
	movq 0(%rdi), %rax	// highest usable end: the map
	addq 8(%rdi), %rax	// must reach it (ACPI reclaim
	cmpq ram_end(%rip), %rax	// holes sit between
	jbe 2f			// usable regions)
	movq %rax, ram_end(%rip)
2:
	movq 0(%rdi), %rax
	cmpq $0x100000, %rax
	jb 1f
	movq 8(%rdi), %rax
	cmpq best_len(%rip), %rax
	jbe 1f
	movq %rax, best_len(%rip)
	movq 0(%rdi), %rax
	movq %rax, best_base(%rip)
1:
	ret

	.section .rodata
m_base:	.asciz "PYROXENE MEM base="
m_size:	.asciz " size="
m_type:	.asciz " type="
m_nl:	.asciz "\r\n"

	.section .data
	.global best_base, best_len, ram_end
	.balign 8
best_base:
	.quad 0
best_len:
	.quad 0
ram_end:
	.quad 0			// highest usable region's end
