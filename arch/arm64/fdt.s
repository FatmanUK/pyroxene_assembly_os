// Pyroxene arm64 FDT discovery: generic, print-free walks
// over the DTB (every field big-endian — rev after each
// load). fdt_early runs BEFORE con_init and fills the
// discovery variables the console, GIC code and PSCI
// caller read; on any failure
// the QEMU virt defaults preset in .data survive, so an
// ELF debug boot without a DTB still runs (same RAM-base
// fallback as mem.s). mem.s keeps its own single-purpose
// memory-node walk. fdt_report prints the found values
// once the console is up — the smoke proof.
// A "node" handle is the struct offset of its first token
// AFTER the BEGIN name (aligned); fdt_prop scans a node's
// properties up to its first subnode or END. The
// "compatible" property is a NUL-separated string LIST:
// fdt_node matches any one entry exactly.

	.section .text
	.global fdt_early, fdt_report, uart_base, uart_clk
	.global uart_irq, rtc_base
	.global gicd_base, gicc_base, gicr_base, gic_v3
	.global psci_smc, cpu_ids, cpu_total, virtio_blk

	.set T_BEGIN, 1
	.set T_END, 2
	.set T_PROP, 3
	.set T_NOP, 4
	.set T_STOP, 9

fdt_early:
	stp x29, x30, [sp, #-16]!
	ldr x9, =dtb_ptr
	ldr x0, [x9]
	bl fdt_chk
	cbnz x0, 1f
	mov x0, #0x40000000	// ELF boot: DTB at RAM base
	bl fdt_chk
	cbz x0, 9f
1:
	ldr w9, [x0, #8]	// off_dt_struct, BE
	rev w9, w9
	add x9, x0, x9
	ldr x10, =fdt_struct
	str x9, [x10]
	ldr w9, [x0, #12]	// off_dt_strings, BE
	rev w9, w9
	add x9, x0, x9
	ldr x10, =fdt_str
	str x9, [x10]
	bl fdt_uart
	bl fdt_uirq
	bl fdt_gic
	bl fdt_psci
	bl fdt_cpus
	bl fdt_virtio
	bl fdt_rtc
9:
	ldp x29, x30, [sp], #16
	ret

fdt_chk:			// x0: candidate -> x0 or 0
	cbz x0, 2f
	ldr w1, [x0]		// magic, BE
	rev w1, w1
	ldr w2, =0xd00dfeed
	cmp w1, w2
	b.eq 2f
	mov x0, #0
2:
	ret

fdt_uart:		// pl011 base + clock -> the vars
	stp x29, x30, [sp, #-16]!
	stp x19, x20, [sp, #-16]!
	ldr x0, =c_pl011
	bl fdt_node
	cbz x0, 9f
	mov x19, x0
	ldr x1, =p_reg
	bl fdt_prop
	cbz x0, 9f
	cmp x1, #8		// u64 base (2 address cells)
	b.lo 9f
	ldr x9, [x0]
	rev x9, x9
	ldr x10, =uart_base
	str x9, [x10]
	mov x0, x19
	ldr x1, =p_clocks
	bl fdt_prop
	cbz x0, 9f
	cmp x1, #4		// first clock phandle, u32
	b.lo 9f
	ldr w0, [x0]
	rev w0, w0
	bl fdt_phandle		// -> the fixed-clock node
	cbz x0, 9f
	ldr x1, =p_clkfreq
	bl fdt_prop
	cbz x0, 9f
	cmp x1, #4
	b.lo 9f
	ldr w9, [x0]
	rev w9, w9
	ldr x10, =uart_clk
	str x9, [x10]
9:
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

fdt_uirq:	// pl011 "interrupts" <type nr flags> ->
	stp x29, x30, [sp, #-16]!	// uart_irq (SPI:
	ldr x0, =c_pl011		// INTID = 32 + nr)
	bl fdt_node
	cbz x0, 9f
	ldr x1, =p_ints
	bl fdt_prop
	cbz x0, 9f
	cmp x1, #12		// three u32 cells
	b.lo 9f
	ldr w9, [x0, #4]
	rev w9, w9
	add w9, w9, #32
	ldr x10, =uart_irq
	str w9, [x10]
9:
	ldp x29, x30, [sp], #16
	ret

fdt_rtc:	// pl031 base -> rtc_base
	stp x29, x30, [sp, #-16]!
	ldr x0, =c_pl031
	bl fdt_node
	cbz x0, 9f
	ldr x1, =p_reg
	bl fdt_prop
	cbz x0, 9f
	cmp x1, #8		// u64 base (2 address cells)
	b.lo 9f
	ldr x9, [x0]
	rev x9, x9
	ldr x10, =rtc_base
	str x9, [x10]
9:
	ldp x29, x30, [sp], #16
	ret

fdt_gic:	// the DTB decides the GIC version. Both
		// regs read GICD base, skip its size, then
		// the second base: GICR (v3) or GICC (v2).
	stp x29, x30, [sp, #-16]!
	stp x19, x20, [sp, #-16]!
	ldr x0, =c_gicv3	// v3 first
	bl fdt_node
	cbz x0, 1f
	mov w20, #1
	ldr x19, =gicr_base
	b 2f
1:
	ldr x0, =c_gic		// else the v2 node
	bl fdt_node
	cbz x0, 9f
	mov w20, #0
	ldr x19, =gicc_base
2:
	ldr x1, =p_reg
	bl fdt_prop
	cbz x0, 9f
	cmp x1, #24		// two bases, a size between
	b.lo 9f
	ldr x9, [x0]
	rev x9, x9
	ldr x10, =gicd_base
	str x9, [x10]
	ldr x9, [x0, #16]
	rev x9, x9
	str x9, [x19]
	ldr x10, =gic_v3	// flag only once the bases
	str w20, [x10]		// are really stored
9:
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

fdt_psci:		// conduit: "method" = "smc" or "hvc"
	stp x29, x30, [sp, #-16]!
	ldr x0, =c_psci
	bl fdt_node
	cbz x0, 9f
	ldr x1, =p_method
	bl fdt_prop
	cbz x0, 9f
	ldr x1, =s_smc
	bl fdt_scmp
	cbz w0, 9f
	mov w9, #1
	ldr x10, =psci_smc
	str w9, [x10]
9:
	ldp x29, x30, [sp], #16
	ret

fdt_cpus:	// every node with device_type "cpu":
	stp x29, x30, [sp, #-16]!	// reg -> cpu_ids
	stp x20, x21, [sp, #-16]!
	stp x22, x23, [sp, #-16]!
	ldr x20, =fdt_struct
	ldr x20, [x20]
	mov x21, #0		// found count
1:
	ldr w9, [x20], #4
	rev w9, w9
	cmp w9, #T_BEGIN
	b.eq 2f
	cmp w9, #T_PROP
	b.eq 3f
	cmp w9, #T_STOP
	b.ne 1b
	b 8f
2:
	ldrb w9, [x20], #1	// skip the node name
	cbnz w9, 2b
	add x20, x20, #3
	and x20, x20, #~3
	mov x0, x20		// the node's handle
	bl cpu_node
	cbz w1, 1b
	cmp x21, #8		// id array cap
	b.hs 1b
	ldr x9, =cpu_ids
	str x0, [x9, x21, lsl #3]
	add x21, x21, #1
	b 1b
3:
	ldr w22, [x20], #4	// skip the prop: len,
	rev w22, w22		// nameoff, value, align
	add x20, x20, x22
	add x20, x20, #7
	and x20, x20, #~3
	b 1b
8:
	cbz x21, 9f		// none found: keep defaults
	ldr x9, =cpu_total
	str x21, [x9]
9:
	ldp x22, x23, [sp], #16
	ldp x20, x21, [sp], #16
	ldp x29, x30, [sp], #16
	ret

cpu_node:	// x0 node -> x0 MPIDR + w1 1, or w1 0
	stp x29, x30, [sp, #-16]!
	stp x19, x20, [sp, #-16]!
	mov x19, x0
	ldr x1, =p_devtype
	bl fdt_prop
	cbz x0, 8f
	ldr x1, =s_cpu
	bl fdt_scmp
	cbz w0, 8f
	mov x0, x19
	ldr x1, =p_reg
	bl fdt_prop
	cbz x0, 8f
	cmp x1, #8		// the reg width follows the
	b.lo 1f			// parent's #address-cells:
	ldr x0, [x0]		// infer it from the length
	rev x0, x0
	b 2f
1:
	cmp x1, #4
	b.lo 8f
	ldr w0, [x0]
	rev w0, w0
2:
	mov w1, #1
	b 9f
8:
	mov w1, #0
9:
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

fdt_virtio:	// probe every "virtio,mmio" node for the
	stp x29, x30, [sp, #-16]!	// block device
	stp x20, x21, [sp, #-16]!
	ldr x20, =fdt_struct
	ldr x20, [x20]
1:
	ldr w9, [x20], #4
	rev w9, w9
	cmp w9, #T_BEGIN
	b.eq 2f
	cmp w9, #T_PROP
	b.eq 3f
	cmp w9, #T_STOP
	b.ne 1b
	b 9f
2:
	ldrb w9, [x20], #1	// skip the node name
	cbnz w9, 2b
	add x20, x20, #3
	and x20, x20, #~3
	mov x0, x20		// the node's handle
	bl vio_node
	b 1b
3:
	ldr w21, [x20], #4	// skip the prop: len,
	rev w21, w21		// nameoff, value, align
	add x20, x20, x21
	add x20, x20, #7
	and x20, x20, #~3
	b 1b
9:
	ldp x20, x21, [sp], #16
	ldp x29, x30, [sp], #16
	ret

vio_node:	// x0 node: a "virtio,mmio" transport whose
		// device answers magic / Version 2 (modern
		// MMIO — M46; a v1 device is REJECTED and
		// the boot degrades to diskless) / DeviceID
		// 2 (block) stores its base. MMIO reads are
		// fine here: fdt_early runs MMU-off and
		// GiB 0 is device-mapped once it is on.
	stp x29, x30, [sp, #-16]!
	stp x19, x20, [sp, #-16]!
	mov x19, x0
	ldr x1, =p_compat
	bl fdt_prop
	cbz x0, 9f
	ldr x2, =c_vio
	bl fdt_clist
	cbz w0, 9f
	mov x0, x19
	ldr x1, =p_reg
	bl fdt_prop
	cbz x0, 9f
	cmp x1, #8		// u64 base (2 address cells)
	b.lo 9f
	ldr x9, [x0]
	rev x9, x9
	ldr w10, [x9]		// MagicValue "virt"
	ldr w11, =0x74726976
	cmp w10, w11
	b.ne 9f
	ldr w10, [x9, #4]	// Version 2 = modern MMIO
	cmp w10, #2
	b.ne 9f
	ldr w10, [x9, #8]	// DeviceID 2 = block
	cmp w10, #2
	b.ne 9f
	ldr x10, =virtio_blk
	str x9, [x10]
9:
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

fdt_node:		// x0 compatible entry -> x0 node / 0
	stp x29, x30, [sp, #-16]!
	stp x19, x20, [sp, #-16]!
	stp x21, x22, [sp, #-16]!
	mov x19, x0		// wanted entry
	ldr x20, =fdt_struct
	ldr x20, [x20]		// token cursor
	mov x21, #0		// current node handle
1:
	ldr w9, [x20], #4
	rev w9, w9
	cmp w9, #T_BEGIN
	b.eq 2f
	cmp w9, #T_PROP
	b.eq 3f
	cmp w9, #T_STOP		// END/NOP: keep walking
	b.ne 1b
	mov x0, #0		// exhausted: no match
	b 9f
2:
	ldrb w9, [x20], #1	// skip the node name
	cbnz w9, 2b
	add x20, x20, #3
	and x20, x20, #~3
	mov x21, x20		// its props start here
	b 1b
3:
	ldr w22, [x20], #4	// len, BE
	rev w22, w22
	ldr w10, [x20], #4	// nameoff, BE
	rev w10, w10
	ldr x11, =fdt_str
	ldr x11, [x11]
	add x0, x11, x10
	ldr x1, =p_compat
	bl fdt_scmp
	cbz w0, 4f
	mov x0, x20		// the list value
	mov x1, x22
	mov x2, x19
	bl fdt_clist
	cbnz w0, 5f
4:
	add x20, x20, x22	// skip the value, align 4
	add x20, x20, #3
	and x20, x20, #~3
	b 1b
5:
	mov x0, x21
9:
	ldp x21, x22, [sp], #16
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

fdt_phandle:		// w0 phandle -> x0 node / 0
	stp x29, x30, [sp, #-16]!
	stp x19, x20, [sp, #-16]!
	stp x21, x22, [sp, #-16]!
	mov w19, w0		// wanted phandle
	ldr x20, =fdt_struct
	ldr x20, [x20]
	mov x21, #0
1:
	ldr w9, [x20], #4
	rev w9, w9
	cmp w9, #T_BEGIN
	b.eq 2f
	cmp w9, #T_PROP
	b.eq 3f
	cmp w9, #T_STOP
	b.ne 1b
	mov x0, #0
	b 9f
2:
	ldrb w9, [x20], #1
	cbnz w9, 2b
	add x20, x20, #3
	and x20, x20, #~3
	mov x21, x20
	b 1b
3:
	ldr w22, [x20], #4	// len, BE
	rev w22, w22
	ldr w10, [x20], #4	// nameoff, BE
	rev w10, w10
	ldr x11, =fdt_str
	ldr x11, [x11]
	add x0, x11, x10
	ldr x1, =p_phandle
	bl fdt_scmp
	cbz w0, 4f
	cmp w22, #4
	b.lo 4f
	ldr w9, [x20]		// value u32, BE
	rev w9, w9
	cmp w9, w19
	b.eq 5f
4:
	add x20, x20, x22	// skip the value, align 4
	add x20, x20, #3
	and x20, x20, #~3
	b 1b
5:
	mov x0, x21
9:
	ldp x21, x22, [sp], #16
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

fdt_prop:		// x0 node, x1 name -> x0 value +
	stp x29, x30, [sp, #-16]!	// x1 len, or 0 + 0
	stp x19, x20, [sp, #-16]!
	stp x21, x22, [sp, #-16]!
	mov x19, x1		// wanted name
	mov x20, x0		// cursor
1:
	ldr w9, [x20], #4
	rev w9, w9
	cmp w9, #T_NOP
	b.eq 1b
	cmp w9, #T_PROP		// BEGIN/END/STOP: not in
	b.ne 8f			// this node
	ldr w21, [x20], #4	// len, BE
	rev w21, w21
	ldr w10, [x20], #4	// nameoff, BE
	rev w10, w10
	ldr x11, =fdt_str
	ldr x11, [x11]
	add x0, x11, x10
	mov x1, x19
	bl fdt_scmp
	cbnz w0, 7f
	add x20, x20, x21	// skip the value, align 4
	add x20, x20, #3
	and x20, x20, #~3
	b 1b
7:
	mov x0, x20		// the value
	mov x1, x21
	b 9f
8:
	mov x0, #0
	mov x1, #0
9:
	ldp x21, x22, [sp], #16
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

fdt_clist:		// x0 list, x1 len, x2 wanted entry
	stp x29, x30, [sp, #-16]!	// -> w0 1 matched
	stp x19, x20, [sp, #-16]!
	stp x21, x22, [sp, #-16]!
	mov x19, x0
	add x20, x0, x1		// list end
	mov x21, x2
1:
	cmp x19, x20
	b.hs 2f
	mov x0, x19
	mov x1, x21
	bl fdt_scmp
	cbnz w0, 9f
3:
	ldrb w9, [x19], #1	// next list entry
	cbnz w9, 3b
	b 1b
2:
	mov w0, #0
9:
	ldp x21, x22, [sp], #16
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

fdt_scmp:		// x0 vs x1, NUL-terminated ->
1:			// w0 1 equal / 0 not. Clobbers
	ldrb w9, [x0], #1	// x0, x1, x9, x10.
	ldrb w10, [x1], #1
	cmp w9, w10
	b.ne 2f
	cbnz w9, 1b
	mov w0, #1
	ret
2:
	mov w0, #0
	ret

fdt_report:		// the smoke proof: what was found
	stp x29, x30, [sp, #-16]!
	ldr x0, =f_uart
	bl con_puts
	ldr x9, =uart_base
	ldr x0, [x9]
	bl con_puthex
	ldr x0, =f_clk
	bl con_puts
	ldr x9, =uart_clk
	ldr x0, [x9]
	bl con_puthex
	ldr x0, =f_nl
	bl con_puts
	ldr x0, =f_gicd
	bl con_puts
	ldr x9, =gicd_base
	ldr x0, [x9]
	bl con_puthex
	ldr x9, =gic_v3		// the line names which CPU
	ldr w9, [x9]		// interface was found
	cbz w9, 1f
	ldr x0, =f_gicr
	bl con_puts
	ldr x9, =gicr_base
	b 2f
1:
	ldr x0, =f_gicc
	bl con_puts
	ldr x9, =gicc_base
2:
	ldr x0, [x9]
	bl con_puthex
	ldr x0, =f_nl
	bl con_puts
	bl fdt_rcpus
	ldp x29, x30, [sp], #16
	ret

fdt_rcpus:		// "PYROXENE CPUS <n>"
	stp x29, x30, [sp, #-16]!
	ldr x0, =f_cpus
	bl con_puts
	ldr x9, =cpu_total
	ldr x0, [x9]
	add w0, w0, #'0'
	bl con_putc
	ldr x0, =f_nl
	bl con_puts
	ldp x29, x30, [sp], #16
	ret

	.section .rodata
c_pl011:
	.asciz "arm,pl011"
p_compat:
	.asciz "compatible"
p_reg:	.asciz "reg"
p_clocks:
	.asciz "clocks"
p_clkfreq:
	.asciz "clock-frequency"
p_phandle:
	.asciz "phandle"
p_ints:	.asciz "interrupts"
c_pl031:
	.asciz "arm,pl031"
c_vio:	.asciz "virtio,mmio"
c_gic:	.asciz "arm,cortex-a15-gic"
c_gicv3:
	.asciz "arm,gic-v3"
c_psci:
	.asciz "arm,psci"
p_method:
	.asciz "method"
s_smc:	.asciz "smc"
p_devtype:
	.asciz "device_type"
s_cpu:	.asciz "cpu"
f_cpus:	.asciz "PYROXENE CPUS "
f_gicd:	.asciz "PYROXENE DTB GIC d="
f_gicc:	.asciz " c="
f_gicr:	.asciz " r="
f_uart:	.asciz "PYROXENE DTB UART base="
f_clk:	.asciz " clk="
f_nl:	.asciz "\r\n"

	.section .data
	.balign 8
fdt_struct:
	.quad 0
fdt_str:
	.quad 0
uart_base:
	.quad 0x09000000	// QEMU virt defaults: an ELF
uart_clk:
	.quad 24000000		// debug boot has no DTB
uart_irq:
	.long 33		// the PL011 SPI (32 + nr)
	.balign 8
rtc_base:
	.quad 0x09010000	// PL031 (virt default)
gicd_base:
	.quad 0x08000000
gicc_base:
	.quad 0x08010000
gicr_base:
	.quad 0x080a0000
gic_v3:	.long 0			// default: the v2 MMIO path
psci_smc:
	.long 0			// 0 = hvc conduit
	.balign 8
virtio_blk:
	.quad 0			// 0 = no block device found
	.balign 8
cpu_ids:
	.quad 0, 1, 2, 3	// MPIDRs; QEMU defaults so a
	.quad 0, 0, 0, 0	// failed walk still boots
cpu_total:
	.quad 4
