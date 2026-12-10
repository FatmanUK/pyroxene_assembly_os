// Pyroxene amd64 interrupts: LAPIC timer at 100 Hz on
// vector 0x20, calibrated against a polled one-shot PIT.
// Both 8259 PICs are remapped (so any spurious IRQ still
// lands on a sink gate at 0x20-0x2f) and fully masked —
// TICK OK can only come from the LAPIC. The LAPIC SVR
// spurious vector is 0x2f, reusing the existing sink gate
// so the IDT stays at 64 entries. Vector 0x21 is the TLB
// shootdown IPI (tlb_shoot in sched.s sends it): reload
// CR3, EOI, count in — targets take it whenever IRQs are
// on, so the sender bounds its wait. irq_wait: sti, sleep
// until 5 ticks, print the TICK line.
// COM1 RX (M36): IRQ4 is the one unmasked PIC line; the
// masked-PIC INTR reaches the BSP through LVT LINT0
// programmed ExtINT (no IOAPIC; APs keep LINT0 masked, so
// the ring has one producer by construction). rx_stub at
// gate 0x24 drains the FIFO into the console ring and
// EOIs the PIC only — ExtINT never touches the LAPIC ISR.

	.code64
	.section .text
	.global irq_init, irq_wait, lapic_init_ap, irq_resume

	.set COM1, 0x3f8
	.set PICM_CMD, 0x20
	.set PICM_DAT, 0x21
	.set PICS_CMD, 0xa0
	.set PICS_DAT, 0xa1
	.set PIT_CMD, 0x43
	.set PIT_CH0, 0x40
	.set PIT_DIV, 11932	// 1193182 Hz / 100 Hz
	.set LAPIC, 0xfee00000

pic_init:
	movb $0x11, %al		// ICW1: init, expect ICW4
	outb %al, $PICM_CMD
	outb %al, $PICS_CMD
	movb $0x20, %al		// ICW2: master base 0x20
	outb %al, $PICM_DAT
	movb $0x28, %al		// ICW2: slave base 0x28
	outb %al, $PICS_DAT
	movb $4, %al		// ICW3: slave on IRQ2
	outb %al, $PICM_DAT
	movb $2, %al
	outb %al, $PICS_DAT
	movb $1, %al		// ICW4: 8086 mode
	outb %al, $PICM_DAT
	outb %al, $PICS_DAT
	movb $0xff, %al		// mask everything: LAPIC only
	outb %al, $PICM_DAT
	outb %al, $PICS_DAT
	ret

lapic_init:
	movl $0x1b, %ecx	// IA32_APIC_BASE: ensure on
	rdmsr
	orl $0x800, %eax
	wrmsr
	movl $LAPIC, %edx
	movl $0x12f, 0xf0(%rdx)	// SVR: enable, spurious 0x2f
	movl $0x700, 0x350(%rdx) // LVT LINT0: ExtINT — the
				// PIC's INTR line (UART RX)
	movl $0xb, 0x3e0(%rdx)	// timer divide: by 1
	call lapic_cal		// -> %eax counts per 10 ms
	movl %eax, lapic_hz(%rip)	// for the APs
	movl $LAPIC, %edx
	movl $0x20020, 0x320(%rdx) // LVT: periodic, vec 0x20
	movl %eax, 0x380(%rdx)	// initial count: starts it
	ret

lapic_init_ap:			// this AP's tick, from the
	movl $0x1b, %ecx	// BSP's calibration
	rdmsr
	orl $0x800, %eax
	wrmsr
	movl $LAPIC, %edx
	movl $0x12f, 0xf0(%rdx)
	movl $0x10000, 0x350(%rdx) // LINT0 masked: the PIC
				// IRQ stays BSP-only
	movl $0xb, 0x3e0(%rdx)
	movl $0x20020, 0x320(%rdx)
	movl lapic_hz(%rip), %eax
	movl %eax, 0x380(%rdx)
	ret

lapic_cal:			// LAPIC counts per 10 ms
	movb $0x30, %al		// PIT ch0 one-shot, lo/hi
	outb %al, $PIT_CMD
	movb $(PIT_DIV & 0xff), %al
	outb %al, $PIT_CH0
	movb $(PIT_DIV >> 8), %al
	outb %al, $PIT_CH0
	movl $0xffffffff, 0x380(%rdx)	// TICR: count down
1:
	movb $0, %al		// latch and read PIT ch0
	outb %al, $PIT_CMD
	inb $PIT_CH0, %al
	movb %al, %cl
	inb $PIT_CH0, %al
	movb %al, %ch
	cmpw $(PIT_DIV + 100), %cx	// wrapped: 10 ms over
	jb 1b
	movl 0x390(%rdx), %eax	// TCCR: current count
	notl %eax		// elapsed = -1 - current
	ret

irq_init:
	call pic_init
	movl $32, %ecx		// gates 32-47: spurious sink
1:
	leaq irq_spur(%rip), %rax
	call idt_set
	incl %ecx
	cmpl $48, %ecx
	jb 1b
	movl $32, %ecx		// gate 32: LAPIC tick
	leaq irq0_stub(%rip), %rax
	call idt_set
	movl $0x21, %ecx	// gate 0x21: TLB shootdown
	leaq shoot_stub(%rip), %rax
	call idt_set
	call lapic_init
	call rx_init		// LINT0 is ExtINT by now
	ret

rx_init:	// COM1 RX interrupts: gate 0x24, delivered
	movl $0x24, %ecx	// by the PIC via LVT LINT0 —
	leaq rx_stub(%rip), %rax	// BSP only
	call idt_set
	movw $COM1+4, %dx	// MCR: DTR|RTS|OUT2 (real
	movb $0x0b, %al		// 16550s gate IRQs on OUT2)
	outb %al, %dx
	movw $COM1+2, %dx	// FCR: FIFO on, clear,
	movb $0x07, %al		// 1-byte trigger
	outb %al, %dx
	movw $COM1+1, %dx	// IER: RX data available
	movb $0x01, %al
	outb %al, %dx
	inb $PICM_DAT, %al	// unmask IRQ4 only
	andb $0xef, %al
	outb %al, $PICM_DAT
	ret

rx_stub:	// COM1 RX: drain the FIFO into the ring
	pushq %rax	// (full ring drops). No sched_pick —
	pushq %rcx	// shoot_stub shape.
	pushq %rdx
	pushq %rsi
1:
	movw $COM1+5, %dx	// LSR: data ready?
	inb %dx, %al
	testb $1, %al
	jz 2f
	movw $COM1, %dx		// RBR
	inb %dx, %al
	movl rxhd(%rip), %ecx
	leal 1(%rcx), %esi
	andl $255, %esi
	cmpl rxtl(%rip), %esi	// full: drop the byte
	je 1b
	leaq rxbuf(%rip), %rdx
	movb %al, (%rdx,%rcx)
	movl %esi, rxhd(%rip)
	jmp 1b
2:
	movb $0x20, %al		// PIC EOI (ExtINT: the
	outb %al, $PICM_CMD	// LAPIC needs none)
	popq %rsi
	popq %rdx
	popq %rcx
	popq %rax
	iretq

irq0_stub:
	pushq %rax		// full frame: switchable
	pushq %rcx
	pushq %rdx
	pushq %rbx
	pushq %rbp
	pushq %rsi
	pushq %rdi
	pushq %r8
	pushq %r9
	pushq %r10
	pushq %r11
	pushq %r12
	pushq %r13
	pushq %r14
	pushq %r15
	movl $LAPIC, %eax
	movl 0x20(%rax), %ebx	// this CPU's LAPIC id
	shrl $24, %ebx
	jnz 1f			// only the BSP counts time
	incl ticks(%rip)
1:
	movl $0, 0xb0(%rax)	// LAPIC EOI
	cmpl $0, sched_on(%rip)
	je 2f
	movq %rsp, %rdi		// pick next slot; the lock is
	movl %ebx, %esi		// held until we are off this
	call sched_pick		// stack (another CPU may
	movq %rax, %rsp		// resume it immediately)
	movl $0, slock(%rip)
2:
irq_resume:			// also ufault's exit: restore
	popq %r15		// the picked frame
	popq %r14
	popq %r13
	popq %r12
	popq %r11
	popq %r10
	popq %r9
	popq %r8
	popq %rdi
	popq %rsi
	popq %rbp
	popq %rbx
	popq %rdx
	popq %rcx
	popq %rax
	iretq

irq_spur:
	iretq

shoot_stub:			// TLB shootdown: a CR3 reload
	pushq %rax		// drops this CPU's non-global
	movq %cr3, %rax		// entries
	movq %rax, %cr3
	movl $LAPIC, %eax
	movl $0, 0xb0(%rax)	// LAPIC EOI
	lock incl shoot_ack(%rip)
	popq %rax
	iretq

irq_wait:			// sleep until 5 ticks passed
	sti
1:
	hlt
	cmpl $5, ticks(%rip)
	jb 1b
	leaq t_ok(%rip), %rsi
	call con_puts
	ret

	.section .rodata
t_ok:	.asciz "PYROXENE TICK OK\r\n"

	.section .data
	.global ticks
	.balign 4
ticks:	.long 0
lapic_hz:
	.long 0			// BSP-calibrated 10 ms count
