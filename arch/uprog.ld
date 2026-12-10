/* Standalone flat user programs, loaded from the ustar
   disk by fs_load and objcopy'd to bare bytes. Linked at
   UBASE (--defsym): 0 while programs stay PC-relative —
   they run wherever their page lands (user VA == PA). */
ENTRY(_start)
SECTIONS
{
	. = UBASE;
	.text : { *(.text*) *(.rodata*) *(.data*) }
	/DISCARD/ : { *(.comment) *(.note*) *(.eh_frame*) }
}
