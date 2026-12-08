/* Shared kernel layout. KBASE is injected per arch with
 * ld.lld --defsym (0x8000 BIOS arches, 0x40080000 arm64
 * virt). The pe_* absolute symbols feed the arm64 PE/COFF
 * header (kernel.s): flat-binary size (through .data; the
 * Makefile pads kernel.bin to the same 16-byte alignment)
 * and in-memory size (through .bss), in bytes and 4 KiB
 * pages. Harmless for the other arches. */
ENTRY(_start)
SECTIONS
{
	. = KBASE;
	.text   : { *(.text*) }
	.rodata : { *(.rodata*) }
	.data   : { *(.data*) }
	. = ALIGN(16);
	_edata = .;
	.bss    : { *(.bss*) }
	. = ALIGN(16);
	_end = .;
	pe_rawsize = _edata - KBASE;
	pe_imgsize = _end - KBASE;
	pe_pages = (pe_imgsize + 0xfff) / 0x1000;
	/DISCARD/ : { *(.note*) *(.comment) }
}
