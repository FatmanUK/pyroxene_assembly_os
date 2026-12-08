# BOOTSTRAP — Pyroxene

## 1. Current Goal & Next 3 Steps

Goal: a bare-metal assembly OS booting on amd64, arm64 and
x86, developed against QEMU, later real hardware via IP-KVM.

Next milestone to be decided (candidate pool: amd64 PCID
when real hardware arrives — QEMU TCG has no PCID/INVPCID;
a real TLB shootdown IPI to replace the reaper's 2-tick
wait; a voluntary exit syscall sharing the sched_exit
path; the PL011 DTB clock read, REQUIRED before real
arm64 hardware — see docs/HARDWARE.md; x86 PAE if 32-bit
big RAM ever matters; grow `make prove` with every
feature).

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
- Milestones 19-21 (2026-12-08): TLB tags — arm64 ASIDs
  (ASID = slot in TTBR0, nG on user leaves and task-table
  fills, no flush on switch) and x86/amd64 CR4.PGE (QEMU
  TCG has no PCID/INVPCID, probed; PCID pooled for real
  hardware). The consistency rule that shaped it: a
  global entry over any user-mappable VA shadows the
  per-task translation across the switch, so globals
  exist only below pstart (kernel-image block + MMIO),
  with pstart rounded up to the arch block size. Task
  teardown — ufault now ends the task: sched_exit marks
  the slot ZOMBIE without saving its sp and resumes the
  picked frame via the irq stub's exported tail; the
  reaper (BSP main) flushes the dead translations (tlbi
  aside1is / 2-tick CR3-reload wait), vm_free walks the
  tree freeing only task-owned pages, and accounting
  (pmm_used vs the pre-task-C baseline) proves total
  reclaim: PYROXENE REAP OK. A respawn into the freed
  slot recycles pages and ASID: PYROXENE RESPAWN OK.
  Real-hardware bring-up checklist: docs/HARDWARE.md
  (boot media, serial, every QEMU-only assumption by
  file; PL011 DTB clock read flagged REQUIRED).
- Milestones 15-18 (2026-12-08): memory isolation —
  per-task page tables built copy-on-walk (owner test:
  kernel tables sit below pstart, task tables are pmm
  pages above it), supervisor/EL1-only kernel maps, a
  shared EL0-RO+exec code page + private stacks, and
  user-fault containment (ring-3/EL0 faults park the task
  on a kernel idle stub; a deliberate probe task proves
  PYROXENE ISOL OK every boot); SMP scheduler — all CPUs
  round-robin one spinlocked 7-slot FREE/READY/RUNNING
  table, per-CPU TSSes (ltr busy-marks a descriptor),
  secondaries rerun trap_init/irq_init (GIC PPI enables
  and GICC are banked), tasks migrate and PYROXENE MP x4
  OK asserts user code ran on every CPU (x1 at -smp 1 and
  on UP x86); amd64 syscall/sysret fast path (STAR
  0x10:0x08, SFMASK IF|DF, swapgs to a percpu kernel rsp;
  the demo loop exercises syscall AND int 0x30) and the
  x86 LAPIC timer (PICs fully masked); RAM above 4 GiB on
  amd64 (64-PD .bss pool, GiB-3 PCI hole skipped, pmm
  uncapped, UEFI E820 translation merges the fragmented
  map — a raw copy dropped the high descriptors at its
  entry cap). prove grew to 24 checks (6 GiB matrix,
  5 GiB poke/peek roundtrip).
- Milestones 9-14 (2026-12-08): user mode (ring-3/EL0 demo
  tasks, int 0x30 / svc #0 syscalls — nr+arg, getticks and
  mark; kernel GDT+TSS on x86/amd64 installed before
  trap_init; arm64 EL0 window at mem_base+2MiB since
  EL0-writable implies EL1-PXN); LAPIC timer on amd64 (PIT-
  calibrated, PICs fully masked) and real PL011 init;
  SMP x4 (INIT/SIPI trampoline at 0x7000 / PSCI CPU_ON via
  HVC, secondaries park after an atomic check-in, graceful
  at -smp 1); UEFI boot (hand-written PEs: standalone
  BOOTX64.EFI embedding the kernel + E820 synthesis from
  the UEFI map; arm64 kernel.bin dual Image+PE entering the
  kernel MMU-off with the DTB from the config table);
  README.md; proving harness (`make prove`: static proofs,
  RAM/CPU boot matrix, shell property tests, exact-fault
  negative tests — 20/20). Smoke grew to five boots with a
  prompt-triggered stdin feed.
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
- ovmf / qemu-efi-aarch64 2024.02 — UEFI firmware
  (/usr/share/OVMF/OVMF_CODE_4M.fd + VARS,
  /usr/share/qemu-efi-aarch64/QEMU_EFI.fd)
- GNU make, bash, coreutils (truncate, mktemp, od, expand)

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
  QEMU has no clean exit on hlt/wfe; stdin feed is
  prompt-triggered off the live log.
- Kernel GDT+TSS and syscall gate: `arch/{x86,amd64}/user.s`.
- EL0 window mapping + PI task-loop copy:
  `arch/arm64/{vm,user}.s`.
- LAPIC enable/calibrate (PIT-polled): `arch/amd64/irq.s`.
- Real PL011 bring-up: `arch/arm64/console.s`.
- Real-mode AP trampoline + one-at-a-time INIT/SIPI:
  `arch/amd64/{tramp,smp}.s`; PSCI CPU_ON + secondary MMU
  replay: `arch/arm64/smp.s`.
- Hand-written PE32+ headers: `arch/amd64/uefi.s` (full
  loader: map→E820, ExitBootServices retry, relocate+jump)
  and `arch/arm64/kernel.s` (dual Image+PE stub with
  config-table DTB lookup and MMU-off handover).
- Guest-driven property/negative tests:
  `scripts/prove.sh` (feeder computes addresses from the
  guest's own boot log).
- Copy-on-walk per-task page tables (vm_task/vm_umap +
  the pstart ownership test): `arch/<arch>/vm.s`.
- User-fault containment (frame rewrite to a park stub):
  `ufault` in `arch/<arch>/user.s` + trap.s origin check.
- SMP slot scheduler with correct lock lifetime:
  `sched_pick` in `arch/<arch>/sched.s` (arm64 version is
  stack-free and switches SP itself).
- syscall/sysret entry without a stack switch:
  `syscall_entry`/`sys_fast_init` in `arch/amd64/user.s`.
- UEFI->E820 translation with region merging:
  `e820_fill` in `arch/amd64/uefi.s`.
- ASID-tagged TTBR switch (no flush): `sched_pick` +
  mktask's `orr root, slot<<48` in `arch/arm64/sched.s`;
  the global/non-global split: `vm_fill`/`vm_map_l2` in
  `arch/<arch>/vm.s`.
- Dying-task exit with correct lock lifetime:
  `sched_exit` -> `pick_scan` in `arch/<arch>/sched.s`,
  jumping into the exported `irq_resume` tail.
- Table-tree free walk (ownership test, leaves kept):
  `vm_free`/`vm_freet` in `arch/<arch>/vm.s`.
- Reap-by-accounting + respawn: `reap_check`/`reap`/
  `respawn` in `arch/<arch>/sched.s` with `pmm_used`.

## 5. Tested & Passing Status Confirmation

`make smoke` on 2026-12-08 (milestone 21): PASS x86, amd64,
arm64, uefi-amd64, uefi-arm64 — each asserts banner, MEM
map, TLB PGE/ASID OK (tagged-TLB config proven by
readback), VM OK, REUSE OK, TICK OK (LAPIC on x86 and
amd64), USER OK (both syscall paths on amd64), ISOL OK
(contained user fault from the probe task), SCHED OK,
SMP x4 OK and MP x4 OK (amd64/arm64; MP x1 on x86),
REAP OK (the dead probe's pages all back, by pmm_used
accounting), RESPAWN OK (a new task on the recycled pages
and ASID marks), the `pyx>` prompt, and the TRAP dump
driven over stdin. `make prove` on the same date: 24/24
(static proofs, 512M/3G/6G matrix with the per-arch TLB
line, -smp 1 degradation to SMP/MP x1, UEFI at 3G and 6G,
ticks monotonicity, poke/peek roundtrips low and at 5 GiB,
kernel text readback, exact #PF / translation-fault /
breakpoint dumps).
