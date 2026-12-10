/* Standalone flat user programs, loaded from the ustar
   disk by fs_load and objcopy'd to bare bytes. Linked at
   UBASE (--defsym, 0x4000000000): the loader maps their
   pages consecutively there, clear of every kernel
   mapping on both arches. */
ENTRY(_start)
SECTIONS
{
	. = UBASE;
	.text : { *(.text*) *(.rodata*) *(.data*) }
	/DISCARD/ : { *(.comment) *(.note*) *(.eh_frame*) }
}
