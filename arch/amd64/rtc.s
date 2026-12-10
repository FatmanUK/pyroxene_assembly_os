// Pyroxene amd64 wall clock: the MC146818 CMOS RTC at
// ports 0x70/0x71. The index written to 0x70 keeps bit 7
// clear (it is the NMI gate, not part of the index). A
// snapshot waits out UIP (status A bit 7) and re-reads
// until two passes agree; values are BCD unless status B
// bit 2 says binary (QEMU: BCD, 24-hour). rtc_check
// prints "PYROXENE DATE YYYY-MM-DD HH:MM:SS"; the
// shell's date command is the same routine.

	.code64
	.section .text
	.global rtc_check, cmd_date

cmos_rd:		// %cl index -> %al
	movb %cl, %al
	outb %al, $0x70
	inb $0x71, %al
	ret

rtc_pass:	// wait out UIP, read the 7 registers
1:		// into rtcv (s m h d mo y c order)
	movb $0x0a, %cl
	call cmos_rd
	testb $0x80, %al	// update in progress?
	jnz 1b
	xorl %edx, %edx
2:
	leaq rtcidx(%rip), %rsi
	movb (%rsi,%rdx), %cl
	call cmos_rd
	leaq rtcv(%rip), %rsi
	movb %al, (%rsi,%rdx)
	incl %edx
	cmpl $7, %edx
	jb 2b
	ret

rtc_read:	// stable snapshot, converted to binary
	call rtc_pass
1:
	movq rtcv(%rip), %rax	// byte 7 stays 0
	movq %rax, rtcw(%rip)
	call rtc_pass
	movq rtcv(%rip), %rax
	cmpq rtcw(%rip), %rax	// torn by an update?
	jne 1b
	movb $0x0b, %cl		// status B bit 2: binary
	call cmos_rd
	testb $4, %al
	jnz 9f
	xorl %edx, %edx		// BCD -> binary
2:
	leaq rtcv(%rip), %rsi
	movb (%rsi,%rdx), %al
	movb %al, %cl
	shrb $4, %al		// hi * 10 + lo
	andb $0x0f, %cl
	movzbl %al, %eax
	leal (%rax,%rax,4), %eax
	addl %eax, %eax
	addb %cl, %al
	movb %al, (%rsi,%rdx)
	incl %edx
	cmpl $7, %edx
	jb 2b
9:
	ret

dig2:		// %al 0-99 -> two digits at (%rdi), +2
	movzbw %al, %ax
	movb $10, %cl
	divb %cl		// %al quot, %ah rem
	addb $'0', %al
	movb %al, (%rdi)
	movb %ah, %al
	addb $'0', %al
	movb %al, 1(%rdi)
	addq $2, %rdi
	ret

date_fmt:	// rtcv (binary) -> the dbuf digits
	pushq %rdi		// (separators are preset)
	leaq dbuf + 14(%rip), %rdi
	movb rtcv + 6(%rip), %al	// century
	call dig2
	movb rtcv + 5(%rip), %al	// year
	call dig2
	incq %rdi
	movb rtcv + 4(%rip), %al	// month
	call dig2
	incq %rdi
	movb rtcv + 3(%rip), %al	// day
	call dig2
	incq %rdi
	movb rtcv + 2(%rip), %al	// hour
	call dig2
	incq %rdi
	movb rtcv + 1(%rip), %al	// minute
	call dig2
	incq %rdi
	movb rtcv(%rip), %al		// second
	call dig2
	popq %rdi
	ret

rtc_check:
cmd_date:	// read, format, print the DATE line
	call rtc_read
	call date_fmt
	leaq dbuf(%rip), %rsi
	jmp con_puts

	.section .rodata
rtcidx:	.byte 0, 2, 4, 7, 8, 9, 0x32	// s m h d mo y c

	.section .data
	.balign 8
rtcv:	.quad 0			// 7 value bytes + 1 zero
rtcw:	.quad 0			// the compare copy
dbuf:	.asciz "PYROXENE DATE 0000-00-00 00:00:00\r\n"
