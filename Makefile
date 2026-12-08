# Pyroxene bare-metal OS — build control.
# Unified toolchain: every source is GAS syntax, assembled
# by clang's integrated assembler for the arch's triple,
# linked by ld.lld. BIOS arches (x86, amd64) get their
# boot sector and kernel flattened by llvm-objcopy into a
# raw disk image; arm64 boots as an ELF on QEMU virt.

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
ARM64_MACH	:= -M virt -cpu cortex-a57 -smp 4
AMD64_SMP	:= -smp 4

TRIPLE_x86	:= i686-unknown-none-elf
TRIPLE_amd64	:= x86_64-unknown-none-elf
TRIPLE_arm64	:= aarch64-unknown-none-elf

KBASE_x86	:= 0x8000
KBASE_amd64	:= 0x8000
KBASE_arm64	:= 0x40080000

.PHONY: all amd64 arm64 x86 \
	run-amd64 run-arm64 run-x86 smoke clean

# Keep chained pattern-rule intermediates; the ELFs are
# wanted for debugging (gdb symbol files).
.PRECIOUS: $(B)/%.o $(B)/%/boot.elf $(B)/%/kernel.elf \
	$(B)/%/boot.bin $(B)/%/kernel.bin \
	$(B)/%/tramp.elf $(B)/%/tramp.bin

all: amd64 arm64 x86

amd64: $(B)/amd64/os.img
x86:   $(B)/x86/os.img
arm64: $(B)/arm64/kernel.bin

# ---------------- unified rules ---------------------------

# Kernel objects, linked in order: entry object first so
# _start lands at KBASE for the flattened BIOS path.
KOBJS	:= kernel.o console.o trap.o mem.o vm.o pmm.o \
	irq.o sched.o shell.o user.o smp.o

$(B)/%.o: arch/%.s
	@mkdir -p $(@D)
	$(CLANG) --target=$(TRIPLE_$(word 1,$(subst /, ,$*))) \
		-c -o $@ $<

$(B)/%/boot.elf: $(B)/%/boot.o arch/boot.ld
	$(LLD) -T arch/boot.ld -o $@ $<

$(B)/%/kernel.elf: $(addprefix $(B)/%/,$(KOBJS)) \
		arch/kernel.ld
	$(LLD) --defsym KBASE=$(KBASE_$*) \
		-T arch/kernel.ld -o $@ $(filter %.o,$^)

$(B)/%/boot.bin: $(B)/%/boot.elf
	$(OBJCOPY) -O binary $< $@

# amd64 AP trampoline: own 0x7000 link, .incbin'd by smp.s.
$(B)/%/tramp.elf: $(B)/%/tramp.o arch/tramp.ld
	$(LLD) -T arch/tramp.ld -o $@ $<

$(B)/%/tramp.bin: $(B)/%/tramp.elf
	$(OBJCOPY) -O binary $< $@

$(B)/amd64/smp.o: $(B)/amd64/tramp.bin

$(B)/%/kernel.bin: $(B)/%/kernel.elf
	$(OBJCOPY) -O binary $< $@

$(B)/%/os.img: $(B)/%/boot.bin $(B)/%/kernel.bin
	cat $^ > $@
	truncate -s $(IMGSZ) $@

# ---------------- run / test ------------------------------

run-amd64: amd64
	$(QEMU_AMD64) -drive format=raw,file=$(B)/amd64/os.img \
		$(AMD64_SMP) $(QFLAGS)

run-x86: x86
	$(QEMU_X86) -drive format=raw,file=$(B)/x86/os.img \
		$(QFLAGS)

run-arm64: arm64
	$(QEMU_ARM64) $(ARM64_MACH) \
		-kernel $(B)/arm64/kernel.bin $(QFLAGS)

smoke: all
	./scripts/smoke.sh

clean:
	rm -rf $(B)
