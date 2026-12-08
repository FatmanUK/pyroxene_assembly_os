# Pyroxene

A bare-metal operating system written entirely in assembly,
targeting **amd64**, **arm64** and **x86 (32-bit)** from one
unified source tree. Developed and regression-tested against
QEMU; the amd64/arm64 UEFI path is the road to real hardware
(IP-KVM driven) later.

## What it does today

Each architecture boots to the same feature set, proven by
the smoke test on every run:

- **Boot**: BIOS MBR with mode climb (x86: protected mode;
  amd64: long mode) or Linux-Image-protocol flat binary
  (arm64), plus a **UEFI** path (amd64: `BOOTX64.EFI`
  loader; arm64: `kernel.bin` is simultaneously a Linux
  Image and a PE/COFF UEFI application).
- **Memory discovery**: E820 in real mode (x86/amd64, and
  synthesized from the UEFI memory map on that path); DTB
  walk (arm64).
- **Virtual memory**: full-RAM identity map — x86 4 MiB PSE
  pages, amd64 2 MiB pages up to 64 GiB (RAM above 4 GiB
  included; the PCI hole stays unmapped), arm64 1 GiB
  blocks with MMU + caches at EL1.
- **Memory isolation**: every user task runs in its own
  address space — supervisor/EL1-only kernel map plus only
  that task's pages (shared read-only code, private
  stack). A user fault is contained: the task dies, the
  kernel and the other tasks keep running, proven by a
  deliberate probe task on every boot (`ISOL OK`).
- **Tagged TLBs**: no flush on task switch — arm64 ASIDs
  (one per slot), x86/amd64 global kernel pages
  (`CR4.PGE`), configuration proven by readback on every
  boot (`TLB ASID/PGE OK`).
- **Task teardown**: a dead task is reaped — its page
  tables, stacks and ASID all return, proven by allocator
  accounting (`REAP OK`) and by a new task respawned onto
  the recycled pages (`RESPAWN OK`).
- **Physical allocator**: bitmap with alloc/free.
- **Interrupts & time**: LAPIC timer (x86 and amd64, PICs
  fully masked), GICv2 + EL1 generic timer (arm64).
- **Exceptions**: runtime-filled IDTs / VBAR_EL1 table with
  a dump-and-halt trap handler (kernel faults only).
- **Scheduler**: preemptive round robin on every CPU — one
  spinlocked slot table, tasks migrate across CPUs
  (`MP x4 OK` proves user code ran on all of them).
- **User mode**: the demo tasks run at ring 3 / EL0 and can
  only advance via syscalls — `int $0x30` / `svc #0`, plus
  the amd64 `syscall`/`sysret` fast path (both exercised
  every boot).
- **SMP**: 4 CPUs — INIT/SIPI trampoline (amd64), PSCI
  CPU_ON (arm64); secondaries take their own timers and
  schedule. x86 stays uniprocessor by design.
- **Shell**: polled serial monitor (`help ticks mem peek
  poke trap`).

## Build & run

Toolchain: clang/lld 18 (every source is GAS syntax,
assembled by clang's integrated assembler per target
triple), llvm-objcopy, qemu-system-{i386,x86_64,aarch64},
and OVMF/AAVMF firmware for the UEFI targets.

```
make                 # build everything into build/<arch>/
make run-amd64       # boot in QEMU, serial on stdio
make run-arm64
make run-x86
make run-uefi-amd64  # OVMF pflash + vvfat ESP
make run-uefi-arm64  # AAVMF, -M virt,acpi=off (DTB table)
make smoke           # all five boots, asserted line by line
make prove           # proving harness: static proofs, boot
                     # matrix, property and negative tests
```

Quit interactive runs with Ctrl-C (QEMU never exits on a
halted guest). The shell's `trap` command deliberately ends
the session with the trap dump.

## Layout

```
arch/<arch>/     per-arch sources (same file names serve
                 the same role on every arch)
arch/*.ld        shared linker scripts (boot sector, kernel,
                 AP trampoline, UEFI app)
scripts/smoke.sh the regression gate: five QEMU boots, each
                 must print the full feature checklist and
                 drive the shell to the trap dump
scripts/prove.sh the proving harness: artifact/style proofs,
                 a RAM/CPU boot matrix, shell-driven
                 property tests, exact-fault negative tests
build/<arch>/    outputs (gitignored)
```

Project memory lives in `BOOTSTRAP.md` (state of play,
golden code blocks, verification log) and `CLAUDE.md`
(standing orders, architecture notes, accumulated traps).
`docs/HARDWARE.md` is the real-hardware bring-up checklist
(boot media, serial expectations, every QEMU-only
assumption by file) for when the IP-KVM rig arrives.

## Conventions

- One syntax everywhere: GAS, AT&T dialect on x86.
- Code ≤70 columns, 8-character tabs, functions ≤40 lines.
- Console API per arch (`con_init/putc/puts/puthex/getc`);
  register conventions are documented at the top of each
  `console.s`.
- Syscall ABI: number in `%eax`/`%rax`/`x8`, argument in
  `%ebx`/`%rdi`/`x0`; 1 = getticks, 2 = mark(n).
- Every milestone lands as one GPG-signed commit whose
  message records what was *found*, with the smoke test
  green across all five boots.
