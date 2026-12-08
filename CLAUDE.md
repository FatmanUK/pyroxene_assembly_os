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

- `make` — build all arches into `build/<arch>/`, UEFI
  artifacts included
- `make run-amd64 | run-arm64 | run-x86` — boot in QEMU with
  serial on stdio; `run-uefi-amd64 | run-uefi-arm64` boot
  through OVMF/AAVMF (vvfat ESP)
- `make smoke` — five boots (BIOS x86/amd64, Image arm64,
  both UEFI), assert the full feature list per boot
- `make prove` — proving harness (`scripts/prove.sh`):
  static artifact/style proofs, a RAM/CPU boot matrix,
  shell-driven property tests, exact-fault negative tests

Toolchain: clang/lld 18 (integrated assembler),
llvm-objcopy, qemu-system-{x86_64,i386,aarch64} 8.2,
ovmf + qemu-efi-aarch64 2024.02 (firmware for UEFI runs).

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
- User mode: x86/amd64 run a kernel GDT (user.s; TSS with
  esp0/rsp0, installed BEFORE trap_init — amd64 gates use
  selector 0x08 of the new GDT, nothing depends on the boot
  GDT anymore, which the UEFI path requires). Syscall gate
  is int 0x30 (int 0x80 would need a 129-entry IDT; ours is
  64, zeroed in trap_init since gates 48-63 are otherwise
  never written). The gate's DPL3 is patched into the type
  word after idt_set. Per-task kernel stacks: the switch
  path retargets TSS.esp0/rsp0; arm64 keeps SP_EL1 per task
  naturally and SP_EL0 lives in the frame at offset 264.
- VMSAv8 rule: a block writable at EL0 is never executable
  at EL1. arm64 therefore cannot set AP[1] on all RAM (x86
  sets U/S everywhere, fine there): vm.s routes the first
  RAM GiB through an L2 table whose single EL0-RWX 2 MiB
  window sits at mem_base+2MiB = the pmm region start,
  where every early allocation lands; user_init copies a
  position-independent task loop there. Kernel .data is
  thus unreachable from EL0 on arm64.
- amd64 LAPIC: 0xfee00000 is NOT covered by the RAM
  identity map — it has its own PDE, PCD|PWT (MMIO must not
  be WB-cached), kernel-only. SVR spurious vector reuses
  the 0x2f sink gate. Timer calibrated against a polled
  one-shot PIT; both PICs remapped then fully masked.
- arm64 PL011 is really programmed now (IBRD 13/FBRD 1 for
  115200 at QEMU virt's 24 MHz UARTCLK; real boards differ
  — read the clock from the DTB when hardware lands).
  Register split inside console.s: con_puts cursor x10,
  con_puthex x11-x14, UART scratch x15 — a putc draft that
  polled FR into w10 silently ate every string's tail while
  puthex survived; document per-routine registers.
- SMP: amd64 trampoline is linked standalone at 0x7000 and
  .incbin'd into smp.s (no PIC games); mailbox 0x6f00 holds
  CR3/stack/entry; APs woken one at a time (single stack
  slot), delays ride the tick. arm64 PSCI CPU_ON answers on
  the HVC conduit (QEMU virt, no EL3); context-id carries
  the stack and arrives in x0. Secondaries replay the BSP
  MMU setup BEFORE ldxr/stxr (exclusives are reliable only
  on cacheable mappings). Bring-up degrades gracefully at
  -smp 1 (waits time out; line reads x1).
- UEFI: llvm-objcopy cannot emit PE, so the MZ/PE32+
  headers are assembler data (uefi.s standalone for amd64;
  arm64 kernel.bin is dual Image+PE — code0 is the "MZ"
  add x13,x18,#0x16 trick, 0x3c points at the PE header,
  sizes come from pe_* symbols in kernel.ld because the
  assembler cannot do cross-section arithmetic).
  FileAlignment/SectionAlignment of 8 and one RWX section
  satisfy both OVMF and AAVMF.
- GAS trap: on aarch64, .word emits FOUR bytes — every
  16-bit PE field and GUID half must be .hword. Symptom:
  AAVMF "Not Found" on a file that exists; llvm-readobj
  "incorrect PE magic" means shifted offsets.
- AAVMF publishes the DTB config table only with acpi=off
  (-M virt,acpi=off on the UEFI arm64 targets). The arm64
  stub exits boot services and enters the kernel MMU-off
  (clean the copied image to PoC with dc cvac first) so
  both boot paths are identical from entry onward. The
  UEFI map is taken only for its key on arm64; memory
  discovery stays with the DTB (we never call runtime
  services). amd64 translates the map into the E820 buffer
  and mirrors the BIOS stack (rsp 0x7c00) before jumping.
- smoke/prove stdin feed is prompt-triggered (grep the live
  log for "pyx>"), not a fixed sleep: firmware adds seconds
  before con_init and early bytes die in the FIFO clear.
  Feeder subshells may also compute guest addresses from
  the guest's own output (prove.sh poke/peek).
- Known limit: amd64 RAM above the 4 GiB map cap would hand
  the pmm an unmapped region (largest-region pick); the
  prove matrix tops out at -m 3G until large-RAM support.
