# BOOTSTRAP — Pyroxene

## 1. Current Goal & Next 3 Steps

Goal: a bare-metal assembly OS booting on amd64, arm64 and
x86, developed against QEMU, later real hardware via IP-KVM.

1. Exception handling: IDT + fault reporting (amd64/x86),
   EL1 vector table (arm64).
2. Common console/klog layer so banners and panics share
   one code path per arch.
3. Memory map discovery (E820 on BIOS arches, DTB parse on
   arm64 virt).

## 2. State of Play

Scaffold landed and smoke-tested (2026-12-07):

- Layout: `arch/<arch>/` per-arch sources; `build/<arch>/`
  outputs (gitignored); `scripts/smoke.sh`; `Makefile` is
  the build control system.
- x86: MBR (`boot.asm`, nasm -f bin) loads 32 sectors to
  0x8000, A20 via port 0x92, GDT, protected mode, jumps to
  flat-binary kernel which inits COM1 (115200 8N1) and
  prints its banner.
- amd64: same MBR pattern, then PAE + EFER.LME + identity
  2 MiB page tables at 0x1000-0x3fff, long mode, 64-bit
  kernel at 0x8000.
- arm64: GAS-syntax kernel assembled by clang
  (`aarch64-unknown-none-elf`), linked by ld.lld at
  0x40080000, loaded by QEMU `-M virt -kernel` as ELF,
  prints on PL011 at 0x09000000, parks on wfe.
- Decisions: NASM for all x86-family code, clang IAS for
  arm64 (NASM cannot target ARM); ld.lld links all kernels;
  BIOS legacy boot for now (UEFI is future work for real
  hardware); fixed 32-sector kernel area read by the MBR.
- Smoke criterion inherited from /tmp/baremetal-smoke
  probes: "<ARCH> BOOT OK" over serial.

## 3. Dependency Map & Version Log

- nasm 2.16.01 — x86/amd64 assembly
- clang 18.1.3 — arm64 assembly (integrated assembler)
- ld.lld 18.1.3 — all kernel links
- llvm-objcopy 18 — ELF → flat binary for BIOS path
- qemu-system-{i386,x86_64,aarch64} 8.2.2 — test targets
- GNU make, bash, coreutils (truncate, mktemp)

## 4. Golden Code Blocks

- amd64 mode climb: `arch/amd64/boot.asm` (pm32/lm64) —
  verified 16→32→64 transition with minimal page tables.
- COM1 init + putc/puts: `arch/{x86,amd64}/kernel.asm` —
  real-hardware-safe UART bring-up.
- PL011 banner loop: `arch/arm64/kernel.s` — matches the
  proven pre-scaffold probe.
- QEMU poll-and-kill harness: `scripts/smoke.sh:check()` —
  QEMU has no clean exit on hlt/wfe.

## 5. Tested & Passing Status Confirmation

`make smoke` on 2026-12-07: PASS x86, PASS amd64, PASS
arm64 (banner observed on serial for all three).
