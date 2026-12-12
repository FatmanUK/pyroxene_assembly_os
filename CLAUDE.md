# Pyroxene — bare-metal assembly OS

Targets: amd64 and arm64 (32-bit x86 was dropped in M22:
unreachable on modern hardware, tripled the work). Tested
in QEMU until real hardware (IP-KVM) is available.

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
- Keep `docs/HANDOFF.md` current at every milestone
  commit (last commit, gate status, remaining plan work)
  so the user can hand off to a fresh session at any
  point. Remind the user to hand off only when the
  session runs long (>30 responses / nearing
  compaction), per `RULES.md` — track completion is
  NOT a handoff trigger.
- Record every design decision (a choice that could have
  gone another way, plus the reasoning) in
  `docs/DECISIONS.md` as it is made; traps and lessons
  stay here.
- Commits are GPG-signed with the agent key, passed
  per-commit (`--gpg-sign=D6BC665B6A4A9F4314AA474B91D1F5FFE7745FB4`).
  Never push unless directly asked.
- Code: ≤70 columns, 8-char tabs, functions ≤40 lines. Long
  text strings exempt — keep them whole and searchable.

## Build & test

- `make` — build all arches into `build/<arch>/`, UEFI
  artifacts included
- `make run-amd64 | run-arm64` — boot in QEMU with
  serial on stdio; `run-uefi-amd64 | run-uefi-arm64` boot
  through OVMF/AAVMF (vvfat ESP)
- `make smoke` — four boots (BIOS amd64, Image arm64,
  both UEFI), assert the full feature list per boot
- `make prove` — proving harness (`scripts/prove.sh`):
  static artifact/style/budget proofs, a RAM/CPU boot
  matrix (512M/3G/6G; -smp 1/2 and gic-version=3 runs),
  shell-driven property tests (incl. a >4 GiB poke/peek
  roundtrip and a kill/spawn lifecycle), two-boot
  persistence + host-tar interop, exact-fault negative
  tests — 32 PASS lines

Toolchain: clang/lld 18 (integrated assembler),
llvm-objcopy, qemu-system-{x86_64,aarch64} 8.2,
ovmf + qemu-efi-aarch64 2024.02 (firmware for UEFI runs).

## Architecture notes & traps

- **Unified source tree: all GAS syntax.** NASM was dropped
  (it is x86-only and cannot target ARM64). Every `.s` is
  assembled by clang's integrated assembler with the arch's
  triple (`x86_64/aarch64-unknown-none-elf`); one pair
  of shared linker scripts (`arch/boot.ld`,
  `arch/kernel.ld` with `--defsym KBASE=`) links everything
  via ld.lld. Real-mode code uses `.code16`; lld 18 handles
  the resulting 16-bit relocations (R_386_16) fine.
- Boot sectors pad themselves with `.org 510` + signature;
  keep all boot-sector data in `.text` or the padding and
  objcopy output break.
- Boot path (amd64): BIOS MBR at 0x7c00 reads a fixed
  32-sector kernel area (CHS, INT 13h) to 0x8000, then mode
  climb with identity paging of the low 2 MiB (PML4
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
  con_putc, con_puts, con_puthex. Args: amd64 char %bl /
  str %rsi / val %rax (16 digits); arm64 w0 / x0 / x0
  (16). Clobbers documented per file; callers keep state
  in preserved regs (%rbp/%rdi, x19-x29).
- Traps (`arch/<arch>/trap.s`): the amd64 IDT is filled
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
  stdin once the prompt shows (bytes sent before con_init
  die in its FIFO clear) and asserts the "PYROXENE TRAP"
  dump. Don't remove it without replacing the smoke
  assertion.
- VM: amd64 2 MiB pages from a
  64-entry PD pool (documented 64 GiB cap; the pool is
  .bss = RAM not image bytes, but _end must stay below the
  0x80000 EBDA line — 0x4d1e0 today), arm64 1 GiB L1
  blocks (GiB 0 = device for PL011/GIC; first RAM GiB via
  an L2 table; T0SZ=25, IPS 40-bit on cortex-a57; MMU on =
  caches on). amd64 GiB 3 (0xc0000000-0xffffffff) is the
  pc PCI/MMIO hole: NO RAM blocks there (WB-mapping flash/
  IOAPIC is a latent bug), only the uncached LAPIC PDE in
  its pool PD. aarch64 ADD immediates are 12-bit: step
  cursors by 1 GiB via a register. vm_test writes the LAST
  RAM page (above 4 GiB at -m 6G).
- Memory isolation (per-task address spaces): kernel maps
  are supervisor/EL1-only; vm_task builds per-task copies
  whose only user-visible leaves are that task's pages
  (shared RO+exec code page, private RW stack). U/S (and
  AP[1]) is effectively ANDed across levels, so user bits
  go only on the task's own path; a copied kernel level
  stays protected for free. Ownership test for
  copy-on-walk: kernel tables live in .bss below pstart,
  task tables are pmm pages at or above it — no
  bookkeeping. arm64 EL0 code pages are EL0-RO+exec (AP
  0b11), dodging the EL0-writable=>EL1-PXN rule entirely.
- TLB tags (M19): arm64 ASID = slot index in TTBR0 (TCR
  A1=0, 8-bit), nG on user leaves AND task-table fills; no
  flush on switch. amd64 uses CR4.PGE instead — QEMU
  8.2 TCG supports neither PCID nor INVPCID (probed with
  -cpu qemu64,enforce,+pcid; PCID is pooled hardware-only
  work). THE RULE: a global entry over any VA a task may
  map user-visible outlives the switch and shadows the
  per-task translation (stale-supervisor #PF / arm64
  dual-match TLB conflict). So globals exist only below
  pstart (kernel-image block, LAPIC/device mappings), and
  pstart is rounded UP to the arch block size (2 MiB on
  amd64) so no user page can share a global
  block. Toggling CR4.PGE flushes the WHOLE TLB, globals
  included — the big-hammer flush if ever needed. The AP
  trampoline must replay CR4.PGE.
- User-fault containment + teardown (M15, reshaped M20,
  M26): trap entry checks origin (saved CS RPL / el0_sync
  EC != 0x15) -> ufault: print ISOL OK once, then the task
  DIES via udie (user.s): sched_exit (sched_pick minus the
  sp save; old slot -> ZOMBIE), then the CPU jumps into
  the irq stub's exported resume tail (irq_resume) to run
  the picked frame. Syscall 3 (exit) jumps into the SAME
  udie — but only from the int 0x30 gate / svc path: dying
  on the amd64 syscall/sysret fast path would leave the
  CPU's GS swapped, so its dispatch has no nr 3 and falls
  through. Same lock lifetime as the tick path: slock held
  until off the dying stack. NEVER free the kstack you
  are executing on — the reaper does it later. A probe
  task (slot 3, seeded with &ticks) proves this every
  boot: smoke/prove assert ISOL OK, REAP OK, RESPAWN OK,
  EXIT OK (and SHOOT OK on amd64).
- Reaper (kernel main, after mp_check; two phases since
  M26): zwait for the ZOMBIE, flush the dead translations
  — arm64 tlbi aside1is for the slot's ASID (inside
  reap_free); amd64 tlb_shoot (M25): own CR3 reload, then
  ICR 0xc4021 at LAPIC+0x300 (fixed vector 0x21, assert,
  all-excluding-self shorthand) and a bounded IRQs-on wait
  for shoot_ack == cpu_count (the 0x21 stub reloads CR3,
  EOIs, lock-incs the ack; a target masked in its tick
  handler takes it pending at iretq). reap_free: vm_free
  walks the table tree freeing only task-owned pages
  (pstart test; leaves never freed, the shared code page
  survives), stacks go back by hand (task_ustk/kstack
  arrays), slot -> FREE under slock (IRQs off, same rule
  as con_lock), and returns the accounting verdict:
  pmm_used (pmm is single-caller: the one BSP main thread
  — init, reap, respawn; counter unlocked by that
  contract) back at the pre-task-C baseline. Callers print
  their own line: REAP OK after the probe's fault death,
  EXIT OK after the respawned uexit task (mark(2) ->
  cnt_c -> RESPAWN OK, then exit(3)) dies voluntarily —
  one boot proves the lifecycle twice, and the respawn
  recycles the pages AND the ASID/tag (the functional
  proof of the M19 flush semantics).
- Scheduler (SMP): per-task state is one saved SP; the
  tick handler saves a full frame (amd64 15
  GPRs + iretq frame, arm64 272-byte x0-x30+ELR+SPSR+
  SP_EL0 frame) and every CPU runs sched_pick over ONE
  global table: 7 slots (main, 3 user tasks, 3 AP idles),
  FREE/READY/RUNNING/ZOMBIE/WAITING states, one spinlock.
  New tasks are seeded stacks shaped exactly like that
  frame.
  Exception entry masks IRQs on that CPU only; the trap
  dump halts one CPU. A ZOMBIE is neither picked (the
  scan wants READY) nor saved (sched_exit skips the
  save); the exit scan terminates because main/A/B never
  die, so >= 1 slot is READY with any CPU count.
- SMP scheduling traps: (1) the old slot must stay LOCKED
  until the picking CPU is off its stack — mark it READY
  early and another CPU resumes the frame and pushes into
  memory the first CPU still executes on; amd64 unlocks
  in the stub after the rsp switch, the arm64 pick is
  stack-free and unlocks after mov sp. (2) arm64 64-bit
  exclusives (ldxr/stxr Xt) alignment-fault on 4-aligned
  quads — .balign 8 anything exclusives touch. (3) ltr
  marks a TSS descriptor busy: 4 CPUs need 4 descriptors
  + 4 TSSes; retarget the RUNNING CPU's RSP0. (4) only
  the BSP increments ticks. (5) a print lock may be taken
  ONLY with IRQs off (a preempted holder deadlocks
  IF-off spinners); con_lock/con_unlock per console.s.
  (6) con_puts clobbers %rbx per contract — digits for
  con_putc must wait in a preserved register. (7) GICC
  and the GICD_ISENABLER0 PPI bits are banked per CPU:
  secondaries just rerun trap_init+irq_init.
- amd64 syscall/sysret: STAR 0x10:0x08 (sysret CS/SS =
  base+16|3 / base+8|3 → 0x23/0x1b — the M9 GDT order was
  for this), LSTAR entry, SFMASK clears IF/DF so the
  swapgs-to-kernel-rsp window is interrupt-free. syscall
  keeps the user stack: KERNEL_GS_BASE points at a percpu
  slot (rsp0 updated by sched_pick next to TSS.RSP0);
  sysret needs no frame — pop r11/rcx then pop rsp itself,
  swapgs, sysretq. The demo loop does getticks via
  syscall and mark via int 0x30: USER OK proves both.
  exit(3) is gate-only: a fast-path death would abandon
  the stub with GS still swapped (swapgs restore first
  would be needed), so syscall_entry never dispatches 3.
- Shell: polled RX; `peek`/`poke`/`kill`/`spawn` take
  hex; `trap` ends the session by design. Dispatch walks
  ctab ((word, handler) pairs; word_is leaves the
  argument cursor). `kill` flips only READY/WAITING to
  ZOMBIE under slock with a bounded one-tick retry for a
  RUNNING target, then flushes (tlb_shoot / the ASID
  tlbi inside reap_free) and frees; `spawn` reuses
  mktask + uloop in the first FREE slot of 1-3. Shell =
  BSP main thread, so the pmm single-caller contract
  holds. The first spawn print spelled its digit as 'P':
  trap (6) again — con_puts clobbers %rbx.
- sleep (syscall 4, gate/svc only like exit) is LAZY:
  the handler stores ticks+n (twake) + a park-me flag
  (wantw) for cur[cpu] and returns; the task parks at
  its NEXT tick — only the tick path builds a switchable
  frame. sched_pick's save consumes wantw (-> WAITING);
  the shared pick scan promotes an expired WAITING slot
  to READY in place under slock. Termination: main, task
  A and the idles never sleep nor die, so a READY slot
  always exists. mktask clears the slot's wantw so no
  stale flag rides onto a respawned rider. sleep_check
  polls state[2]==WAITING -> PYROXENE SLEEP OK (task B
  runs mark-then-sleep(20)).
- IPC (M35, syscalls 5 send/6 recv, gate/svc only): ONE
  word + full flag per slot (mbox/mfull, cleared in
  mktask). recv canNOT block in the handler — the parked
  frame is the TICK frame (resume point = wherever the
  tick landed), so a handler can't deliver a value into
  it: recv returns the word or 0 and arms the park
  (wantw=1, twake=MAX) only when empty; user code loops
  on 0 (messages are nonzero by convention). send stores
  the word and wakes by twake[dst]=0 — the pick scan's
  expiry promotion IS the wakeup. THE RULE: both ends
  take slot_lock (IRQs already off in gate/svc), or a
  send between recv's empty-check and its twake=MAX
  write is a lost wakeup. ksend = the same locked body
  for the BSP main thread (shell `send`, ipc_check).
  ipc_check (after sleep_check; slot 3 is FREE again)
  parks a urecv task, ksends a magic it compares against
  its seed, and reaps its voluntary exit -> IPC OK; prove
  also asserts exactly ONE of three shell sends (ok,
  busy, bad slot) says SENT.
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
  >=1 MiB.
- pmm is a bitmap allocator (alloc/free, bitmap at region
  start); arm64 skips the first 2 MiB of RAM (DTB at
  base, kernel at +0x80000); amd64 rounds pstart up to
  the paging block size for the TLB global policy. It is
  single-caller by contract (only the BSP main thread:
  init, reap, respawn) — pmm_used is unlocked for the
  same reason and is the reap proof.
- IRQs: amd64 ticks from the LAPIC timer at
  100 Hz (PIT used only as the calibration one-shot; PICs
  remapped then masked except IRQ4; EOI = LAPIC+0xb0).
  All 16 IRQ gates point at a spurious sink first; gates
  are set via idt_set in trap.s (0x21 is then retargeted
  to the shootdown stub, 0x24 to the UART RX stub).
- UART RX (M36) is IRQ-fed into a 256-byte SPSC ring
  (console.s: ISR owns rxhd, con_getc owns rxtl; full
  ring DROPS; con_getc prints the one-shot RX OK on its
  first pop — the proof crosses produce AND consume).
  amd64: no IOAPIC — IRQ4 rides the 8259 into LVT LINT0
  (0x350) programmed ExtINT 0x700 on the BSP, 0x10000
  (masked) on APs; QEMU/firmware do NOT preset LINT0,
  program it explicitly. The stub EOIs the PIC (0x20 to
  port 0x20), NEVER the LAPIC (ExtINT skips its ISR).
  arm64: uart_irq is DTB-parsed ("interrupts" cell1+32,
  preset 33); gic_spi routes it to the BSP — on v3 write
  GICD_IGROUPR1 FIRST (SPIs default Group 0: the M27
  GICR_IGROUPR0 trap again, distributor edition), then
  ISENABLER1 and IROUTER[irq]=0; v2 is ISENABLER1 + the
  ITARGETSR byte. THE RULE: only INTID 30 may reach
  sched_pick — irq_body used to fall into the pick for
  EVERY non-spurious INTID; a non-tick ISR EOIs and
  resumes the same frame. rx_drain writes ICR BEFORE
  draining (a byte landing after the drain re-raises).
  QEMU's PL011 interrupts on every byte; real FIFOs
  assert RXIM only at the IFLS level, so IMSC enables
  RXIM|RTIM (timeout covers sub-trigger bytes) —
  HARDWARE.md row.
  arm64: GICv2 bases come from the DTB (gicd_base/
  gicc_base; virt: 0x08000000/0x08010000), EL1 physical
  timer is PPI 30, rearmed by
  writing cntp_tval_el0 each tick; never EOI INTID 1023.
  The vector-table IRQ slots (0x080/0x280) branch to
  irq_handler, the rest to trap_common.
- virtio (M32, modern PCI M45): amd64 speaks ONLY the
  virtio 1.0 capability transport. The scan matches
  1af4:1001 (transitional — it carries the modern caps
  too) AND 1af4:1042 (modern-only); a legacy-only device
  (disable-modern=on: no vendor caps) fails the walk and
  degrades to the diskless boot. THE TRAPS: (1) pci.s
  REWRITES BAR4 to the fixed 0xfe000000 with memory
  decode disabled across the move — OVMF parks the
  64-bit BAR at 0xc000000000, ABOVE the 64 GiB identity
  map (SeaBIOS already assigns 0xfe000000; under OVMF
  32-bit BARs sit at 0x80000000+, so the window is
  free). vm_init maps it with one LAPIC-style uncached
  global PDE (GiB-3 pool PD entry 496); the window must
  never cover 0xf0000000, prove's neg-amd64 #PF address
  (PD entry 384). (2) The capability walk is bounded
  (48), takes vendor caps (id 0x09) with cfg_type 1/2/4
  in BAR 4 only, FIRST of a type wins (transitional
  lists carry MSI-X and duplicates). (3) le64 device
  fields (queue desc/driver/device, blk capacity) are
  accessed as TWO le32 halves — a single 64-bit access
  works on QEMU and is out of spec. (4) DRIVER_OK is
  status 0x0f: a plain 7 drops FEATURES_OK. (5) notify =
  le16 queue index stored to blk_ntf + queue_notify_off
  * blk_mul; the UC mapping orders it after the WB ring
  writes (the old OUT-serialises argument is gone). The
  proof line is "PYROXENE BLK m=" — the marker asserts
  WHICH transport ran (GIC r=/c= precedent). arm64 (M32,
  mmio v2 M46) probes every "virtio,mmio" DTB node (most
  are empty: DeviceID 0) for Version 2 + DeviceID 2
  inside fdt_early — MMIO reads are safe there (MMU off;
  GiB 0 is device once it is on). THE TRAPS: (1) QEMU
  virt's mmio is Version 1 by DEFAULT — every attach
  string carries `-global virtio-mmio.force-legacy=
  false`, in FOUR copies (Makefile VBLK_arm64, smoke
  VBLK_A64, prove V_A64, prove PQ_ARM — grep
  virtio-blk-device before touching any); a v1 device
  (flagless hand boot) is rejected by the probe and the
  boot degrades to diskless — prove's arm64-v1 negative
  counts exactly that. (2) v2 queue setup: features/
  status dance identical to amd64 (Sel before every
  feature access, FEATURES_OK readback, DRIVER_OK =
  0x0f); GuestPageSize/QueueAlign/QueuePFN are GONE —
  desc/driver/device as explicit lo/hi pairs (0x80/0x90/
  0xa0), QueueNum and the addresses BEFORE QueueReady
  (0x44) = 1. (3) v2 registers are LE by spec where v1
  was guest-endian — a no-op for us, comment only.
  virtio_blk/blk_cmn of 0 = no disk, blk_init silently
  skips (ELF debug boots). The fs.img data disk
  (reproducible ustar, Makefile) is attached to EVERY
  QEMU invocation (run targets, smoke, prove); it
  carries no 0x55AA so SeaBIOS/OVMF fall through to the
  real boot disk.
- virtio queue (M33, writes M41): ONE legacy split
  virtqueue, polled, single caller (BSP main thread), one
  request in flight; blk_read/blk_write -> the same
  3-desc chain (hdr/data/status) through blk_buf, bounded
  used.idx poll (~3 s of ticks), returns the status byte
  (reads AND writes past capacity give IOERR — prove's
  negative tests). A write is the read chain with header
  type 1 (T_OUT) and d1's WRITE flag DROPPED (flags NEXT
  only: the device READS the data of a write); d2 keeps
  WRITE. arm64 needs no new cache maintenance — the
  pre-notify civac of blk_buf already publishes write
  data for device DMA (real-DMA caveat unchanged,
  HARDWARE.md). blk_cap (.data) holds the capacity;
  wblk_check roundtrips a pattern through the LAST sector
  (scratch, outside the archive) -> WBLK OK every boot.
  bfill/bcmp (blk.s) fill/compare blk_buf against a
  pattern qword — shared with shell `write`. The ring
  lives in .bss (12 KiB, sized for queue 256; the modern
  PCI transport CAN shrink the device's size, and blk_q
  clamps to 256) — remember .bss is not zeroed at load:
  avail/used idx are zeroed by blk_q before DRIVER_OK.
  amd64 needs no barriers (TSO + the UC-mapped notify
  store); arm64 blk_cl dc-civac's every ring/buffer
  line around each request AND inside the used.idx poll
  loop — coherent on QEMU TCG, required for real DMA.
- Makefile trap: an inline comment after a variable value
  embeds trailing whitespace in the value — keep comments on
  their own line.
- Data-disk hygiene (M41): the guest can WRITE, so NO
  QEMU consumer may boot build/<arch>/fs.img read-write —
  the fs.img rule depends only on fs/* + UPROGS and would
  never rebuild a dirtied image, and prove's static tar
  checks read it. Every attach carries snapshot=on
  (Makefile run targets, smoke, prove) EXCEPT prove's
  persist group, which boots an explicit per-run copy
  (overlays discard and are host-unreadable). fs.img is
  truncated to 61440 B = 120 sectors = exactly 6 tar
  records — keep any resize record-aligned. Scratch
  budget: shell-write tests use sector 0x70, wblk_check
  the last sector; fs_new (M42) reserves it.
- User mode: amd64 runs a kernel GDT (user.s; per-CPU
  TSSes with rsp0, installed BEFORE trap_init — the
  gates use selector 0x08 of the new GDT, nothing depends
  on the boot GDT anymore, which the UEFI path requires).
  Syscall gate is int 0x30 (int 0x80 would need a
  129-entry IDT; ours is 64, zeroed in trap_init since
  gates 48-63 are otherwise never written). The gate's
  DPL3 is patched into the type word after idt_set.
  Per-task kernel stacks: the switch path retargets
  TSS.RSP0 (+ percpu rsp0 for syscall);
  arm64 keeps SP_EL1 per task naturally and SP_EL0 lives
  in the frame at offset 264.
- VMSAv8 rule: a block writable at EL0 is never executable
  at EL1 (M9's shared EL0-RWX window died in M15 — see
  the isolation bullet;
  user code pages are now EL0-RO+exec in per-task L3s).
  Kernel memory is unreachable from EL0 on all arches.
- amd64 LAPIC: 0xfee00000 is NOT covered by the RAM
  identity map — it has its own PDE, PCD|PWT (MMIO must not
  be WB-cached), kernel-only. SVR spurious vector reuses
  the 0x2f sink gate. Timer calibrated against a polled
  one-shot PIT; both PICs remapped then fully masked.
- GICv3 (M27): the DTB picks v2 or v3 at runtime
  ("arm,gic-v3": reg = GICD base, then GICR base at +16).
  THE TRAP: GICv3 SGIs/PPIs default to Group 0, which
  ICC_IGRPEN1/ICC_IAR1 never see — write -1 to
  GICR_IGROUPR0 (SGI frame +0x80) BEFORE the enables or
  the boot hangs tickless. Redistributor frames are
  0x20000 apart per CPU (SGI page at +0x10000); wake the
  core via GICR_WAKER (+0x14): clear ProcessorSleep bit1,
  wait ChildrenAsleep bit2 clear. GICD_CTLR = 0x12
  (ARE|EnableGrp1, single security state). ICC sysregs
  need explicit S3 encodings under clang 18 (no GIC arch
  feature): SRE S3_0_C12_C12_5, PMR S3_0_C4_C6_0,
  IGRPEN1 S3_0_C12_C12_7, IAR1 S3_0_C12_C12_0, EOIR1
  S3_0_C12_C12_1. The proof line names the path (" r="
  v3 / " c=" v2) so assertions prove WHICH ran.
- CPU discovery (M28): amd64 walks the ACPI MADT — the
  UEFI loader stores the RSDP (config-table ACPI 2.0
  GUID) in a hand-off slot at 0x5ff0 that the BIOS boot
  sector zeroes; the BIOS path scans the EBDA (word at
  0x40e << 4, first KiB) then 0xe0000-0xfffff in 16-byte
  steps for "RSD PTR " + v1 checksum. XSDT (rev>=2,
  8-byte entries) else RSDT (4-byte) -> "APIC" -> type-0
  entries from +44 with enabled bit0, APIC id at +3.
  arm64 walks every DTB node with device_type = "cpu"
  (robust match; /cpus #address-cells varies) and infers
  the reg (MPIDR) width from the property LENGTH (u32 vs
  u64). Both cap at 8 recorded ids and wake at most 3
  secondaries (3 idle slots); "PYROXENE CPUS <n>" is
  asserted per -smp count. Discovery lesson: the XSDT
  lives in an ACPI-reclaim hole BETWEEN usable E820
  regions, so vm_init must map to ram_end (the highest
  usable end), not to the largest region's end — at
  some RAM sizes the old map faulted exactly there.
- arm64 PL011 base and UARTCLK come from the DTB (M23:
  fdt.s fills uart_base/uart_clk before con_init; QEMU
  virt defaults preset in .data keep DTB-less ELF debug
  boots alive) and con_init computes the 115200 divisor
  from the clock (13/1 reproduced at 24 MHz).
  Register split inside console.s: con_puts cursor x10,
  con_puthex x11-x14, UART scratch x15 — a putc draft that
  polled FR into w10 silently ate every string's tail while
  puthex survived; document per-routine registers.
- SMP: amd64 trampoline is linked standalone at 0x7000 and
  .incbin'd into smp.s (no PIC games); mailbox 0x6f00 holds
  CR3/stack/entry; APs woken one at a time (single stack
  slot), delays ride the tick. arm64 PSCI CPU_ON uses the
  conduit the DTB names (psci_smc: smc #0 or hvc #0; QEMU
  virt, no EL3, says hvc); context-id carries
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
- ustar fs (M34, create M42, fs.s per arch): sequential
  header walk over blk_read into blk_buf — no index,
  re-walked per command (the disk is tiny); the walk
  stops on the zero block, a read error or the device's
  IOERR past capacity, so corrupt images terminate.
  ls/cat/put/fs_check are BSP main thread only (the blk
  single-caller contract); fs_put translates LF -> CRLF
  for the serial console. fs_check cats boot.txt whose
  CONTENT is the "PYROXENE FS OK" proof line — editing
  fs/boot.txt breaks smoke by design. NAME TRAP: fs_put
  is that cat PRINTER; the file CREATOR is fs_new
  (name, content, len <= 512 -> 0/1): fs_end walks to
  the append slot (re-reading to split true end / IO
  error / corrupt magic — never append to corruption),
  fs_mkhdr+fs_sum build a header with a REAL checksum
  ("%06o\0 " over a spaces-filled field — host tar
  VERIFIES it, exit 2 on mismatch, proven by flip-a-byte;
  our fs_hdr never checks it), then header, content
  sector, two zero end blocks are staged in blk_buf
  strictly AFTER the walk's last read — fs_new content
  must NOT alias blk_buf. Appends are duplicate-blind
  (fs_find sees the oldest); only put_check dedupes
  (skip-if-exists = idempotent on persisted images).
  fs_new rejects when slot+4 would reach blk_cap-1 (the
  wblk scratch). put_check creates note.txt whose
  CONTENT is the PUT OK line and cats it every boot.
  aarch64 trap: str/strh scaled immediates can't encode
  offsets 257/263 — go through an add-register.
- GAS trap: on aarch64 an extended-register ALU operand
  must name the W register: `add x0, x0, w11, uxtw`
  (x11 there is rejected).
- GAS trap: on aarch64 a label named like a register is
  shadowed BY the register — `bl d2` reads as the SIMD
  register d2 ("expected label or encodable integer pc
  offset"). Don't name functions b0-b31/h/s/d/q/v/w/x +
  number. Also: mov wide immediates are 16-bit
  (shiftable); 86400 and friends need `ldr =const`.
- Exec (M38, reshaped M40): fs_load (fs.s) loads one
  file from the ustar disk into up to 4 fresh pmm pages
  (plist; zero each FIRST — pmm pages are not zeroed;
  ustar pads data blocks, so whole-sector copies are
  safe; dst = plist[s/8] + (s%8)*512) and arm64 runs
  ucache (user.s: dc cvau + ic iallu + isb, factored
  from user_load) on every page before EL0 runs it.
  Programs link at UBASE = 0x4000000000 (uprog.ld
  --defsym; per-arch sources objcopy'd flat, tarred into
  fs.img from build/<arch>/) and their pages map
  CONSECUTIVELY there from non-contiguous frames —
  UBASE is unmapped in kernel tables on both arches
  (amd64 PDPT index 256, above the 64 GiB identity cap;
  arm64 L1 index 256 in the 39-bit T0SZ=25 space), so no
  global entry can shadow it (the M19 rule holds free).
  vm_umapv(root, va, pa, flags) is the general mapper
  (vm_umap = the va==pa shim); above the identity map
  the walk meets NON-PRESENT intermediate entries —
  vm_tnew hangs a fresh zeroed table (amd64 vm_priv/
  vm_split and the arm64 vm_lvl type test all handle
  invalid-vs-block-vs-table now; a 0 entry must never be
  "copied" or "split"). mktask carries code in %r12/x23
  + count %r15/x24 (0 = blob page at its PA); mkrec logs
  them in task_ucode (4 quads/slot) + task_ucnt. THE
  RULE: vm_free never frees 4 KiB leaves, so reap_free
  frees the slot's ucnt pages by hand (blob = ucnt 0 —
  the shared page survives; a leak breaks the accounting
  verdict). Stacks stay PA-mapped; blob tasks stay on
  the PA-mapped shared page. exec_check (after
  ipc_check, slot 3) proves the loaded code RAN by the
  cnt_c mark, then reaps -> EXEC OK, via prun ×3:
  probe.bin (verdict), hello.bin (putc output), big.bin
  (two pages: it prints from page 2). fat.bin (17 KiB
  filler) is the oversize negative: run answers ?.
- putc (M39, syscall 7, gate/svc only like 3-6): one
  char under con_lock — legal ONLY because gate/svc
  entry runs IRQs-off (the con_lock rule); the amd64
  fast path also runs on the USER stack, so nothing
  console-shaped may ever ride it. amd64 sys_entry hit
  the 40-line limit: the 4-7 chain lives in sys_slow
  (handlers ret into the frame pops; udie stays in
  sys_entry). The char waits in a PRESERVED reg across
  con_lock (con_* clobber %rbx / x9-x15 — trap (6)
  strikes wherever characters meet con_*). hello.bin
  prints its own "PYROXENE HELLO OK" line via putc:
  smoke asserts it on every boot (exec_check), prove
  also drives shell `run hello.bin` (>= 2 in the log)
  and `run nosuch` -> ?. Shell run: zsweep reaps
  finished riders first (a ZOMBIE pins its slot), the
  FREE slot is found BEFORE fs_load (load-first would
  leak the page), spawn_go = the shared mktask/READY/
  SPAWNED tail for spawn and run.
- Wall clock (M37, rtc.s per arch): amd64 CMOS 0x70/0x71
  — index bit 7 is the NMI gate (keep clear), wait out
  UIP (status A bit7), read twice until stable, BCD
  unless status B bit2 (QEMU: BCD, 24h, and it DOES
  maintain the 0x32 century register). arm64 PL031
  (rtc_base DTB-discovered, "arm,pl031"; RTC_DR = epoch
  seconds) + the era-of-400-years civil-from-days split.
  rtc_check (kernel, after fs_check — still single-CPU,
  no con_lock needed) prints "PYROXENE DATE
  YYYY-MM-DD HH:MM:SS"; shell `date` is the same
  routine. prove's time_checks pins -rtc base (both
  mc146818 and PL031 honor it, verified) and asserts the
  exact date; the minute field has :0x slack for boot
  seconds.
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
  the guest's own output (prove.sh poke/peek). Bash trap:
  a C-style // comment in a shell function is a silent
  landmine — use #.
- UEFI memory maps are heavily fragmented (120+ OVMF
  descriptors at 6 GiB): a raw-copy E820 translation with
  an entry cap silently drops the HIGH descriptors (sorted
  last) and >4 GiB RAM vanishes. e820_fill merges adjacent
  same-type regions (16 entries) and caps at 256 (buffer
  0x4008-0x5808, below the 0x6f00 SMP mailbox).
- FDT traps (fdt.s, the generic walker; mem.s keeps its
  single-purpose memory walk): every field is big-endian
  (rev after load); "compatible" is a NUL-separated string
  LIST — match any entry exactly, never strcmp the whole
  value; reg cell sizes come from #address-cells/
  #size-cells (virt: 2/2, so u64 pairs); the UART clock
  rides a phandle ("clocks" u32 -> that node's
  "clock-frequency"). DTB-discovered bases live in .data
  with QEMU virt defaults preset: secondaries read them
  after their MMU replay (cacheable, safe) and failures
  fall back to a bootable configuration.
- A new proof line can break an existing feeder: the DTB
  GIC line's bare " c=" field matched prove's 'c=' grep
  before the PMM line it wanted — anchor feeder greps to
  the full line ("PYROXENE PMM"). The same failure exposed
  two harness holes: a checker that prints PASS even after
  a failed assertion (compare the fail counter before and
  after), and a gate command that pipes prove through grep
  and so masks its exit code. M44 closed two more: nothing
  enforced the amd64 budgets — os.img's `truncate -s`
  silently CUTS a kernel.bin past 16384 (the 32-sector
  BIOS read area) and no check pinned _end below the
  0x80000 EBDA line; prove's static group now asserts
  both (and static_checks itself got the fail-counter
  guard it preached). "Prove the prover": a new bound is
  trusted only after it has been tightened to FAIL once.
