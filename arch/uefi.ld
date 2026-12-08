/* amd64 UEFI loader (BOOTX64.EFI): the PE/COFF headers are
 * hand-written data at the start of .text (uefi.s) and the
 * code is position-independent, so the link base is
 * irrelevant; 0 keeps file offsets equal to RVAs. */
ENTRY(_start)
SECTIONS
{
	. = 0;
	.text   : { *(.text*) *(.rodata*) *(.data*) }
	/DISCARD/ : { *(.note*) *(.comment) }
}
