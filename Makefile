# Pyroxene bare-metal OS — build control.
# Unified toolchain: every source is GAS syntax, assembled
# by clang's integrated assembler for the arch's triple,
# linked by ld.lld. amd64's BIOS path gets its boot sector
# and kernel flattened by llvm-objcopy into a raw disk
# image; arm64 boots as an ELF on QEMU virt.

CLANG	:= clang
LLD	:= ld.lld
OBJCOPY	:= llvm-objcopy

QEMU_AMD64	:= qemu-system-x86_64
QEMU_ARM64	:= qemu-system-aarch64

B	:= build
KSECT	:= 32
# Image size: (1 + KSECT) * 512
IMGSZ	:= 16896

QFLAGS		:= -display none -serial stdio -no-reboot
ARM64_MACH	:= -M virt -cpu cortex-a57 -smp 4
# acpi=off makes the firmware publish the DTB config table.
ARM64_UMACH	:= -M virt,acpi=off -cpu cortex-a57 -smp 4
AMD64_SMP	:= -smp 4

# The virtio-blk data disk, attached to every boot.
# snapshot=on: the guest can WRITE (M41) — a throwaway
# overlay keeps the build artifact clean, since the
# fs.img rule would never rebuild a dirtied image.
VBLK_amd64	= -drive \
	format=raw,file=$(B)/amd64/fs.img,if=none,id=fs0,snapshot=on \
	-device virtio-blk-pci,drive=fs0
VBLK_arm64	= -drive \
	format=raw,file=$(B)/arm64/fs.img,if=none,id=fs0,snapshot=on \
	-device virtio-blk-device,drive=fs0 \
	-global virtio-mmio.force-legacy=false

OVMF_CODE	:= /usr/share/OVMF/OVMF_CODE_4M.fd
OVMF_VARS	:= /usr/share/OVMF/OVMF_VARS_4M.fd
AAVMF		:= /usr/share/qemu-efi-aarch64/QEMU_EFI.fd

TRIPLE_amd64	:= x86_64-unknown-none-elf
TRIPLE_arm64	:= aarch64-unknown-none-elf

KBASE_amd64	:= 0x8000
KBASE_arm64	:= 0x40080000

.PHONY: all amd64 arm64 uefi-amd64 uefi-arm64 \
	run-amd64 run-arm64 \
	run-uefi-amd64 run-uefi-arm64 smoke prove clean

# Keep chained pattern-rule intermediates; the ELFs are
# wanted for debugging (gdb symbol files).
.PRECIOUS: $(B)/%.o $(B)/%/boot.elf $(B)/%/kernel.elf \
	$(B)/%/boot.bin $(B)/%/kernel.bin \
	$(B)/%/tramp.elf $(B)/%/tramp.bin \
	$(B)/%/probe.elf $(B)/%/probe.bin \
	$(B)/%/hello.elf $(B)/%/hello.bin \
	$(B)/%/big.elf $(B)/%/big.bin $(B)/%/fat.bin

all: amd64 arm64 uefi-amd64 uefi-arm64

amd64: $(B)/amd64/os.img $(B)/amd64/fs.img
arm64: $(B)/arm64/kernel.bin $(B)/arm64/fs.img

uefi-amd64: $(B)/amd64/esp/EFI/BOOT/BOOTX64.EFI \
	$(B)/amd64/OVMF_VARS.fd $(B)/amd64/fs.img
uefi-arm64: $(B)/arm64/esp/EFI/BOOT/BOOTAA64.EFI \
	$(B)/arm64/fs.img

# ---------------- unified rules ---------------------------

# Kernel objects, linked in order: entry object first so
# _start lands at KBASE for the flattened BIOS path.
KOBJS	:= kernel.o console.o trap.o mem.o vm.o pmm.o \
	irq.o sched.o shell.o user.o smp.o blk.o fs.o rtc.o

$(B)/%.o: arch/%.s
	@mkdir -p $(@D)
	$(CLANG) --target=$(TRIPLE_$(word 1,$(subst /, ,$*))) \
		-c -o $@ $<

$(B)/%/boot.elf: $(B)/%/boot.o arch/boot.ld
	$(LLD) -T arch/boot.ld -o $@ $<

# Explicit per-arch kernel links: the entry object must
# stay FIRST in the link line (KBASE), and each arch adds
# its own objects (amd64 acpi.o, arm64 fdt.o) — a pattern
# rule cannot keep both properties.
$(B)/amd64/kernel.elf: \
		$(addprefix $(B)/amd64/,$(KOBJS) acpi.o pci.o) \
		arch/kernel.ld
	$(LLD) --defsym KBASE=$(KBASE_amd64) \
		-T arch/kernel.ld -o $@ $(filter %.o,$^)

$(B)/arm64/kernel.elf: \
		$(addprefix $(B)/arm64/,$(KOBJS) fdt.o) \
		arch/kernel.ld
	$(LLD) --defsym KBASE=$(KBASE_arm64) \
		-T arch/kernel.ld -o $@ $(filter %.o,$^)

$(B)/%/boot.bin: $(B)/%/boot.elf
	$(OBJCOPY) -O binary $< $@

# amd64 AP trampoline: own 0x7000 link, .incbin'd by smp.s.
$(B)/%/tramp.elf: $(B)/%/tramp.o arch/tramp.ld
	$(LLD) -T arch/tramp.ld -o $@ $<

$(B)/%/tramp.bin: $(B)/%/tramp.elf
	$(OBJCOPY) -O binary $< $@

# Standalone user programs: flat binaries on the data
# disk, loaded page by page and run at UBASE by the
# kernel (fs_load/exec; cap 16 KiB). fat.bin is the
# oversize negative: filler past the cap, no code.
UBASE	:= 0x4000000000
UPROGS	:= big.bin fat.bin hello.bin probe.bin

$(B)/%/probe.elf: $(B)/%/probe.o arch/uprog.ld
	$(LLD) -T arch/uprog.ld --defsym UBASE=$(UBASE) \
		-o $@ $<

$(B)/%/hello.elf: $(B)/%/hello.o arch/uprog.ld
	$(LLD) -T arch/uprog.ld --defsym UBASE=$(UBASE) \
		-o $@ $<

$(B)/%/big.elf: $(B)/%/big.o arch/uprog.ld
	$(LLD) -T arch/uprog.ld --defsym UBASE=$(UBASE) \
		-o $@ $<

$(B)/%/probe.bin: $(B)/%/probe.elf
	$(OBJCOPY) -O binary $< $@

$(B)/%/hello.bin: $(B)/%/hello.elf
	$(OBJCOPY) -O binary $< $@

$(B)/%/big.bin: $(B)/%/big.elf
	$(OBJCOPY) -O binary $< $@

$(B)/%/fat.bin:
	@mkdir -p $(@D)
	head -c 17408 /dev/zero > $@

$(B)/amd64/smp.o: $(B)/amd64/tramp.bin

$(B)/%/kernel.bin: $(B)/%/kernel.elf
	$(OBJCOPY) -O binary $< $@
	truncate -s %16 $@

# ---------------- UEFI -----------------------------------

# BOOTX64.EFI is a hand-written PE (uefi.s) embedding the
# flat kernel; the arm64 kernel.bin is itself a PE.
$(B)/amd64/uefi.o: $(B)/amd64/kernel.bin

$(B)/amd64/uefi.elf: $(B)/amd64/uefi.o arch/uefi.ld
	$(LLD) -T arch/uefi.ld -o $@ $<

$(B)/amd64/esp/EFI/BOOT/BOOTX64.EFI: $(B)/amd64/uefi.elf
	@mkdir -p $(@D)
	$(OBJCOPY) -O binary $< $@

$(B)/arm64/esp/EFI/BOOT/BOOTAA64.EFI: $(B)/arm64/kernel.bin
	@mkdir -p $(@D)
	cp $< $@

$(B)/amd64/OVMF_VARS.fd:
	@mkdir -p $(@D)
	cp $(OVMF_VARS) $@

$(B)/%/os.img: $(B)/%/boot.bin $(B)/%/kernel.bin
	cat $^ > $@
	truncate -s $(IMGSZ) $@

# The virtio data disk: a reproducible ustar archive of
# fs/ (fixed owner/mtime) plus the arch's own user
# programs from build/<arch>/.
FSFILES	:= $(sort $(notdir $(wildcard fs/*)))

$(B)/%/fs.img: $(addprefix fs/,$(FSFILES)) \
		$(addprefix $(B)/%/,$(UPROGS))
	@mkdir -p $(@D)
	tar --format=ustar --owner=0 --group=0 \
		--numeric-owner --mtime=@0 \
		-cf $@ -C fs $(FSFILES) \
		-C $(CURDIR)/$(@D) $(UPROGS)
	truncate -s 61440 $@

# ---------------- run / test ------------------------------

run-amd64: amd64
	$(QEMU_AMD64) -drive format=raw,file=$(B)/amd64/os.img \
		$(AMD64_SMP) $(QFLAGS) $(VBLK_amd64)

run-arm64: arm64
	$(QEMU_ARM64) $(ARM64_MACH) \
		-kernel $(B)/arm64/kernel.bin $(QFLAGS) \
		$(VBLK_arm64)

run-uefi-amd64: uefi-amd64
	$(QEMU_AMD64) $(AMD64_SMP) $(QFLAGS) \
		-drive if=pflash,format=raw,readonly=on,file=$(OVMF_CODE) \
		-drive if=pflash,format=raw,file=$(B)/amd64/OVMF_VARS.fd \
		-drive format=raw,file=fat:rw:$(B)/amd64/esp \
		$(VBLK_amd64)

run-uefi-arm64: uefi-arm64
	$(QEMU_ARM64) $(ARM64_UMACH) $(QFLAGS) \
		-bios $(AAVMF) \
		-drive format=raw,file=fat:rw:$(B)/arm64/esp \
		$(VBLK_arm64)

smoke: all
	./scripts/smoke.sh

prove: all
	./scripts/prove.sh

clean:
	rm -rf $(B)
