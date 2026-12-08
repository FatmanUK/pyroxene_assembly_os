# Pyroxene — bare-metal assembly OS

Targets: amd64, arm64, x86 (32-bit). Tested in QEMU until
real hardware (IP-KVM) is available.

## Standing orders

- **Re-read `RULES.md` before starting any work** to pick up
  behaviour-policy changes.
- The live plan is `~/.claude/plans/pyroxene.md` (per-user
  Claude plans directory) — forward work only.
  Landed work goes to `BOOTSTRAP.md` §2; traps and lessons
  go here.
- Keep `README.md` up to date: every milestone's records
  step checks it still describes the feature set, build
  targets and conventions.
- Commits are GPG-signed with the agent key, passed
  per-commit (`--gpg-sign=D6BC665B6A4A9F4314AA474B91D1F5FFE7745FB4`).
  Never push unless directly asked.
- Code: ≤70 columns, 8-char tabs, functions ≤40 lines. Long
  text strings exempt — keep them whole and searchable.

## Build & test

- `make` — build all arches into `build/<arch>/`
- `make run-amd64 | run-arm64 | run-x86` — boot in QEMU with
  serial on stdio
- `make smoke` — boot all three, assert the serial banner
  "PYROXENE <ARCH> BOOT OK" (see `scripts/smoke.sh`)

Toolchain: clang/lld 18 (integrated assembler),
llvm-objcopy, qemu-system-{x86_64,i386,aarch64} 8.2.

## Architecture notes & traps

- **Unified source tree: all GAS syntax.** NASM was dropped
  (it is x86-only and cannot target ARM64). Every `.s` is
  assembled by clang's integrated assembler with the arch's
  triple (`i686/x86_64/aarch64-unknown-none-elf`); one pair
  of shared linker scripts (`arch/boot.ld`,
  `arch/kernel.ld` with `--defsym KBASE=`) links everything
  via ld.lld. Real-mode code uses `.code16`; lld 18 handles
  the resulting 16-bit relocations (R_386_16) fine.
- Boot sectors pad themselves with `.org 510` + signature;
  keep all boot-sector data in `.text` or the padding and
  objcopy output break.
- Boot path (x86/amd64): BIOS MBR at 0x7c00 reads a fixed
  32-sector kernel area (CHS, INT 13h) to 0x8000, then mode
  climb. amd64 adds identity paging of the low 2 MiB (PML4
  0x1000, PDPT 0x2000, PD 0x3000, one 2 MiB page) before the
  far jump into long mode.
- Disk images must be padded to 33 sectors (`truncate`) or
  QEMU fails the INT 13h read of the full kernel area.
- Kernels are ELF (clang IAS → ld.lld -T) then flattened
  with llvm-objcopy for the BIOS path. arm64 stays ELF: QEMU `-M virt -kernel` loads ELF segments at their
  link address; RAM base 0x40000000, entry 0x40080000,
  PL011 UART data register 0x09000000.
- QEMU never exits on hlt/wfe: the smoke test polls the
  serial log for the banner and kills QEMU; interactive
  `make run-*` is quit with Ctrl-C.
- Serial: COM1 0x3f8 initialised to 115200 8N1 before use
  (QEMU tolerates no init; real hardware will not).
- Console API (`arch/<arch>/console.s`): con_init,
  con_putc, con_puts, con_puthex. Args: x86 char %bl / str
  %esi / val %eax (8 digits); amd64 %bl / %rsi / %rax (16);
  arm64 w0 / x0 / x0 (16). Clobbers documented per file;
  callers keep state in preserved regs (%ebp/%edi,
  %rbp/%rdi, x19-x29).
- Traps (`arch/<arch>/trap.s`): x86/amd64 IDTs are filled
  at runtime from a stub table — static gate encoding
  splits offsets into halves and is not worth hand
  assembly. ISR stubs normalise to [vector][error][ip] by
  pushing a dummy error code where the CPU pushes none
  (vectors 8,10-14,17,21 push one). amd64 gates use
  selector 0x18 (boot GDT 64-bit code). arm64: VBAR_EL1
  table must be 2 KiB aligned, entries 128 B apart; brk's
  ESR EC is 0x3C (0xf2000000). The arm64 entry needed a
  stack before any nested bl (4 KiB in .bss).
- The deliberate `int3`/`brk #0` lives in the shell's
  `trap` command; the smoke test feeds `trap\r` on QEMU
  stdin (delayed 2 s: bytes sent at startup reach the
  16550 before con_init, whose FIFO clear wipes them) and
  asserts the "PYROXENE TRAP" dump. Don't remove it
  without replacing the smoke assertion.
- VM: x86 PSE 4 MiB pages, amd64 2 MiB pages capped at
  4 GiB (tables in runtime-zeroed .bss), arm64 1 GiB L1
  blocks (GiB 0 = device for PL011/GIC; T0SZ=25, IPS
  40-bit on cortex-a57; MMU on = caches on). aarch64 ADD
  immediates are 12-bit: step cursors by 1 GiB via a
  register. vm_test writes the LAST RAM page.
- Scheduler: per-task state is one saved SP; the tick
  handler saves a full frame (x86 pusha, amd64 15 GPRs +
  iretq frame with null SS — legal at CPL0 in long mode —
  arm64 272-byte x0-x30+ELR+SPSR frame) and round-robins 3
  slots. New tasks are seeded stacks shaped exactly like
  that frame. Exception entry masks IRQs, so the trap dump
  freezes scheduling.
- Shell: polled RX; `peek`/`poke` take hex; `trap` ends
  the session by design.
- llvm-objcopy -O binary does not materialise trailing
  .bss: anything in .bss (IDT, stacks) is NOT zeroed at
  load — initialise it at runtime before use. Zero-init
  counters (ticks) go in .data, which IS in the image.
- QEMU passes a DTB (x0) and loads one into RAM only for
  kernels using the **Linux boot protocol**; a bare ELF
  `-kernel` on virt gets neither. The arm64 kernel.bin
  therefore starts with a Linux Image header (text_offset
  0x80000 = link address, magic "ARM\x64") and QEMU/U-Boot
  boot the flat binary. kernel.elf remains for debugging.
- E820 is collected by the boot sectors in real mode into
  a fixed buffer: dword count at 0x4000, 24-byte entries
  from 0x4008 (amd64 page tables end at 0x3fff). mem_init
  prints the map and picks the largest usable region
  >=1 MiB (x86 skips entries with high dwords set — PAE
  out of scope).
- pmm is a watermark (bump) allocator; arm64 skips the
  first 2 MiB of RAM (DTB at base, kernel at +0x80000).
  No free() — replace when something returns pages.
- IRQs: PIC remapped to 0x20-0x2f, PIT ch0 100 Hz; all 16
  gates point at a spurious sink (masked PICs still emit
  spurious IRQ7) before IRQ0 gets the tick handler; gates
  are set via idt_set in trap.s (IDT is 48 entries).
  arm64: GICv2 at 0x08000000/0x08010000 (QEMU virt
  default), EL1 physical timer is PPI 30, rearmed by
  writing cntp_tval_el0 each tick; never EOI INTID 1023.
  The vector-table IRQ slots (0x080/0x280) branch to
  irq_handler, the rest to trap_common.
- Makefile trap: an inline comment after a variable value
  embeds trailing whitespace in the value — keep comments on
  their own line.
