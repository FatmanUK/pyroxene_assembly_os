// Pyroxene arm64 memory discovery: minimal FDT walk.
// QEMU virt hands the DTB address in x0 at entry (the
// kernel saves it to dtb_ptr). Every FDT field is
// big-endian: rev after each load. Finds the first node
// named "memory" or "memory@...", reads its "reg"
// property (u64 base, u64 size), prints one MEM line and
// records base/size for the allocator.
// Walker state: x19 struct cursor, x20 strings base,
// x21 in-memory-node flag (con_* preserve x19+).

	.section .text
	.global mem_init

	.set T_BEGIN, 1
	.set T_END, 2
	.set T_PROP, 3
	.set T_NOP, 4
	.set T_STOP, 9

fdt_check:			// x0: candidate -> x0 or 0
	cbz x0, 2f
	ldr w1, [x0]		// magic, BE
	rev w1, w1
	ldr w2, =0xd00dfeed
	cmp w1, w2
	b.eq 2f
	mov x0, #0
2:
	ret

mem_init:
	stp x29, x30, [sp, #-16]!
	stp x19, x20, [sp, #-16]!
	stp x21, x22, [sp, #-16]!
	ldr x1, =dtb_ptr	// x0 at entry (Linux-format
	ldr x0, [x1]		// boots only)
	bl fdt_check
	cbnz x0, 1f
	mov x0, #0x40000000	// ELF boot: QEMU virt puts
	bl fdt_check		// the DTB at RAM base
	cbz x0, 9f
1:
	ldr w19, [x0, #8]	// off_dt_struct, BE
	rev w19, w19
	add x19, x0, x19
	ldr w20, [x0, #12]	// off_dt_strings, BE
	rev w20, w20
	add x20, x0, x20
	mov x21, #0
	bl fdt_walk
9:
	bl mem_report
	ldp x21, x22, [sp], #16
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

fdt_walk:			// token dispatch loop
	stp x29, x30, [sp, #-16]!
1:
	ldr w1, [x19], #4
	rev w1, w1
	cmp w1, #T_BEGIN
	b.eq 2f
	cmp w1, #T_END
	b.eq 3f
	cmp w1, #T_PROP
	b.eq 4f
	cmp w1, #T_NOP
	b.eq 1b
	b 9f			// T_STOP or malformed
2:
	bl fdt_begin
	b 1b
3:
	mov x21, #0
	b 1b
4:
	bl fdt_prop
	b 1b
9:
	ldp x29, x30, [sp], #16
	ret

fdt_begin:			// node name at x19
	mov x21, #0
	ldr x2, =s_memory
	mov x3, x19
1:
	ldrb w4, [x2], #1
	cbz w4, 2f		// prefix "memory" matched
	ldrb w5, [x3], #1
	cmp w4, w5
	b.eq 1b
	b 4f
2:
	ldrb w5, [x3]		// next must end the name
	cbz w5, 3f
	cmp w5, #'@'
	b.ne 4f
3:
	mov x21, #1
4:
	ldrb w4, [x19], #1	// skip name, NUL included
	cbnz w4, 4b
	add x19, x19, #3	// align cursor to 4
	and x19, x19, #~3
	ret

fdt_prop:			// len/nameoff/value at x19
	ldr w1, [x19], #4	// len, BE
	rev w1, w1
	ldr w2, [x19], #4	// nameoff, BE
	rev w2, w2
	cbz x21, 3f		// not in a memory node
	add x2, x20, x2		// property name
	ldr x3, =s_reg
1:
	ldrb w4, [x3], #1
	ldrb w5, [x2], #1
	cmp w4, w5
	b.ne 3f
	cbnz w4, 1b
	cmp w1, #16		// u64 base + u64 size
	b.lt 3f
	ldr x4, [x19]		// base, BE
	rev x4, x4
	ldr x5, [x19, #8]	// size, BE
	rev x5, x5
	ldr x6, =mem_base
	str x4, [x6]
	ldr x6, =mem_size
	str x5, [x6]
3:
	add x1, x1, #3		// skip value, align 4
	and x1, x1, #~3
	add x19, x19, x1
	ret

mem_report:
	stp x29, x30, [sp, #-16]!
	ldr x6, =mem_size
	ldr x22, [x6]
	cbz x22, 9f		// nothing found: no MEM line
	ldr x0, =m_base
	bl con_puts
	ldr x6, =mem_base
	ldr x0, [x6]
	bl con_puthex
	ldr x0, =m_size
	bl con_puts
	mov x0, x22
	bl con_puthex
	ldr x0, =m_tail
	bl con_puts
9:
	ldp x29, x30, [sp], #16
	ret

	.section .rodata
s_memory:
	.asciz "memory"
s_reg:
	.asciz "reg"
m_base:	.asciz "PYROXENE MEM base="
m_size:	.asciz " size="
m_tail:	.asciz " type=00000001\r\n"

	.section .data
	.global dtb_ptr, mem_base, mem_size
	.balign 8
dtb_ptr:
	.quad 0
mem_base:
	.quad 0
mem_size:
	.quad 0
