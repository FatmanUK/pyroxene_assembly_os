// Pyroxene x86 interrupts: LAPIC timer at 100 Hz on
// vector 0x20, calibrated against a polled one-shot PIT —
// the same scheme as amd64, so the 32-bit target shares
// the hardware fidelity. Both 8259 PICs are remapped (any
// spurious IRQ still lands on a sink gate at 0x20-0x2f)
// and fully masked; TICK OK can only come from the LAPIC.
// The SVR spurious vector is 0x2f, reusing the sink gate.
// irq_wait: sti, sleep until 5 ticks, print the TICK line.

	.code32
	.section .text
	.global irq_init, irq_wait, irq_resume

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
	movl $0x12f, LAPIC + 0xf0	// SVR: enable, 0x2f
	movl $0xb, LAPIC + 0x3e0	// timer divide: by 1
	call lapic_cal		// -> %eax counts per 10 ms
	movl $0x20020, LAPIC + 0x320	// periodic, vec 0x20
	movl %eax, LAPIC + 0x380	// TICR: starts it
	ret

lapic_cal:			// LAPIC counts per 10 ms
	movb $0x30, %al		// PIT ch0 one-shot, lo/hi
	outb %al, $PIT_CMD
	movb $(PIT_DIV & 0xff), %al
	outb %al, $PIT_CH0
	movb $(PIT_DIV >> 8), %al
	outb %al, $PIT_CH0
	movl $0xffffffff, LAPIC + 0x380	// TICR: count down
1:
	movb $0, %al		// latch and read PIT ch0
	outb %al, $PIT_CMD
	inb $PIT_CH0, %al
	movb %al, %cl
	inb $PIT_CH0, %al
	movb %al, %ch
	cmpw $(PIT_DIV + 100), %cx	// wrapped: 10 ms over
	jb 1b
	movl LAPIC + 0x390, %eax	// TCCR: current count
	notl %eax		// elapsed = -1 - current
	ret

irq_init:
	call pic_init
	movl $32, %ecx		// gates 32-47: spurious sink
1:
	movl $irq_spur, %eax
	call idt_set
	incl %ecx
	cmpl $48, %ecx
	jb 1b
	movl $32, %ecx		// gate 32: LAPIC tick
	movl $irq0_stub, %eax
	call idt_set
	call lapic_init
	ret

irq0_stub:
	pusha			// full frame: switchable
	incl ticks
	movl $0, LAPIC + 0xb0	// LAPIC EOI
	cmpl $0, sched_on
	je 1f
	movl %esp, %eax		// pick next slot (UP build
	call sched_pick		// of the SMP scheduler)
	movl %eax, %esp
	movl $0, slock
1:
irq_resume:			// also ufault's exit: restore
	popa			// the picked frame
	iret

irq_spur:
	iret

irq_wait:			// sleep until 5 ticks passed
	sti
1:
	hlt
	cmpl $5, ticks
	jb 1b
	movl $t_ok, %esi
	call con_puts
	ret

	.section .rodata
t_ok:	.asciz "PYROXENE TICK OK\r\n"

	.section .data
	.global ticks
	.balign 4
ticks:	.long 0
