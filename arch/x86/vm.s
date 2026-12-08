// Pyroxene x86 paging: identity map all discovered RAM
// with 4 MiB PSE pages from one page directory in .bss
// (zeroed at runtime — .bss is not in the loaded image).
// PSE exists on every QEMU CPU model; 486-era hardware is
// out of scope. vm_test proves the mapping by writing a
// magic to the last page of RAM.

	.code32
	.section .text
	.global vm_init, vm_test

vm_init:
	movl $pd, %edi		// zero the directory
	xorl %eax, %eax
	movl $1024, %ecx
	rep stosl
	movl best_base, %eax	// entries = ceil(end / 4MiB)
	addl best_len, %eax
	addl $0x3fffff, %eax
	shrl $22, %eax
	movl %eax, %ecx
	movl $pd, %edi
	xorl %eax, %eax		// physical address cursor
1:
	movl %eax, %edx
	orl $0x87, %edx		// P | RW | US | PS (4 MiB;
				// US: ring-3 tasks, user.s)
	movl %edx, (%edi)
	addl $4, %edi
	addl $0x400000, %eax
	loop 1b
	movl %cr4, %eax
	orl $0x10, %eax		// CR4.PSE
	movl %eax, %cr4
	movl $pd, %eax
	movl %eax, %cr3
	movl %cr0, %eax
	orl $0x80000000, %eax	// CR0.PG
	movl %eax, %cr0
	ret

vm_test:			// magic to the last RAM page
	movl best_base, %eax
	addl best_len, %eax
	subl $0x1000, %eax
	movl $0x50595258, (%eax)
	cmpl $0x50595258, (%eax)
	jne 1f
	movl $v_ok, %esi
	call con_puts
1:
	ret

	.section .rodata
v_ok:	.asciz "PYROXENE VM OK\r\n"

	.section .bss
	.balign 4096
pd:	.skip 4096
