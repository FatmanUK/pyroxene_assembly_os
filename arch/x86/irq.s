// Pyroxene x86 interrupts: 8259 PIC remapped to vectors
// 0x20-0x2f, PIT channel 0 at 100 Hz on IRQ0. All IRQ
// gates point at a spurious sink (a masked PIC can still
// deliver spurious IRQ7); IRQ0 gets the tick handler.
// irq_wait: sti, sleep until 5 ticks, print the TICK line.

	.code32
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
	movl $irq_spur, %eax
	call idt_set
	incl %ecx
	cmpl $48, %ecx
	jb 1b
	movl $32, %ecx		// gate 32: PIT tick
	movl $irq0_stub, %eax
	call idt_set
	ret

irq0_stub:
	pusha			// full frame: switchable
	incl ticks
	movb $0x20, %al		// EOI to master PIC
	outb %al, $PICM_CMD
	cmpl $0, sched_on
	je 1f
	movl cur, %edx		// save SP, pick next slot
	movl %esp, task_sp(,%edx,4)
	incl %edx
	cmpl $4, %edx
	jb 2f
	xorl %edx, %edx
2:
	movl %edx, cur
	movl kstack(,%edx,4), %eax	// esp0 for ring-3
	movl %eax, tss + 4		// re-entry
	movl task_root(,%edx,4), %eax	// its address space
	movl %eax, %cr3
	movl task_sp(,%edx,4), %esp
1:
	popa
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
