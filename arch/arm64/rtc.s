// Pyroxene arm64 wall clock: PL031 RTC, base from the DTB
// ("arm,pl031", fdt_rtc; QEMU virt default 0x09010000
// preset — inside the already-mapped device GiB). RTC_DR
// (+0) counts epoch seconds; the civil split is the
// era-of-400-years days algorithm (all unsigned: epoch
// dates only). rtc_check prints "PYROXENE DATE
// YYYY-MM-DD HH:MM:SS"; the shell's date command is the
// same routine.

	.section .text
	.global rtc_check, cmd_date

rtc_civil:	// x0 epoch seconds -> rtcv s/m/h, then
	ldr x10, =86400		// the date from the days
	udiv x11, x0, x10
	msub x12, x11, x10, x0	// seconds of the day
	mov x10, #3600
	udiv x13, x12, x10	// hour
	msub x12, x13, x10, x12
	mov x10, #60
	udiv x14, x12, x10	// minute
	msub x15, x14, x10, x12	// second
	ldr x9, =rtcv
	strb w15, [x9]
	strb w14, [x9, #1]
	strb w13, [x9, #2]
	mov x0, x11
	b date_split

date_split:	// x0 days since 1970 -> era x11,
	ldr x10, =719468	// yoe x13, doy x12 -> date_md
	add x0, x0, x10		// z: days since 0000-03-01
	ldr x10, =146097	// days per 400-year era
	udiv x11, x0, x10	// era
	msub x12, x11, x10, x0	// day of era
	mov x10, #1460
	udiv x13, x12, x10
	sub x13, x12, x13	// doe - doe/1460
	mov x10, #36524
	udiv x14, x12, x10
	add x13, x13, x14	// + doe/36524
	ldr x10, =146096
	udiv x14, x12, x10
	sub x13, x13, x14	// - doe/146096
	mov x10, #365
	udiv x13, x13, x10	// year of era
	mul x14, x13, x10	// 365*yoe + yoe/4 - yoe/100
	lsr x15, x13, #2
	add x14, x14, x15
	mov x10, #100
	udiv x15, x13, x10
	sub x14, x14, x15
	sub x12, x12, x14	// day of year (March-based)
	b date_md

date_md:	// era x11, yoe x13, doy x12 -> rtcv
	ldr x9, =rtcv		// d/mo/y/c
	add x14, x12, x12, lsl #2
	add x14, x14, #2	// mp = (5*doy + 2) / 153
	mov x10, #153
	udiv x14, x14, x10
	mul x15, x14, x10	// d = doy -
	add x15, x15, #2	//     (153*mp + 2)/5 + 1
	mov x10, #5
	udiv x15, x15, x10
	sub x12, x12, x15
	add x12, x12, #1
	cmp x14, #10		// m = mp+3, or mp-9 past Dec
	b.lo 1f
	sub x14, x14, #9
	b 2f
1:
	add x14, x14, #3
2:
	mov x10, #400		// y = era*400 + yoe (+1 in
	madd x13, x11, x10, x13	// Jan/Feb: March-based year)
	cmp x14, #2
	b.hi 3f
	add x13, x13, #1
3:
	strb w12, [x9, #3]	// day
	strb w14, [x9, #4]	// month
	mov x10, #100
	udiv x11, x13, x10
	msub x12, x11, x10, x13
	strb w12, [x9, #5]	// year % 100
	strb w11, [x9, #6]	// century
	ret

dig2:		// w0 0-99 -> two digits at [x19], += 2
	mov w10, #10
	udiv w11, w0, w10
	msub w12, w11, w10, w0
	add w11, w11, #'0'
	strb w11, [x19]
	add w12, w12, #'0'
	strb w12, [x19, #1]
	add x19, x19, #2
	ret

date_fmt:	// rtcv -> the dbuf digits (separators
	stp x29, x30, [sp, #-16]!	// are preset)
	stp x19, x20, [sp, #-16]!
	ldr x19, =dbuf + 14
	ldr x20, =rtcv
	ldrb w0, [x20, #6]	// century
	bl dig2
	ldrb w0, [x20, #5]	// year
	bl dig2
	add x19, x19, #1
	ldrb w0, [x20, #4]	// month
	bl dig2
	add x19, x19, #1
	ldrb w0, [x20, #3]	// day
	bl dig2
	add x19, x19, #1
	ldrb w0, [x20, #2]	// hour
	bl dig2
	add x19, x19, #1
	ldrb w0, [x20, #1]	// minute
	bl dig2
	add x19, x19, #1
	ldrb w0, [x20]		// second
	bl dig2
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

rtc_check:
cmd_date:	// read, convert, print the DATE line
	stp x29, x30, [sp, #-16]!
	ldr x9, =rtc_base
	ldr x9, [x9]
	ldr w0, [x9]		// RTC_DR: epoch seconds
	bl rtc_civil
	bl date_fmt
	ldr x0, =dbuf
	bl con_puts
	ldp x29, x30, [sp], #16
	ret

	.section .data
	.balign 8
rtcv:	.quad 0			// s m h d mo y c + 1 zero
dbuf:	.asciz "PYROXENE DATE 0000-00-00 00:00:00\r\n"
