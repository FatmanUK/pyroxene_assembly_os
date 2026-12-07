# Pyroxene bare-metal OS — build control.
# NASM assembles x86/amd64; clang's integrated assembler
# handles arm64 (NASM is x86-only). ld.lld links kernels,
# llvm-objcopy flattens them for the BIOS boot path.

NASM	:= nasm
CLANG	:= clang
LLD	:= ld.lld
OBJCOPY	:= llvm-objcopy

QEMU_AMD64	:= qemu-system-x86_64
QEMU_ARM64	:= qemu-system-aarch64
QEMU_X86	:= qemu-system-i386

B	:= build
KSECT	:= 32
# Image size: (1 + KSECT) * 512
IMGSZ	:= 16896

QFLAGS		:= -display none -serial stdio -no-reboot
ARM64_MACH	:= -M virt -cpu cortex-a57

.PHONY: all amd64 arm64 x86 \
	run-amd64 run-arm64 run-x86 smoke clean

all: amd64 arm64 x86

# ---------------- amd64 (BIOS, long mode) ----------------

amd64: $(B)/amd64/os.img

$(B)/amd64/boot.bin: arch/amd64/boot.asm
	@mkdir -p $(@D)
	$(NASM) -f bin -o $@ $<

$(B)/amd64/kernel.o: arch/amd64/kernel.asm
	@mkdir -p $(@D)
	$(NASM) -f elf64 -o $@ $<

$(B)/amd64/kernel.elf: $(B)/amd64/kernel.o \
		arch/amd64/kernel.ld
	$(LLD) -T arch/amd64/kernel.ld -o $@ $<

$(B)/amd64/kernel.bin: $(B)/amd64/kernel.elf
	$(OBJCOPY) -O binary $< $@

$(B)/amd64/os.img: $(B)/amd64/boot.bin $(B)/amd64/kernel.bin
	cat $^ > $@
	truncate -s $(IMGSZ) $@

# ---------------- x86 (BIOS, protected mode) -------------

x86: $(B)/x86/os.img

$(B)/x86/boot.bin: arch/x86/boot.asm
	@mkdir -p $(@D)
	$(NASM) -f bin -o $@ $<

$(B)/x86/kernel.o: arch/x86/kernel.asm
	@mkdir -p $(@D)
	$(NASM) -f elf32 -o $@ $<

$(B)/x86/kernel.elf: $(B)/x86/kernel.o arch/x86/kernel.ld
	$(LLD) -m elf_i386 -T arch/x86/kernel.ld -o $@ $<

$(B)/x86/kernel.bin: $(B)/x86/kernel.elf
	$(OBJCOPY) -O binary $< $@

$(B)/x86/os.img: $(B)/x86/boot.bin $(B)/x86/kernel.bin
	cat $^ > $@
	truncate -s $(IMGSZ) $@

# ---------------- arm64 (QEMU virt, EL1) ------------------

arm64: $(B)/arm64/kernel.elf

$(B)/arm64/kernel.o: arch/arm64/kernel.s
	@mkdir -p $(@D)
	$(CLANG) --target=aarch64-unknown-none-elf -c -o $@ $<

$(B)/arm64/kernel.elf: $(B)/arm64/kernel.o \
		arch/arm64/kernel.ld
	$(LLD) -T arch/arm64/kernel.ld -o $@ $<

# ---------------- run / test ------------------------------

run-amd64: amd64
	$(QEMU_AMD64) -drive format=raw,file=$(B)/amd64/os.img \
		$(QFLAGS)

run-x86: x86
	$(QEMU_X86) -drive format=raw,file=$(B)/x86/os.img \
		$(QFLAGS)

run-arm64: arm64
	$(QEMU_ARM64) $(ARM64_MACH) \
		-kernel $(B)/arm64/kernel.elf $(QFLAGS)

smoke: all
	./scripts/smoke.sh

clean:
	rm -rf $(B)
