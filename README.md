# Pyroxene

A bare-metal operating system written entirely in assembly,
targeting **amd64** and **arm64** from one unified source
tree. Developed and regression-tested against
QEMU; the amd64/arm64 UEFI path is the road to real hardware
(IP-KVM driven) later.

## What it does today

Each architecture boots to the same feature set, proven by
the smoke test on every run:

- **Boot**: BIOS MBR with mode climb to long mode (amd64)
  or Linux-Image-protocol flat binary (arm64), plus a **UEFI** path (amd64: `BOOTX64.EFI`
  loader; arm64: `kernel.bin` is simultaneously a Linux
  Image and a PE/COFF UEFI application).
- **Memory discovery**: E820 in real mode (amd64, and
  synthesized from the UEFI memory map on that path); DTB
  walk (arm64).
- **Hardware discovery**: on arm64 the PL011 base and
  clock (the console computes its own divisor), the GIC
  bases **and version** (v2 or the v3 system-register CPU
  interface), the PSCI conduit (hvc/smc) and the CPU list
  all come from the device tree, with QEMU virt defaults
  as the fallback — the discovered values are printed and
  asserted on every boot. On amd64 the CPU list comes
  from the ACPI MADT (RSDP via the UEFI config table or
  the BIOS-era EBDA/0xe0000 scan).
- **Virtual memory**: full-RAM identity map — amd64 2 MiB
  pages up to 64 GiB (RAM above 4 GiB
  included; the PCI hole stays unmapped), arm64 1 GiB
  blocks with MMU + caches at EL1.
- **Memory isolation**: every user task runs in its own
  address space — supervisor/EL1-only kernel map plus only
  that task's pages (shared read-only code, private
  stack). A user fault is contained: the task dies, the
  kernel and the other tasks keep running, proven by a
  deliberate probe task on every boot (`ISOL OK`).
- **Tagged TLBs**: no flush on task switch — arm64 ASIDs
  (one per slot), amd64 global kernel pages
  (`CR4.PGE`), configuration proven by readback on every
  boot (`TLB ASID/PGE OK`).
- **Task teardown**: a dead task is reaped — its page
  tables, stacks and ASID all return, proven by allocator
  accounting (`REAP OK`) and by a new task respawned onto
  the recycled pages (`RESPAWN OK`). Stale translations
  are flushed deterministically: a broadcast `tlbi` on
  arm64, a cross-CPU shootdown IPI on amd64 (`SHOOT OK`).
  Tasks can also die voluntarily via the exit syscall —
  the respawned task does, and is reaped clean a second
  time (`EXIT OK`).
- **Physical allocator**: bitmap with alloc/free.
- **Interrupts & time**: LAPIC timer (amd64, PICs masked
  except the UART line); GICv2 or GICv3 — chosen by the
  DTB at runtime — + EL1 generic timer (arm64). Serial
  RX is interrupt-driven on both: an ISR-fed ring feeds
  the shell (`RX OK` on every boot proves the path; the
  amd64 line rides the legacy PIC into LVT LINT0 ExtINT,
  the arm64 PL011 SPI number comes from the DTB).
  Wall-clock time comes from the platform RTC — CMOS on
  amd64, DTB-discovered PL031 on arm64 — printed at boot
  and by the shell's `date` (`DATE` asserted every boot;
  the harness pins the clock and asserts the exact civil
  date, proving the arm64 epoch→calendar conversion).
- **Exceptions**: runtime-filled IDTs / VBAR_EL1 table with
  a dump-and-halt trap handler (kernel faults only).
- **Scheduler**: preemptive round robin on every CPU — one
  spinlocked slot table, tasks migrate across CPUs
  (`MP x4 OK` proves user code ran on all of them). Tasks
  can sleep: a WAITING slot parks until its wake tick and
  is promoted back in place (`SLEEP OK`).
- **IPC**: one-word mailbox per task slot — `recv` parks
  the task (woken only by a sender), `send` delivers and
  wakes. Proven every boot by a receiver task that waits,
  gets a magic word and exits (`IPC OK`); the shell's
  `send <slot> <val>` is harness-driven, with busy and
  bad-slot sends refused.
- **User mode**: the demo tasks run at ring 3 / EL0 and can
  only advance via syscalls — `int $0x30` / `svc #0`, plus
  the amd64 `syscall`/`sysret` fast path (both exercised
  every boot).
- **Programs from disk**: the OS runs code it did not boot
  with — standalone flat binaries built per arch and
  tarred onto the data disk are loaded into task-owned
  pages (up to 16 KiB, non-contiguous frames mapped
  consecutively at a fixed user VA clear of every kernel
  mapping), run at ring 3 / EL0 in their own address
  spaces, and reaped clean. `probe.bin` proves the
  loader (`EXEC OK`: a counter only it marks grew and
  every page came back); `hello.bin` prints its own
  `HELLO OK` line through the putc syscall; `big.bin`
  spans two pages and prints `BIG OK` from the second —
  all three on every boot. The shell's `run <file>`
  starts any program on the disk (missing names and
  oversize files answer `?`).
- **SMP**: the discovered CPUs — MADT (amd64, INIT/SIPI
  trampoline) or DTB `/cpus` (arm64, PSCI CPU_ON) — are
  woken, up to 3 secondaries; `CPUS <n>` is asserted at
  every -smp count and secondaries take their own timers
  and schedule.
- **Storage**: a virtio-blk data disk rides on every boot
  and is discovered at runtime — a PCI bus-0 scan on
  amd64 (transitional or modern-only device; the driver
  speaks the virtio 1.0 capability transport and pins
  the register BAR itself, since UEFI firmware parks it
  above the identity map), a probe of the DTB's
  `virtio,mmio` transports on arm64 (version 2, the
  virtio 1.0 register set; legacy v1 devices are
  rejected and the boot degrades to diskless) — and its
  capacity is printed and asserted with a transport
  marker (`BLK m=<sectors>`). Sectors are read and
  written through a polled split virtqueue
  (`DISK OK` proves sector 0 parses as the disk's ustar
  header; `WBLK OK` proves a write roundtrips through
  the last sector on every boot; the shell's
  `read <sector>` and `write <sector> <val>` are driven
  by the harness both in range and past the capacity,
  where the device must report an error). Test boots
  attach the disk with `snapshot=on` so guest writes
  never dirty the build artifact. On arm64 every DMA
  buffer is cleaned/invalidated to PoC — a no-op under
  QEMU, required on real hardware.
- **Filesystem**: the data disk is a plain POSIX ustar
  archive (built by `tar` from `fs/`), read by a
  sequential header walk — `ls` and `cat <name>` in the
  shell, both harness-driven (`FS OK` on every boot is
  literally the content of `boot.txt`, cat'ed at boot;
  `cat` of a missing name answers `?`). Files can be
  **created**: `put <name>` appends a header (with a
  real checksum), data and fresh end blocks — host GNU
  tar, which verifies checksums, lists and extracts the
  guest-written archive byte-exactly. `PUT OK` on every
  boot is the content of a note.txt the kernel creates
  and cats back through the device; on a persisted image
  the creation is skipped, so what `put` wrote in one
  boot is still there in the next.
- **Shell**: serial monitor on the IRQ-fed RX ring
  (`help ticks date mem peek poke read ls cat ps kill
  spawn run send trap`) with task control — `kill`
  reaps a running task through the same freeing path as
  the boot-time reaper, `spawn` builds a new one into the
  freed slot (`KILLED`/`SPAWNED`, proven by the harness).

## Build & run

Toolchain: clang/lld 18 (every source is GAS syntax,
assembled by clang's integrated assembler per target
triple), llvm-objcopy, qemu-system-{x86_64,aarch64},
and OVMF/AAVMF firmware for the UEFI targets.

```
make                 # build everything into build/<arch>/
make run-amd64       # boot in QEMU, serial on stdio
make run-arm64
make run-uefi-amd64  # OVMF pflash + vvfat ESP
make run-uefi-arm64  # AAVMF, -M virt,acpi=off (DTB table)
make smoke           # all four boots, asserted line by line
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
scripts/smoke.sh the regression gate: four QEMU boots, each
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

- One syntax everywhere: GAS, AT&T dialect on amd64.
- Code ≤70 columns, 8-character tabs, functions ≤40 lines.
- Console API per arch (`con_init/putc/puts/puthex/getc`);
  register conventions are documented at the top of each
  `console.s`.
- Syscall ABI: number in `%rax`/`x8`, argument in
  `%rdi`/`x0` (second argument in `%rsi`/`x1`);
  1 = getticks, 2 = mark(n), 3 = exit,
  4 = sleep(n ticks), 5 = send(dst, val),
  6 = recv, 7 = putc(ch) (3-7 gate/svc only —
  state-changing and console syscalls never use the
  amd64 fast path).
- Every milestone lands as one GPG-signed commit whose
  message records what was *found*, with the smoke test
  green across all four boots.
