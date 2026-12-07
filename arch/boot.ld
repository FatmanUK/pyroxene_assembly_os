/* Shared BIOS boot-sector layout (x86, amd64).
 * The source pads itself to 512 bytes with .org. */
ENTRY(_start)
SECTIONS
{
	. = 0x7c00;
	.text : { *(.text*) }
	/DISCARD/ : { *(.note*) *(.comment) }
}
