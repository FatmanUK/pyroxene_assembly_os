// Pyroxene amd64 ustar filesystem over blk_read and
// blk_write. The data disk is a POSIX ustar archive:
// 512-byte headers (name asciz at 0, size as octal text
// at 124, checksum at 148, magic "ustar" at 257), the
// file data in the following 512-byte blocks, the
// archive ended by a zero block. The walk is sequential
// — no FAT, no index — and bounded: the zero block, a
// short read or the device's IOERR past capacity all
// stop it. Shell commands: ls (name + hex size per
// line), cat <name> (contents, LF -> CRLF), put <name>
// (create). fs_check is the boot proof: it cats
// boot.txt, whose content IS the "PYROXENE FS OK" line;
// put_check creates note.txt whose content IS the PUT OK
// line. fs_load is the program loader: one file into up
// to 4 fresh pmm pages (plist; zeroed, non-contiguous),
// the task-owned code pages of an exec'd task, mapped
// consecutively at UBASE. fs_new (M42) appends a file:
// header with a REAL checksum (host tar verifies it;
// fs_hdr never does) + one data sector + the two zero
// end blocks, all staged in blk_buf strictly AFTER the
// walk's last read — content must NOT alias blk_buf.
// BSP main thread only (the blk + pmm contracts).

	.code64
	.section .text
	.global fs_check, cmd_ls, cmd_cat, fs_load
	.global fs_new, put_check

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

fs_load:	// %rsi name -> %rax the page count (the
	pushq %rbp	// zeroed pages in plist, to run at
	pushq %r12	// UBASE), or 0: missing, > 16 KiB,
	pushq %r13	// pmm full, read error. BSP main
	pushq %r14	// thread only.
	pushq %r15
	call fs_find
	testl %eax, %eax
	jnz 8f
	cmpq $16384, %rdx
	ja 8f
	movq %rdi, %r12		// first data sector
	leaq 511(%rdx), %r13
	shrq $9, %r13		// whole sectors (ustar pads
	leaq 4095(%rdx), %r15	// data blocks with zeros)
	shrq $12, %r15		// pages
	xorl %r14d, %r14d	// allocated so far
1:
	cmpq %r15, %r14
	jae 2f
	call fs_pg		// a zeroed page: pmm pages
	testq %rax, %rax	// are NOT zeroed at alloc
	jz 7f
	incq %r14
	jmp 1b
2:
	call fs_rdin
	testl %eax, %eax
	jnz 7f
	movq %r15, %rax		// loaded: the page count
	jmp 9f
7:
	testq %r14, %r14	// unwind what was allocated
	jz 8f
	decq %r14
	leaq plist(%rip), %rax
	movq (%rax,%r14,8), %rax
	call pmm_free
	jmp 7b
8:
	xorl %eax, %eax
9:
	popq %r15
	popq %r14
	popq %r13
	popq %r12
	popq %rbp
	ret

fs_pg:		// internal: a zeroed page into
	call pmm_alloc	// plist[%r14] -> %rax (0 = full)
	testq %rax, %rax
	jz 9f
	leaq plist(%rip), %rcx
	movq %rax, (%rcx,%r14,8)
	movq %rax, %rdi
	pushq %rax
	xorl %eax, %eax
	movl $512, %ecx
	rep stosq
	popq %rax
9:
	ret

fs_rdin:	// internal: %r13 sectors from %r12 into
	pushq %rbp	// the plist pages -> %eax 0 ok / 1
	xorl %ebp, %ebp	// read error (fs_load's registers).
1:
	cmpq %r13, %rbp
	jae 9f
	leaq (%r12,%rbp), %rdi
	call blk_read
	testl %eax, %eax
	jnz 8f
	movq %rbp, %rdi		// dst = plist[s/8] +
	shrq $3, %rdi		// (s%8)*512
	leaq plist(%rip), %rax
	movq (%rax,%rdi,8), %rdi
	movq %rbp, %rax
	andq $7, %rax
	shlq $9, %rax
	addq %rax, %rdi
	leaq blk_buf(%rip), %rsi
	movl $512, %ecx
	rep movsb
	incq %rbp
	jmp 1b
8:
	movl $1, %eax
	jmp 7f
9:
	xorl %eax, %eax
7:
	popq %rbp
	ret

fs_check:	// boot proof: cat boot.txt — its content
	movl blk_cmn(%rip), %eax	// IS the FS OK line
	testl %eax, %eax
	jz 9f
	leaq f_boot(%rip), %rsi
	jmp cmd_cat		// tail
9:
	ret

fs_oct:		// %rax val, %rdi dst, %ecx digits:
	leaq -1(%rdi,%rcx), %rsi	// zero-padded octal
1:				// text, no terminator
	movl %eax, %edx
	andl $7, %edx
	addl $'0', %edx
	movb %dl, (%rsi)
	shrq $3, %rax
	decq %rsi
	decl %ecx
	jnz 1b
	ret

fs_end:		// -> %rax the append slot (the first
	pushq %rbp	// end-of-archive sector) or -1:
	xorl %ebp, %ebp	// error, corrupt, past capacity
1:
	movq %rbp, %rdi
	call fs_hdr
	testl %eax, %eax
	jnz 2f
	call fs_size		// a file: skip its data
	addq $511, %rax
	shrq $9, %rax
	leaq 1(%rbp,%rax), %rbp
	jmp 1b
2:
	movq %rbp, %rdi		// end OR error: re-read to
	call blk_read		// tell them apart — a bad
	testl %eax, %eax	// magic mid-archive is
	jnz 8f			// corrupt, refuse to append
	cmpb $0, blk_buf(%rip)
	jne 8f
	movq %rbp, %rax
	jmp 9f
8:
	movq $-1, %rax
9:
	popq %rbp
	ret

fs_sum:		// internal: the ustar checksum — sum the
	leaq blk_buf(%rip), %rcx	// header with the
	movb $' ', %al		// field as 8 spaces, then
	movl $8, %edx		// "%06o\0 " into it
1:
	movb %al, 147(%rcx,%rdx)
	decl %edx
	jnz 1b
	xorl %eax, %eax
	xorl %edx, %edx
2:
	movzbl (%rcx,%rdx), %esi
	addl %esi, %eax
	incl %edx
	cmpl $512, %edx
	jb 2b
	leaq blk_buf+148(%rip), %rdi
	movl $6, %ecx
	call fs_oct
	movb $0, blk_buf+154(%rip)
	movb $' ', blk_buf+155(%rip)
	ret

fs_mkhdr:	// internal (fs_new's regs): a valid ustar
	xorl %eax, %eax	// header for the file in blk_buf
	call bfill
	leaq blk_buf(%rip), %rdi
	movq %rbp, %rsi		// the name, NUL or space
1:				// ended (fs_name's rule)
	movzbl (%rsi), %eax
	cmpb $' ', %al
	je 2f
	testb %al, %al
	jz 2f
	movb %al, (%rdi)
	incq %rdi
	incq %rsi
	jmp 1b
2:
	movl $420, %eax		// mode 0644; uid/gid 0
	leaq blk_buf+100(%rip), %rdi
	movl $7, %ecx
	call fs_oct
	xorl %eax, %eax
	leaq blk_buf+108(%rip), %rdi
	movl $7, %ecx
	call fs_oct
	xorl %eax, %eax
	leaq blk_buf+116(%rip), %rdi
	movl $7, %ecx
	call fs_oct
	movq %r13, %rax		// size; mtime 0
	leaq blk_buf+124(%rip), %rdi
	movl $11, %ecx
	call fs_oct
	xorl %eax, %eax
	leaq blk_buf+136(%rip), %rdi
	movl $11, %ecx
	call fs_oct
	movb $'0', blk_buf+156(%rip)	// typeflag
	movl $0x61747375, blk_buf+257(%rip)	// "ustar"
	movb $'r', blk_buf+261(%rip)	// (+ the NUL bfill
	movw $0x3030, blk_buf+263(%rip)	// left) and "00"
	jmp fs_sum		// tail: the checksum

fs_wdat:	// internal (fs_new's regs): the content
	xorl %eax, %eax	// sector, then the two zero blocks
	call bfill	// that end the archive -> %eax
	leaq blk_buf(%rip), %rdi
	movq %r12, %rsi
	movq %r13, %rcx
	rep movsb
	leaq 1(%r14), %rdi
	call blk_write
	testl %eax, %eax
	jnz 9f
	xorl %eax, %eax
	call bfill
	leaq 2(%r14), %rdi
	call blk_write
	testl %eax, %eax
	jnz 9f
	leaq 3(%r14), %rdi
	call blk_write
9:
	ret

fs_new:		// %rsi name, %rdi content (NOT blk_buf),
	pushq %rbp	// %rdx len <= 512: append the file
	pushq %r12	// to the archive -> %eax 0 ok / 1.
	pushq %r13	// BSP main thread only.
	pushq %r14
	movq %rsi, %rbp
	movq %rdi, %r12
	movq %rdx, %r13
	movl blk_cmn(%rip), %eax
	testl %eax, %eax
	jz 8f
	cmpb $0, (%rbp)		// empty name
	jz 8f
	cmpq $512, %r13		// one data sector max
	ja 8f
	call fs_end
	testq %rax, %rax
	js 8f
	movq %rax, %r14		// slot: hdr+data+2 zero
	addq $4, %rax		// blocks must stay below
	cmpq blk_cap(%rip), %rax	// the wblk scratch
	jae 8f			// sector (blk_cap-1)
	call fs_mkhdr
	movq %r14, %rdi
	call blk_write
	testl %eax, %eax
	jnz 8f
	call fs_wdat
	testl %eax, %eax
	jnz 8f
	xorl %eax, %eax
	jmp 9f
8:
	movl $1, %eax
9:
	popq %r14
	popq %r13
	popq %r12
	popq %rbp
	ret

put_check:	// boot proof: create note.txt, whose
	movl blk_cmn(%rip), %eax	// content IS the PUT OK
	testl %eax, %eax	// line, then cat it. A
	jz 9f			// persisted image already
	leaq f_note(%rip), %rsi	// has one: skip the write
	call fs_find		// (idempotent re-boot)
	testl %eax, %eax
	jz 1f
	leaq f_note(%rip), %rsi
	leaq s_putc(%rip), %rdi
	movl $16, %edx
	call fs_new
	testl %eax, %eax
	jnz 9f
1:
	leaq f_note(%rip), %rsi
	jmp cmd_cat		// tail
9:
	ret

	.section .rodata
f_boot:	.asciz "boot.txt"
f_note:	.asciz "note.txt"
s_putc:	.asciz "PYROXENE PUT OK\n"
e_nof:	.asciz "?\r\n"
f_nl:	.asciz "\r\n"

	.section .data
	.global plist		// fs_load's page list (BSP
	.balign 8		// main thread, like blk_buf)
plist:	.quad 0, 0, 0, 0
