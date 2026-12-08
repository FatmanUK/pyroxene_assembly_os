# BOOTSTRAP — Pyroxene

## 1. Current Goal & Next 3 Steps

Goal: a bare-metal assembly OS booting on amd64, arm64 and
x86, developed against QEMU, later real hardware via IP-KVM.

Next milestone to be decided (candidates: UEFI/real-
hardware boot path, LAPIC, real PL011 init, SMP bring-up,
user mode / privilege separation).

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
- Milestones 6-8 (2026-12-08): full-RAM identity mapping
  (x86 PSE 4 MiB, amd64 2 MiB pages to a 4 GiB cap, arm64
  MMU+caches with 1 GiB blocks) proven by writing the last
  RAM page; bitmap PMM with alloc/free (REUSE OK = freed
  page comes back); preemptive round-robin scheduler (3
  slots, frames on own stacks, SP-only task state);
  serial monitor shell (help/ticks/mem/peek/poke/trap)
  driven by smoke over QEMU stdin with a 2 s delay.
- Milestones 3-5 (2026-12-07): memory discovery (E820 via
  boot sector to buffer at 0x4000; arm64 FDT walk of the
  DTB, booted via Linux Image header since bare ELFs get
  no DTB from QEMU), watermark page allocator (arm64
  skips first 2 MiB; no free yet), and timer interrupts
  (PIC+PIT 100 Hz on IRQ0 vector 0x20, IDT grown to 48;
  GICv2 + EL1 physical timer PPI 30 on arm64). Boot
  output: BANNER, MEM lines, PMM pages, TICK OK, TRAP
  dump — smoke asserts all five on every arch.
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
- ISR stub macro + runtime IDT fill (idt_set):
  `arch/{x86,amd64}/trap.s`.
- EL1 vector table + ESR/ELR dump: `arch/arm64/trap.s`.
- Minimal big-endian FDT walker: `arch/arm64/mem.s`.
- Linux Image header for -kernel/booti: `arch/arm64/kernel.s`.
- PIC remap + PIT: `arch/{x86,amd64}/irq.s`; GICv2 + EL1
  timer with rearm: `arch/arm64/irq.s`.
- MMU/paging bring-up: `arch/<arch>/vm.s` (arm64 TCR/MAIR
  values; amd64 fresh pml4 chain in .bss).
- Context switch + task seeding: `arch/<arch>/{irq,sched}.s`.
- Line editor + hex parser: `arch/<arch>/shell.s`.
- PL011 banner loop: `arch/arm64/kernel.s` — matches the
  proven pre-scaffold probe.
- QEMU poll-and-kill harness: `scripts/smoke.sh:check()` —
  QEMU has no clean exit on hlt/wfe.

## 5. Tested & Passing Status Confirmation

`make smoke` on 2026-12-08 (milestone 8): PASS x86, amd64,
arm64 — each asserts banner, MEM map, VM OK (last-page
write), PMM REUSE OK (free/realloc same page), TICK OK,
SCHED OK (both demo tasks ran), the `pyx>` prompt, and the
TRAP dump raised by feeding `trap` to the shell over
stdin. Interactive amd64 session verified ticks/peek/help.
