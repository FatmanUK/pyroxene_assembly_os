// Pyroxene amd64 read-only ustar filesystem over blk_read.
// The data disk is a POSIX ustar archive: 512-byte
// headers (name asciz at 0, size as octal text at 124,
// magic "ustar" at 257), the file data in the following
// 512-byte blocks, the archive ended by a zero block. The
// walk is sequential — no FAT, no index — and bounded:
// the zero block, a short read or the device's IOERR past
// capacity all stop it. Shell commands: ls (name + hex
// size per line), cat <name> (contents, LF -> CRLF).
// fs_check is the boot proof: it cats boot.txt, whose
// content IS the "PYROXENE FS OK" line. BSP main thread
// only (the blk contract).

	.code64
	.section .text
	.global fs_check, cmd_ls, cmd_cat

fs_hdr:			// %rdi header sector -> %rax 0 a
	call blk_read	// valid header / 1 end or error
	testl %eax, %eax
	jnz 8f
	cmpb $0, blk_buf(%rip)	// zero block: archive end
	jz 8f
	cmpl $0x61747375, blk_buf+257(%rip)	// "usta"
	jne 8f
	cmpb $0x72, blk_buf+261(%rip)		// "r"
	jne 8f
	xorl %eax, %eax
	ret
8:
	movl $1, %eax
	ret

fs_size:		// the octal size field -> %rax
	leaq blk_buf+124(%rip), %rsi
	xorl %eax, %eax
	movl $12, %ecx
1:
	movzbl (%rsi), %edx
	subl $'0', %edx
	cmpl $7, %edx		// NUL or space ends it
	ja 2f
	shlq $3, %rax
	addq %rdx, %rax
	incq %rsi
	decl %ecx
	jnz 1b
2:
	ret

fs_name:		// %rsi arg vs the header name ->
	leaq blk_buf(%rip), %rcx	// %rax 0 equal
1:
	movzbl (%rcx), %eax
	movzbl (%rsi), %edx
	cmpb $' ', %dl		// the arg ends at NUL or
	jne 2f			// a separating space
	xorl %edx, %edx
2:
	cmpl %edx, %eax
	jne 8f
	testl %eax, %eax
	jz 9f
	incq %rcx
	incq %rsi
	jmp 1b
8:
	movl $1, %eax
	ret
9:
	xorl %eax, %eax
	ret

fs_put:			// print blk_buf[0..%rdi), LF->CRLF
	pushq %rbp
	movq %rdi, %rbp		// end (con_* keep %rdi)
	xorl %edi, %edi
1:
	cmpq %rbp, %rdi
	jae 9f
	leaq blk_buf(%rip), %rax
	movb (%rax,%rdi), %bl
	cmpb $10, %bl
	jne 2f
	movb $13, %bl
	call con_putc
	movb $10, %bl
2:
	call con_putc
	incq %rdi
	jmp 1b
9:
	popq %rbp
	ret

cmd_ls:			// walk the headers: name + size
	pushq %rbp
	xorl %ebp, %ebp		// header sector
1:
	movq %rbp, %rdi
	call fs_hdr
	testl %eax, %eax
	jnz 9f
	leaq blk_buf(%rip), %rsi
	call con_puts		// the name (asciz field)
	movb $' ', %bl
	call con_putc
	call fs_size
	movq %rax, %rdi		// keep the size (con_*
	call con_puthex		// preserve %rdi)
	leaq f_nl(%rip), %rsi
	call con_puts
	movq %rdi, %rax		// advance past the data
	addq $511, %rax
	shrq $9, %rax
	leaq 1(%rbp,%rax), %rbp
	jmp 1b
9:
	popq %rbp
	ret

cmd_cat:		// cat <name>: the contents, or ?
	pushq %rbp
	pushq %r12
	pushq %r13
	pushq %r14
	movq %rsi, %rbp		// the <name> argument
	xorl %r12d, %r12d	// header sector
1:
	movq %r12, %rdi
	call fs_hdr
	testl %eax, %eax
	jnz 8f			// end: not found
	movq %rbp, %rsi
	call fs_name
	testl %eax, %eax
	jz 2f
	call fs_size		// no match: skip the data
	addq $511, %rax
	shrq $9, %rax
	leaq 1(%r12,%rax), %r12
	jmp 1b
2:
	call fs_size
	movq %rax, %r13		// remaining bytes
	incq %r12		// first data sector
3:
	testq %r13, %r13
	jz 9f
	movq %r12, %rdi
	call blk_read
	testl %eax, %eax
	jnz 8f
	movq $512, %r14		// chunk = min(512, left)
	cmpq %r14, %r13
	cmovbq %r13, %r14
	subq %r14, %r13
	movq %r14, %rdi
	call fs_put
	incq %r12
	jmp 3b
8:
	leaq e_nof(%rip), %rsi
	call con_puts
9:
	popq %r14
	popq %r13
	popq %r12
	popq %rbp
	ret

fs_check:	// boot proof: cat boot.txt — its content
	movl blk_io(%rip), %eax	// IS the FS OK line
	testl %eax, %eax
	jz 9f
	leaq f_boot(%rip), %rsi
	jmp cmd_cat		// tail
9:
	ret

	.section .rodata
f_boot:	.asciz "boot.txt"
e_nof:	.asciz "?\r\n"
f_nl:	.asciz "\r\n"
