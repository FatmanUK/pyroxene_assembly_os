// Pyroxene x86 memory discovery report.
// The boot sector leaves the BIOS E820 map at 0x4000
// (dword count, 24-byte entries from 0x4008). mem_init
// prints each entry and records the largest usable
// (type 1) region at or above 1 MiB for the allocator.
// 32-bit port: entries with a non-zero high dword in base
// or length are reported but never selected (PAE is out
// of scope for the x86 target).

	.code32
	.section .text
	.global mem_init

	.set MAPC, 0x4000
	.set MAPE, 0x4008

mem_init:
	pushl %ebp
	movl $0, best_len
	movl $MAPE, %edi
	movl MAPC, %ebp
	testl %ebp, %ebp
	jz 2f
1:
	call mem_print_entry
	call mem_consider
	addl $24, %edi
	decl %ebp
	jnz 1b
2:
	popl %ebp
	ret

mem_print_entry:		// %edi -> E820 entry
	movl $m_base, %esi
	call con_puts
	movl 4(%edi), %eax
	call con_puthex
	movl 0(%edi), %eax
	call con_puthex
	movl $m_size, %esi
	call con_puts
	movl 12(%edi), %eax
	call con_puthex
	movl 8(%edi), %eax
	call con_puthex
	movl $m_type, %esi
	call con_puts
	movl 16(%edi), %eax
	call con_puthex
	movl $m_nl, %esi
	call con_puts
	ret

mem_consider:			// keep largest usable >=1MiB
	cmpl $1, 16(%edi)	// type: usable RAM
	jne 1f
	cmpl $0, 4(%edi)	// base above 4 GiB: skip
	jne 1f
	cmpl $0, 12(%edi)	// length above 4 GiB: skip
	jne 1f
	cmpl $0x100000, 0(%edi)
	jb 1f
	movl 8(%edi), %eax
	cmpl best_len, %eax
	jbe 1f
	movl %eax, best_len
	movl 0(%edi), %eax
	movl %eax, best_base
1:
	ret

	.section .rodata
m_base:	.asciz "PYROXENE MEM base="
m_size:	.asciz " size="
m_type:	.asciz " type="
m_nl:	.asciz "\r\n"

	.section .data
	.global best_base, best_len
	.balign 4
best_base:
	.long 0
best_len:
	.long 0
