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
// content IS the "PYROXENE FS OK" line. fs_load is the
// program loader: one file into one fresh pmm page
// (zeroed tail), the task-owned code page of an exec'd
// task. BSP main thread only (the blk + pmm contracts).

	.code64
	.section .text
	.global fs_check, cmd_ls, cmd_cat, fs_load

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

fs_find:	// %rsi name -> %eax 0 found (%rdi first
	pushq %rbp	// data sector, %rdx size) / 1 not.
	pushq %r12	// Leaves the HEADER in blk_buf.
	movq %rsi, %rbp		// the name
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
	movq %rax, %rdx
	leaq 1(%r12), %rdi	// first data sector
	xorl %eax, %eax
	jmp 9f
8:
	movl $1, %eax
9:
	popq %r12
	popq %rbp
	ret

cmd_cat:		// cat <name>: the contents, or ?
	pushq %r12
	pushq %r13
	pushq %r14
	call fs_find
	testl %eax, %eax
	jnz 8f
	movq %rdi, %r12		// data sector
	movq %rdx, %r13		// remaining bytes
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
	ret

fs_load:	// %rsi name -> %rax a fresh page holding
	pushq %rbp	// the file, or 0 (missing, > 4096,
	pushq %r12	// pmm full, read error). The tail is
	pushq %r13	// zeroed. BSP main thread only.
	pushq %r14
	call fs_find
	testl %eax, %eax
	jnz 8f
	cmpq $4096, %rdx
	ja 8f
	movq %rdi, %r12		// first data sector
	leaq 511(%rdx), %r13
	shrq $9, %r13		// whole sectors (ustar pads
	call pmm_alloc		// data blocks with zeros)
	testq %rax, %rax
	jz 8f
	movq %rax, %rbp		// the page...
	movq %rax, %r14		// ...and the write cursor
	movq %rax, %rdi		// zero it first: pmm pages
	xorl %eax, %eax		// are NOT zeroed at alloc
	movl $512, %ecx
	rep stosq
	call fs_rdin
	testl %eax, %eax
	jz 9f
	movq %rbp, %rax		// read error: give it back
	call pmm_free
8:
	xorl %eax, %eax
	jmp 7f
9:
	movq %rbp, %rax
7:
	popq %r14
	popq %r13
	popq %r12
	popq %rbp
	ret

fs_rdin:	// internal: %r13 sectors from %r12 into
1:			// %r14 -> %eax 0 ok / 1 read error.
	testq %r13, %r13	// Runs on fs_load's registers;
	jz 9f			// advances %r12/%r14.
	movq %r12, %rdi
	call blk_read
	testl %eax, %eax
	jnz 8f
	leaq blk_buf(%rip), %rsi
	movq %r14, %rdi
	movl $512, %ecx
	rep movsb
	movq %rdi, %r14
	incq %r12
	decq %r13
	jmp 1b
8:
	movl $1, %eax
	ret
9:
	xorl %eax, %eax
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
