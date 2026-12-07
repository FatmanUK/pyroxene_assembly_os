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
- The kernel's deliberate `int3`/`brk #0` after the banner
  is the trap-path self-test; the smoke test asserts both
  the banner and the "PYROXENE TRAP" dump. Don't remove it
  without replacing the smoke assertion.
- llvm-objcopy -O binary does not materialise trailing
  .bss: anything in .bss (IDT, stacks) is NOT zeroed at
  load — initialise it at runtime before use.
- Makefile trap: an inline comment after a variable value
  embeds trailing whitespace in the value — keep comments on
  their own line.
