# BOOTSTRAP — Pyroxene

## 1. Current Goal & Next 3 Steps

Goal: a bare-metal assembly OS booting on amd64, arm64 and
x86, developed against QEMU, later real hardware via IP-KVM.

1. Memory map discovery (E820 on BIOS arches, DTB parse on
   arm64 virt).
2. Physical page allocator over the discovered map.
3. Timer tick & interrupts (PIC/PIT or LAPIC; GIC +
   generic timer on arm64).

## 2. State of Play

Scaffold landed and smoke-tested (2026-12-07):

- Layout: `arch/<arch>/` per-arch sources; `build/<arch>/`
  outputs (gitignored); `scripts/smoke.sh`; `Makefile` is
  the build control system.
- Unified source tree (2026-12-07): every source is GAS
  syntax (`.s`), assembled by clang's integrated assembler
  per arch triple, linked by ld.lld through two shared
  scripts: `arch/boot.ld` (0x7c00) and `arch/kernel.ld`
  (base via `--defsym KBASE=`). NASM was dropped: it is
  x86-only, and the user wants one syntax across arches.
- x86: MBR (`boot.s`, `.code16`) loads 32 sectors to
  0x8000, A20 via port 0x92, GDT, protected mode, jumps to
  flat-binary kernel which inits COM1 (115200 8N1) and
  prints its banner.
- amd64: same MBR pattern, then PAE + EFER.LME + identity
  2 MiB page tables at 0x1000-0x3fff, long mode, 64-bit
  kernel at 0x8000.
- arm64: kernel linked at 0x40080000, loaded by QEMU
  `-M virt -kernel` as ELF, prints on PL011 at 0x09000000,
  parks on wfe.
- Decisions: BIOS legacy boot for now (UEFI is future work
  for real hardware); fixed 32-sector kernel area read by
  the MBR; boot sectors self-pad with `.org 510`.
- Milestone 2 (2026-12-07): per-arch console layer
  (`console.s`: init/putc/puts/puthex, convention in
  CLAUDE.md) and exception handling (`trap.s`): runtime-
  filled IDTs with 32 normalised ISR stubs (x86/amd64),
  2 KiB-aligned VBAR_EL1 table (arm64). Dump-and-halt
  contract; a deliberate int3/brk after the banner makes
  the trap path part of every smoke run. Kernels link from
  ordered KOBJS (entry object first, keeping _start at
  KBASE).
- Smoke criterion inherited from /tmp/baremetal-smoke
  probes: "<ARCH> BOOT OK" over serial.

## 3. Dependency Map & Version Log

- clang 18.1.3 — all assembly (integrated assembler;
  triples i686/x86_64/aarch64-unknown-none-elf)
- ld.lld 18.1.3 — all kernel links
- llvm-objcopy 18 — ELF → flat binary for BIOS path
- qemu-system-{i386,x86_64,aarch64} 8.2.2 — test targets
- GNU make, bash, coreutils (truncate, mktemp)

## 4. Golden Code Blocks

- amd64 mode climb: `arch/amd64/boot.s` (pm32/lm64) —
  verified 16→32→64 transition with minimal page tables.
- COM1 init + putc/puts/puthex: `arch/{x86,amd64}/console.s`
  — real-hardware-safe UART bring-up.
- ISR stub macro + runtime IDT fill: `arch/{x86,amd64}/trap.s`.
- EL1 vector table + ESR/ELR dump: `arch/arm64/trap.s`.
- PL011 banner loop: `arch/arm64/kernel.s` — matches the
  proven pre-scaffold probe.
- QEMU poll-and-kill harness: `scripts/smoke.sh:check()` —
  QEMU has no clean exit on hlt/wfe.

## 5. Tested & Passing Status Confirmation

`make smoke` on 2026-12-07 (milestone 2): PASS x86, amd64,
arm64 — each asserts the boot banner AND the trap dump from
the deliberate breakpoint (x86 v=03 ip=00008015, amd64
ip=...8017, arm64 esr=f2000000 elr=...40080018).
