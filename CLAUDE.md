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

Toolchain: nasm 2.16, clang/lld 18, llvm-objcopy,
qemu-system-{x86_64,i386,aarch64} 8.2.

## Architecture notes & traps

- **NASM is x86-only.** arm64 sources are GAS syntax in
  `arch/arm64/*.s`, assembled by clang's integrated
  assembler (`--target=aarch64-unknown-none-elf`). This was
  proven in the pre-scaffold probes.
- Boot path (x86/amd64): BIOS MBR at 0x7c00 reads a fixed
  32-sector kernel area (CHS, INT 13h) to 0x8000, then mode
  climb. amd64 adds identity paging of the low 2 MiB (PML4
  0x1000, PDPT 0x2000, PD 0x3000, one 2 MiB page) before the
  far jump into long mode.
- Disk images must be padded to 33 sectors (`truncate`) or
  QEMU fails the INT 13h read of the full kernel area.
- Kernels are ELF (nasm -f elf32/elf64 → ld.lld -T) then
  flattened with llvm-objcopy for the BIOS path. arm64 stays
  ELF: QEMU `-M virt -kernel` loads ELF segments at their
  link address; RAM base 0x40000000, entry 0x40080000,
  PL011 UART data register 0x09000000.
- QEMU never exits on hlt/wfe: the smoke test polls the
  serial log for the banner and kills QEMU; interactive
  `make run-*` is quit with Ctrl-C.
- Serial: COM1 0x3f8 initialised to 115200 8N1 before use
  (QEMU tolerates no init; real hardware will not).
- Makefile trap: an inline comment after a variable value
  embeds trailing whitespace in the value — keep comments on
  their own line.
