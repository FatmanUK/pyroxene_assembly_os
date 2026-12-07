// Pyroxene amd64 interrupts: 8259 PIC remapped to vectors
// 0x20-0x2f, PIT channel 0 at 100 Hz on IRQ0 (LAPIC is
// future work). All IRQ gates point at a spurious sink (a
// masked PIC can still deliver spurious IRQ7); IRQ0 gets
// the tick handler. irq_wait: sti, sleep until 5 ticks,
// print the TICK line.

	.code64
	.section .text
	.global irq_init, irq_wait

	.set PICM_CMD, 0x20
	.set PICM_DAT, 0x21
	.set PICS_CMD, 0xa0
	.set PICS_DAT, 0xa1
	.set PIT_CMD, 0x43
	.set PIT_CH0, 0x40
	.set PIT_DIV, 11932	// 1193182 Hz / 100 Hz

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
	movb $0xfe, %al		// mask all but IRQ0
	outb %al, $PICM_DAT
	movb $0xff, %al
	outb %al, $PICS_DAT
	ret

pit_init:
	movb $0x34, %al		// ch0, lo/hi, rate generator
	outb %al, $PIT_CMD
	movb $(PIT_DIV & 0xff), %al
	outb %al, $PIT_CH0
	movb $(PIT_DIV >> 8), %al
	outb %al, $PIT_CH0
	ret

irq_init:
	call pic_init
	call pit_init
	movl $32, %ecx		// gates 32-47: spurious sink
1:
	leaq irq_spur(%rip), %rax
	call idt_set
	incl %ecx
	cmpl $48, %ecx
	jb 1b
	movl $32, %ecx		// gate 32: PIT tick
	leaq irq0_stub(%rip), %rax
	call idt_set
	ret

irq0_stub:
	pushq %rax
	incl ticks(%rip)
	movb $0x20, %al		// EOI to master PIC
	outb %al, $PICM_CMD
	popq %rax
	iretq

irq_spur:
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
	.balign 4
ticks:	.long 0
