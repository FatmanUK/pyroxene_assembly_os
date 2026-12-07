/* Shared kernel layout. KBASE is injected per arch with
 * ld.lld --defsym (0x8000 BIOS arches, 0x40080000 arm64
 * virt). */
ENTRY(_start)
SECTIONS
{
	. = KBASE;
	.text   : { *(.text*) }
	.rodata : { *(.rodata*) }
	.data   : { *(.data*) }
	.bss    : { *(.bss*) }
	/DISCARD/ : { *(.note*) *(.comment) }
}
