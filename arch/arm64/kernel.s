// Pyroxene arm64 kernel entry. kernel.bin is dual-format:
// a Linux arm64 Image (QEMU -kernel, U-Boot booti place it
// at RAM base + text_offset = 0x40080000, DTB in x0) AND a
// PE/COFF UEFI application — code0 is the "MZ" magic
// encoded as a harmless add (the Linux trick), 0x3c points
// at a hand-written PE header whose sizes come from the
// pe_* symbols kernel.ld computes, and efi_entry is a
// position-independent stub: it finds the DTB in the EFI
// configuration table, claims 0x40080000 via AllocatePages,
// exits boot services (retrying a stale map key), copies
// the image to its link address, cleans it to PoC, turns
// the firmware's MMU and caches OFF (the Image entry
// expects them off, same as -kernel) and branches to entry
// with x0 = DTB. The UEFI memory map is only taken for its
// key: memory discovery stays with the DTB (we never call
// runtime services, so their regions need no reserving).

	.section .text
	.global _start

_start:
	add x13, x18, #0x16	// code0: reads as "MZ"
	b entry			// code1
	.quad 0x80000		// text_offset from RAM base
	.quad pe_imgsize	// image_size
	.quad 0			// flags: LE, 4K pages
	.quad 0			// reserved
	.quad 0			// reserved
	.quad 0			// reserved
	.ascii "ARM\x64"	// magic
	.long pe - _start	// PE header offset

pe:
	.ascii "PE\0\0"
	.hword 0xaa64		// machine: aarch64
	.hword 1			// one section
	.long 0			// timestamp
	.long 0, 0		// no symbol table
	.hword secs - opt	// optional header size
	.hword 0x0206		// exec, no line nums/debug

opt:
	.hword 0x20b		// PE32+
	.byte 0, 0		// linker version
	.long pe_rawsize	// SizeOfCode
	.long 0, 0		// init'd/uninit'd data
	.long efi_entry - _start // entry RVA
	.long hdr_end - _start	// BaseOfCode
	.quad 0			// ImageBase (relocatable PIC)
	.long 8, 8		// section/file alignment
	.hword 0, 0, 0, 0, 0, 0	// OS/image/subsys versions
	.long 0			// Win32 version
	.long pe_imgsize	// SizeOfImage
	.long hdr_end - _start	// SizeOfHeaders
	.long 0			// checksum
	.hword 10		// subsystem: EFI application
	.hword 0			// DLL characteristics
	.quad 0, 0, 0, 0	// stack/heap reserve+commit
	.long 0			// loader flags
	.long 0			// no data directories

secs:
	.ascii ".text\0\0\0"
	.long pe_imgsize - (hdr_end - _start)	// VirtualSize
	.long hdr_end - _start	// VirtualAddress
	.long pe_rawsize - (hdr_end - _start)	// SizeOfRawData
	.long hdr_end - _start	// PointerToRawData
	.long 0, 0		// no relocs/line numbers
	.hword 0, 0
	.long 0xe0000020	// code | exec | read | write
	.balign 16
hdr_end:

entry:
	ldr x1, =dtb_ptr	// loader passes the DTB in x0
	str x0, [x1]
	ldr x0, =stack_top
	mov sp, x0
	bl fdt_early		// UART base/clock BEFORE the
	bl con_init		// console comes up
	bl trap_init
	ldr x0, =banner
	bl con_puts
	bl fdt_report		// what the DTB walk found
	bl mem_init
	bl vm_init
	bl vm_test
	bl pmm_init
	bl pmm_test
	bl user_load		// user code page (needs pmm)
	bl irq_init
	bl irq_wait
	bl blk_init		// virtio disk (DTB-probed)
	bl blk_check		// sector 0 is a ustar header
	bl wblk_check		// last-sector write roundtrip
	bl fs_check		// cat boot.txt -> FS OK
	bl put_check		// create note.txt -> PUT OK
	bl rtc_check		// PL031 -> the DATE line
	bl smp_init		// secondaries up (PSCI)
	bl sched_init
	bl sched_start
	bl sched_check
	bl mp_check		// user code on every CPU
	bl reap_check		// the dead probe: reclaim +
	bl sleep_check		// respawn; then task B seen
	bl ipc_check		// parked; then a recv task
	bl exec_check		// woken by ksend; then a disk
	bl shell_run		// program runs. shell_run
1:				// never returns; its 'trap'
	wfe			// raises the deliberate
	b 1b			// breakpoint

efi_entry:			// x0 handle, x1 SystemTable
	mov x19, x0
	ldr x21, [x1, #96]	// BootServices
	ldr x22, [x1, #104]	// NumberOfTableEntries
	ldr x23, [x1, #112]	// ConfigurationTable
	adr x9, dtb_guid
	ldr x12, [x9]
	ldr x13, [x9, #8]
1:
	cbz x22, efi_fail	// no DTB table: cannot boot
	ldp x10, x11, [x23]
	cmp x10, x12
	b.ne 2f
	cmp x11, x13
	b.eq 3f
2:
	add x23, x23, #24
	sub x22, x22, #1
	b 1b
3:
	ldr x24, [x23, #16]	// the DTB
	adr x9, scratch		// claim the link address:
	ldr x10, =_start	// AllocatePages(AllocateAddr,
	str x10, [x9]		//  LoaderData, pages, &addr)
	mov x0, #2
	mov x1, #2
	ldr x2, =pe_pages
	mov x3, x9
	ldr x11, [x21, #40]
	blr x11
	cbnz x0, efi_fail
	b efi_exit

efi_exit:			// leave the firmware, move in
	adr x0, scratch		// GetMemoryMap(&sz, buf, &key,
	mov x10, #0x4000	//   &descsz, &descver): only
	str x10, [x0]		//   the key matters
	adr x1, mapbuf
	adr x2, mapkey
	adr x3, scratch2
	adr x4, scratch3
	ldr x11, [x21, #56]
	blr x11
	mov x0, x19		// ExitBootServices(h, key)
	adr x9, mapkey
	ldr x1, [x9]
	ldr x11, [x21, #232]
	blr x11
	cbnz x0, efi_exit	// stale map key: take it again
	msr daifset, #0xf
	adr x9, _start		// copy image to link address
	ldr x10, =_start
	ldr x11, =pe_rawsize
	add x11, x9, x11
1:
	ldp x12, x13, [x9], #16
	stp x12, x13, [x10], #16
	cmp x9, x11
	b.lo 1b
	ldr x10, =_start	// clean the copy to PoC: the
	ldr x11, =pe_rawsize	// entry runs caches-off
	add x11, x10, x11
2:
	dc cvac, x10
	add x10, x10, #64
	cmp x10, x11
	b.lo 2b
	dsb sy
	mrs x9, sctlr_el1	// MMU and caches off, as the
	bic x9, x9, #1		// Image entry expects
	bic x9, x9, #(1 << 2)
	bic x9, x9, #(1 << 12)
	msr sctlr_el1, x9
	isb
	ic iallu
	dsb sy
	isb
	mov x0, x24		// DTB
	ldr x9, =entry
	br x9

efi_fail:
	b efi_fail

	.section .rodata
banner:	.asciz "PYROXENE ARM64 BOOT OK\r\n"
	.balign 8
dtb_guid:			// EFI_DTB_TABLE_GUID
	.long 0xb1b621d5
	.hword 0xf19c, 0x41a5
	.byte 0x83, 0x0b, 0xd9, 0x15, 0x2c, 0x69, 0xaa, 0xe0

	.section .data
	.balign 8
scratch:
	.quad 0
mapkey:	.quad 0
scratch2:
	.quad 0
scratch3:
	.quad 0
mapbuf:	.skip 0x4000

	.section .bss
	.balign 16
stack:	.skip 4096
stack_top:
