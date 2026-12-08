/* amd64 AP trampoline: linked at 0x7000 (SIPI vector 0x07),
 * copied there at runtime by smp.s from the kernel image. */
ENTRY(_start)
SECTIONS
{
	. = 0x7000;
	.text : { *(.text*) }
	/DISCARD/ : { *(.note*) *(.comment) }
}
