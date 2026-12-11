# BOOTSTRAP — Pyroxene

## 1. Current Goal & Next 3 Steps

Goal: a bare-metal assembly OS booting on amd64 and arm64
(32-bit x86 dropped in M22), developed against QEMU, later
real hardware via IP-KVM.

Modern-virtio track COMPLETE (approved and landed
2026-12-11): M44 harness budget guards, M45 amd64 modern
virtio-PCI (capability transport, fixed BAR4 rewrite),
M46 arm64 virtio-mmio v2 (force-legacy=false in every
attach string, v1 rejection as a counted negative). Both
arches now speak only virtio 1.0. Next milestones to be
decided in Plan Mode from the pool in
`~/.claude/plans/pyroxene.md`: real-hardware disk driver
(AHCI/NVMe/SD), IOAPIC; amd64 PCID and board bring-up
wait on hardware; grow `make prove` with every feature.

## 2. State of Play

Scaffold landed and smoke-tested (2026-12-07):

- Milestone 46 (2026-12-11): arm64 speaks modern virtio.
  fdt.s's vio_node accepts mmio Version 2 ONLY (QEMU
  virt needs -global virtio-mmio.force-legacy=false,
  carried INSIDE all four virtio-blk-device attach
  strings: Makefile VBLK_arm64, smoke VBLK_A64, prove
  V_A64, prove PQ_ARM); a v1 device is rejected and the
  boot degrades to the diskless path — prove's arm64-v1
  negative boots a flagless device and asserts zero BLK
  lines with the shell still up. blk.s: blk_feat
  (VERSION_1 required+acked, FEATURES_OK readback —
  same dance as amd64), GuestPageSize/QueueAlign/
  QueuePFN deleted, blk_qa programs desc/driver/device
  as explicit lo/hi pairs plus vq_clen/vq_idx, QueueNum
  and addresses BEFORE QueueReady=1, DRIVER_OK 0x0f.
  v2 registers are LE by spec (v1 was guest-endian) —
  zero code impact on an LE kernel. The capacity line
  is "PYROXENE BLK m=" on both arches; the legacy
  helpers died (one format, no stale assertions). PASS
  34 -> 35.
- Milestone 45 (2026-12-11): amd64 speaks modern virtio.
  pci.s scans for 1af4:1001 OR 1af4:1042, REWRITES BAR4
  to the fixed 0xfe000000 with memory decode disabled
  across the move (OVMF parks the 64-bit BAR at
  0xc000000000, above the identity map; SeaBIOS already
  uses 0xfe000000), then walks the capability list
  (vendor id 0x09, bounded, BAR 4 only, first-of-type
  wins) into blk_cmn/blk_ntf/blk_dev + blk_mul. vm_init
  maps the window with a second LAPIC-style uncached
  global PDE (GiB-3 PD entry 496; never covering
  0xf0000000, the neg-amd64 #PF address). blk.s drives
  the common cfg: VERSION_1 required and acked
  (blk_feat, FEATURES_OK readback), queue addresses as
  three le64s written in le32 halves over the SAME
  contiguous ring, queue_enable, status 0x0f; notify is
  a le16 store to blk_ntf + queue_notify_off * blk_mul
  (UC-ordered). Every I/O-port access in blk.s died;
  blk_io became blk_cmn (fs.s sentinel included). Proof:
  "PYROXENE BLK m=" on every amd64 boot; prove adds
  modern-only (disable-legacy=on) boots under BOTH
  firmwares — PASS 32 -> 34. kernel.bin 13376 -> 13840
  of 16384 (the M44 guard watching).
- Milestone 44 (2026-12-11): the harness guards the
  budgets. prove's static group asserts kernel.bin <=
  16384 (os.img's `truncate -s 16896` silently CUTS an
  oversize kernel — the 32-sector BIOS read area was
  enforced by nothing) and amd64 _end < 0x80000 (the
  EBDA line, previously a comment); static_checks also
  gained the fail-counter PASS guard the other checkers
  already had. Each bound was tightened to FAIL once
  before being trusted ("prove the prover"). No kernel
  bytes changed; PASS stays 32. Landed first so the
  modern-virtio growth milestones land against live
  guards.
- Milestone 43 (2026-12-11): persistence across boots —
  pure harness, zero kernel bytes (that was the point:
  M41/M42 already made the bytes durable; M43 asserts
  it). prove's persist group became two boots per arch
  on ONE explicit image copy: boot 1 runs `put` (the
  bare-name ?) and `put keep.txt` (SAVED OK awaited in
  the live log, the feed_tasks pattern), host tar then
  lists note.txt AND keep.txt and byte-compares both;
  boot 2 runs nothing but `cat keep.txt` — its NOTE OK
  line can only come from boot 1's bytes surviving the
  QEMU exit and a fresh boot's independent walk. PASS
  30 -> 32 (persist2-amd64/arm64).
- Milestone 42 (2026-12-11): files created on the disk.
  fs_new (fs.s; NOT fs_put — that is the cat printer)
  appends name/content(<= 512 B) to the archive: fs_end
  walks to the append slot and refuses IO errors and
  corrupt magic; fs_mkhdr + fs_oct + fs_sum build a
  POSIX header with a real checksum ("%06o\0 " over a
  spaces-filled field); header, content sector and two
  zero end blocks are staged in blk_buf strictly after
  the walk's last read (content must not alias blk_buf);
  slot+4 must stay below blk_cap-1 (the wblk scratch).
  put_check (every boot, after fs_check) creates
  note.txt whose CONTENT is "PYROXENE PUT OK" and cats
  it back through the device — skip-if-exists keeps
  persisted images stable. Shell `put <name>` appends a
  fixed "PYROXENE NOTE OK" line (SAVED OK / ? for no
  name). prove grew the persist group (PASS 28 -> 30):
  boots an explicit COPY (no snapshot), bare `put` must
  be the log's only ?, and host GNU tar — which verifies
  checksums, proven by a flip-a-byte experiment — lists
  the mutated image and byte-compares note.txt. aarch64
  trap hit: scaled str/strh immediates cannot encode
  offsets 257/263 (magic/version) — add-register first.
- Milestone 41 (2026-12-11): virtio-blk writes. A write
  is the read chain with header type T_OUT (1) and d1's
  WRITE flag dropped (the device READS write data);
  blk_desc takes the type, blk_read/blk_write are shims
  onto blk_rw; blk_cap (.data) records the capacity.
  wblk_check roundtrips a pattern (bfill/bcmp) through
  the LAST sector -> WBLK OK on all four boots; shell
  `write <s> <v>` is the same roundtrip (WRITE OK;
  past-capacity -> DISK ERR, the second counted negative
  in prove's props). Artifact hygiene: every test/run
  attach gained snapshot=on (verified on raw drives,
  QEMU 8.2) so guest writes never dirty
  build/<arch>/fs.img, which the Makefile would never
  rebuild; fs.img truncated to 61440 B (120 sectors = 6
  tar records) for M42 headroom — BLK assertions derive
  from file size and adjusted themselves. arm64 needed
  no new cache maintenance (the pre-notify civac of
  blk_buf publishes write data for DMA).
- Milestone 40 (2026-12-10): fixed user VA + multi-page
  programs. UBASE = 0x4000000000, unmapped in kernel
  tables on both arches (amd64 PDPT idx 256 above the
  64 GiB identity cap; arm64 L1 idx 256 in the 39-bit
  T0SZ=25 space) — the M19 global-TLB rule holds with no
  new mechanism. vm_umap became the va==pa shim of
  vm_umapv(root, va, pa, flags); above the identity map
  the walk meets non-present intermediate entries, which
  hang fresh zeroed tables (vm_tnew; amd64 vm_priv/
  vm_split grew present tests, the arm64 per-level
  dispatch is vm_lvl: invalid/block/table). fs_load
  loads up to 4 non-contiguous pmm pages (plist) mapped
  consecutively at UBASE; mktask takes list+count
  (%r12+%r15 / x23+x24, count 0 = blob page at its PA;
  mkrec logs task_ucode 4-quads + task_ucnt); reap_free
  frees ucnt pages. Stacks stay PA-mapped; blob tasks
  stay on the shared PA page. big.bin (2 pages, entry
  jump over a page of padding) prints BIG OK from page
  2 — the multi-page proof on all four boots; fat.bin
  (17 KiB filler) is the oversize negative (run -> ?).
  prove drives run big.bin (BIG OK >= 2) and run
  fat.bin; the static check wants both in the archives.
- Milestone 39 (2026-12-10): programs from disk speak.
  Syscall 7 = putc (char %rdi/x0 -> 0), gate/svc only
  like 3-6: gate entry runs IRQs-off, the one condition
  con_lock allows; the amd64 fast path also runs on the
  user stack. amd64 sys_entry split at the 40-line rule
  (sys_slow dispatches 4-7; handlers ret into the frame
  pops). hello.bin (per-arch, PC-relative, 55/56 B)
  prints "PYROXENE HELLO OK" via putc and exits —
  exec_check runs probe.bin then hello.bin through one
  prun helper (load/spawn/swait/reap -> verdict), so
  HELLO OK is a smoke line on all four boots and EXEC OK
  now covers both reaps. Shell `run <file>`: zsweep
  reaps finished ZOMBIE riders (run is repeatable), the
  FREE slot is found before fs_load (no leak on a full
  table), spawn_go is the shared mktask/READY/SPAWNED
  tail for spawn and run; missing files answer ?. prove
  drives run hello.bin (HELLO OK >= 2 per log) and run
  nosuch; the static check wants hello.bin in both
  archives.
- Milestone 38 (2026-12-10): programs from disk, part 1.
  fs_find (the name walk factored out of cmd_cat) +
  fs_load (fs.s): one file into one fresh pmm page —
  zeroed first (pmm pages are not zeroed), whole-sector
  copies out of blk_buf (ustar zero-pads data blocks),
  arm64 ucache (dc cvau + ic iallu + isb, factored from
  user_load) before EL0 ever runs it. vm_task takes the
  code page as an argument (%rsi/x1), mktask carries it
  (%r12/x23) into new task_ucode; reap_free frees a
  private page iff != ucode (vm_free never frees leaves
  — that identity test is what keeps the shared blob
  page alive). probe.s per arch: PC-relative (user
  VA == PA; uprog.ld at --defsym UBASE=0), mark(2) +
  exit(3), objcopy'd flat and tarred into fs.img from
  build/<arch>/ (tar takes a second -C). exec_check:
  snapshot cnt_c, load, run in slot 3, swait ZOMBIE,
  require cnt_c grew (ran, not merely died), reap with
  the accounting verdict -> "PYROXENE EXEC OK" on every
  boot; prove's static check wants probe.bin in both
  archives and ls lists it.
- Milestone 37 (2026-12-10): wall-clock time (rtc.s per
  arch, shell `date` = boot rtc_check, one "PYROXENE
  DATE YYYY-MM-DD HH:MM:SS" line over a preset
  template). amd64: MC146818 CMOS at 0x70/0x71 — index
  bit 7 is the NMI gate, UIP waited out, read twice
  until stable, BCD->binary unless status B bit 2; QEMU
  maintains the 0x32 century register. arm64: PL031
  epoch seconds (rtc_base DTB-discovered via fdt_rtc,
  virt default preset) + the era-of-400-years
  civil-from-days conversion (all unsigned). Traps
  found: aarch64 labels named like registers are
  shadowed by them (`bl d2` reads the SIMD register —
  "expected label"), and mov wide immediates are 16-bit
  (86400/146097/719468 need ldr =const). prove
  time_checks pins -rtc base=2001-02-03T04:05:06 (both
  RTC models honor it) and asserts the exact civil date
  twice per log (boot + shell).
- Milestone 36 (2026-12-10): interrupt-driven UART RX.
  256-byte SPSC ring in console.s (ISR owns rxhd,
  con_getc owns rxtl; full ring drops; one-shot
  "PYROXENE RX OK" printed by the consumer's first pop,
  so the proof crosses produce AND consume). amd64: no
  IOAPIC — IRQ4 unmasked on the otherwise-masked 8259,
  LVT LINT0 programmed ExtINT 0x700 on the BSP (0x10000
  masked on APs: one producer by construction; neither
  QEMU nor firmware presets LINT0), gate 0x24 rx_stub
  drains LSR/RBR into the ring and EOIs the PIC only
  (ExtINT never touches the LAPIC ISR); MCR 0x0b for
  real OUT2-gated boards, FCR 1-byte trigger, IER 0x01.
  arm64: uart_irq DTB-parsed ("interrupts" cell1+32,
  preset 33); gic_spi routes it to the BSP — v3 needs
  GICD_IGROUPR1 FIRST (the M27 group-0 trap,
  distributor edition) then ISENABLER1 + IROUTER=0, v2
  ISENABLER1 + ITARGETSR byte; IMSC RXIM|RTIM (QEMU
  interrupts per byte, real FIFOs need the timeout —
  HARDWARE.md). irq_body FIX: only INTID 30 reaches
  sched_pick (it used to fall into the pick for every
  non-spurious INTID); UART/unknown INTIDs EOI (gic_eoi
  helper) and resume the same frame; rx_drain writes
  ICR before draining. con_getc sleeps on sti;hlt / wfi
  between polls. prove: a 40-byte single-write burst
  must echo whole and answer "?".
- Milestone 35 (2026-12-10): IPC — syscalls 5 send(dst,
  val; second arg %rsi/x1) and 6 recv, gate/svc only.
  One word + full flag per slot (mbox/mfull in sched.s,
  cleared in mktask). recv is try-and-park: the parked
  frame is the TICK frame, so a handler cannot deliver a
  return value into it — recv returns the word or 0 and
  arms wantw=1/twake=MAX only when empty; user code
  loops (messages nonzero by convention). send stores
  the word and wakes by twake[dst]=0: the pick scan's
  expiry promotion IS the wakeup. Both ends under
  slot_lock or a send between recv's empty-check and the
  twake=MAX write is a LOST WAKEUP. ksend = same locked
  body for the BSP main thread; shell `send <slot> <v>`
  (SENT, or "?" for bad/dead/busy). zwait generalised to
  swait(state). ipc_check: urecv task in slot 3 parks,
  ksend delivers 0xcafe, blob compares against its seed
  and exits, reap balances -> IPC OK (a third lifecycle
  pass). prove: exactly ONE of three sends (ok, busy,
  bad slot) may say SENT.
- Milestone 34 (2026-12-10): ustar read-only filesystem
  (fs.s per arch) over blk_read: sequential header walk
  (name asciz at 0, octal size at 124, "ustar" at 257,
  data in following 512-blocks, zero block ends), no
  index — ls/cat re-walk from sector 0, bounded by the
  zero block / read error / IOERR. Shell: ls (name + hex
  size), cat <name> (LF -> CRLF via fs_put; missing name
  answers "?"). fs_check cats boot.txt at boot and the
  file's CONTENT is the "PYROXENE FS OK" proof line
  (walk, match, size, data in one assertion). prove
  drives ls (both names with exact sizes), the
  hello.txt cat roundtrip and the missing-name negative
  on both arches. Trap recorded: aarch64
  extended-register ALU operands name the W register
  (add x0, x0, w11, uxtw).
- Milestone 33 (2026-12-10): virtio-blk reads. One legacy
  split virtqueue per arch in .bss (12 KiB, sized for the
  queue-256 QEMU default — legacy PCI cannot shrink a
  queue, only mmio QueueNum can; .bss is contiguous and
  identity-mapped for the PFN, and its avail/used idx are
  zeroed explicitly since .bss is not zeroed at load).
  blk_read posts the 3-descriptor chain (header / 512 B
  blk_buf / status) and polls used.idx tick-bounded;
  polled + single-caller (BSP main) + one request in
  flight = no locks, no IRQ plumbing. arm64 blk_cl
  (dc civac + dsb) cleans/invalidates every ring and
  buffer line around each request and inside the poll
  loop — QEMU TCG is coherent, real DMA is not
  (HARDWARE.md audit row). blk_check proves sector 0
  parses as the ustar header -> PYROXENE DISK OK in BASE;
  the shell grew read <hexsector> (first qword, or
  PYROXENE DISK ERR), and prove drives it in range
  (asserting boot.txt's name bytes read back LE:
  7478742e746f6f62) and past capacity (the device must
  return IOERR, not hang) — 26 PASS lines.
- Milestone 32 (2026-12-10): virtio-blk discovery. A
  reproducible ustar data disk (fs/ tarred with fixed
  owner/mtime) attached to every QEMU invocation; amd64
  pci.s scans bus 0 for the TRANSITIONAL device —
  1af4:1001, not 0x1000 (that is net: legacy IDs are
  0x1000 + virtio-ID - 1) — enables I/O + bus mastering
  and keeps BAR0's port base; arm64 probes every
  "virtio,mmio" DTB node in fdt_early (empty transports
  answer DeviceID 0) for DeviceID 2. Both reset the
  device, set ACKNOWLEDGE|DRIVER, accept no features and
  print "PYROXENE BLK <sectors>", asserted with the
  image's exact size on all four smoke boots and the
  prove matrix (plus a static tar-parses proof).
- Milestones 27-31 (2026-12-09): GICv3 system-register CPU
  interface — the DTB picks v2/v3 at runtime ("arm,gic-v3"
  reg = GICD + GICR at +16; per-CPU redistributor frames
  0x20000 apart, SGI page +0x10000), GICR_WAKER handshake,
  and the hard-won trap: SGIs/PPIs default to Group 0,
  invisible to IGRPEN1/IAR1 — GICR_IGROUPR0 = -1 before
  the enables or the boot hangs tickless; ICC sysregs via
  explicit S3 encodings; the GIC proof line names the path
  (" r=" v3 / " c=" v2) and prove boots gic-version=3.
  CPU discovery — amd64 ACPI MADT (UEFI passes the RSDP in
  a 0x5ff0 hand-off slot the BIOS sector zeroes; BIOS path
  scans EBDA + 0xe0000; XSDT high-RAM lesson: vm_init now
  maps to ram_end, the highest usable end, because ACPI
  reclaim holes sit BETWEEN usable regions) and arm64 DTB
  /cpus (device_type = "cpu", reg width from property
  length); both wake the discovered list, cap 3
  secondaries, assert PYROXENE CPUS <n> at -smp 1/2/4.
  sleep syscall (nr 4, gate/svc only like exit) — LAZY:
  the handler stores twake/wantw and the task parks at its
  next tick as WAITING(4); the pick scan promotes expired
  sleepers in place under slock; task B marks then
  sleep(20)s, sleep_check asserts PYROXENE SLEEP OK in
  BASE. Shell task control — ctab (word, handler) dispatch
  replaced the if-chain; ps (slot states + counters), kill
  <slot> (READY/WAITING -> ZOMBIE under slock, bounded
  one-tick retry, then the slot-indexed reap_free, which
  took the slot argument this milestone), spawn <sel>
  (mktask + uloop into the first FREE 1-3 slot); prove
  drives kill 1 -> KILLED 1, spawn 0 -> SPAWNED 1, 24
  checks. Design decisions now live in docs/DECISIONS.md
  and the session handoff prompt in docs/HANDOFF.md, both
  kept current by standing order.
- Milestones 22-26 (2026-12-08): dropped 32-bit x86 —
  nothing modern is 32-bit-only, no 32-bit UEFI path, and
  it tripled per-milestone work; two targets, four boots.
  arm64 DTB discovery (new generic walker `fdt.s`: node by
  compatible — a NUL-separated LIST, match any entry —
  property by name, node by phandle): PL011 base and
  UARTCLK (con_init computes the divisor; the REQUIRED
  pre-hardware change), GICv2 GICD/GICC bases (irq.s
  loads .data vars the secondaries reread safely), PSCI
  conduit (smp_init branches hvc/smc on the DTB's
  "method"); defaults preset in .data keep DTB-less ELF
  debug boots alive; smoke/prove assert the exact virt
  values. amd64 TLB shootdown IPI (vector 0x21, ICR
  0xc4021 all-excluding-self; shoot_ack counted to
  cpu_count, bounded IRQs-on wait) replaces the reaper's
  2-tick window: PYROXENE SHOOT OK. Exit syscall (nr 3,
  gate/svc only — dying on the syscall/sysret fast path
  would leave GS swapped): shares ufault's dying tail
  (udie); the respawned task now runs uexit (mark(2),
  then exit(3)), so one boot proves the lifecycle twice —
  fault death, reap, respawn, voluntary death, reap:
  PYROXENE EXIT OK on the second accounting roundtrip.
  Harness lessons: the GIC proof line's " c=" broke the
  prove feeder's bare 'c=' grep (now anchored on
  "PYROXENE PMM"); vprops printed PASS after a failed
  check (now compares the fail counter); piping prove
  through grep masked its exit code in the gate command.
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
  triples x86_64/aarch64-unknown-none-elf)
- ld.lld 18.1.3 — all kernel links
- llvm-objcopy 18 — ELF → flat binary for BIOS path
- qemu-system-{x86_64,aarch64} 8.2.2 — test targets
- ovmf / qemu-efi-aarch64 2024.02 — UEFI firmware
  (/usr/share/OVMF/OVMF_CODE_4M.fd + VARS,
  /usr/share/qemu-efi-aarch64/QEMU_EFI.fd)
- GNU make, bash, coreutils (truncate, mktemp, od, expand)

## 4. Golden Code Blocks

- amd64 mode climb: `arch/amd64/boot.s` (pm32/lm64) —
  verified 16→32→64 transition with minimal page tables.
- COM1 init + putc/puts/puthex: `arch/amd64/console.s`
  — real-hardware-safe UART bring-up.
- ISR stub macro + runtime IDT fill (idt_set):
  `arch/amd64/trap.s`.
- EL1 vector table + ESR/ELR dump: `arch/arm64/trap.s`.
- Minimal big-endian FDT walker: `arch/arm64/mem.s`.
- Linux Image header for -kernel/booti: `arch/arm64/kernel.s`.
- PIC remap + PIT: `arch/amd64/irq.s`; GICv2 + EL1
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
- Kernel GDT+TSS and syscall gate: `arch/amd64/user.s`.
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
- Reap-by-accounting + respawn, two phases (fault death,
  then voluntary exit): `reap_check`/`reap_free`/`zwait`/
  `respawn` in `arch/<arch>/sched.s` with `pmm_used`.
- Generic DTB discovery (node by compatible-list entry,
  property, phandle; BE handling): `arch/arm64/fdt.s`.
- TLB shootdown IPI (ICR send + ack-counted stub):
  `tlb_shoot` in `arch/amd64/sched.s` + `shoot_stub` in
  `arch/amd64/irq.s`.
- The shared dying tail (fault AND exit syscall): `udie`
  in `arch/<arch>/user.s`.
- GICv3 bring-up (WAKER handshake, IGROUPR0, sysreg
  ack/EOI): `gic3_init`/`irq_body` in `arch/arm64/irq.s`.
- RSDP find (hand-off slot, EBDA + BIOS-area scan) and
  MADT walk: `arch/amd64/acpi.s`; config-table GUID
  lookup: `arch/amd64/uefi.s`.
- DTB CPU enumeration (device_type match, reg width from
  length): `fdt_cpus` in `arch/arm64/fdt.s`.
- Lazy sleep + WAITING promotion under one lock:
  `sys_sleep` in `arch/<arch>/user.s`, the wantw consume
  and `pick_scan` promotion in `arch/<arch>/sched.s`.
- Slot-indexed reap_free shared by reaper and kill:
  `arch/<arch>/sched.s`.
- Shell command table dispatch + kill/spawn:
  `arch/<arch>/shell.s` (ctab; kill_wait's bounded
  READY/WAITING -> ZOMBIE flip).
- PCI config mechanism #1 access + bus-0 scan:
  `pci_rd`/`pci_wr`/`pci_init` in `arch/amd64/pci.s`.
- virtio-mmio transport probe over the DTB:
  `fdt_virtio`/`vio_node` in `arch/arm64/fdt.s`.
- Legacy virtio status/feature/config bring-up:
  `blk_init` in `arch/<arch>/blk.s`.
- Legacy split-virtqueue layout + polled 3-desc read:
  `blk_q`/`blk_desc`/`blk_read` in `arch/<arch>/blk.s`.
- DMA cache maintenance by line range: `blk_cl` in
  `arch/arm64/blk.s`.
- ustar header walk, octal parse, bounded cat:
  `fs_hdr`/`fs_size`/`cmd_ls`/`cmd_cat` in
  `arch/<arch>/fs.s`.
- locked mailbox send/try-and-park recv (the lost-wakeup
  discipline): `send_do`/`sys_recv`/`ksend` in
  `arch/<arch>/user.s`, checked by `ipc_check`
  (`sched.s`).
- SPSC IRQ-to-thread ring (release/acquire pairing, drop
  on full): `rx_stub`/`rx_drain` (`arch/<arch>/irq.s`)
  with `con_getc` (`console.s`); SPI-to-BSP routing on
  both GIC versions in `gic_spi` (`arch/arm64/irq.s`).
- Flat-binary program loader (find, zero, whole-sector
  copy, D/I coherence): `fs_find`/`fs_load` in
  `arch/<arch>/fs.s` with `ucache`
  (`arch/arm64/user.s`); the per-task code-page plumbing
  is `vm_task`(+arg)/`mktask`/`reap_free`
  (`task_ucode`), proven by `exec_check`/`prun`
  (`sched.s`).
- Console syscall under the IRQs-off lock rule:
  `sys_putc` (+ the `sys_slow` gate-tail split) in
  `arch/<arch>/user.s`; shell program launch with
  ZOMBIE sweep: `cmd_run`/`zsweep`/`spawn_go` in
  `arch/<arch>/shell.s`.
- General user mapper with non-present level handling:
  `vm_umapv`/`vm_tnew` (+ amd64 `vm_priv`/`vm_split`
  present tests, arm64 `vm_lvl` invalid/block/table
  dispatch) and the UBASE list mapper `vm_ulist` in
  `arch/<arch>/vm.s`.
- Type-parameterized virtqueue request (T_IN/T_OUT, d1
  flag flip) + pattern roundtrip: `blk_desc`/`blk_rw`/
  `wblk_check` in `arch/<arch>/blk.s`.
- virtio-PCI capability walk + fixed BAR4 rewrite with
  decode disabled: `pci_caps`/`pci_cap1`/`pci_bar4` in
  `arch/amd64/pci.s`; the modern common-cfg bring-up
  (VERSION_1 + FEATURES_OK readback, le32-half address
  programming): `blk_feat`/`blk_q`/`blk_qa`/`blk_qn` in
  `arch/amd64/blk.s`.
- virtio-mmio v2 queue bring-up (feature dance, lo/hi
  address pairs, QueueReady ordering): `blk_feat`/
  `blk_q`/`blk_qa` in `arch/arm64/blk.s`; the version-2
  probe gate: `vio_node` in `arch/arm64/fdt.s`.
- ustar header writer (field map, octal fields, the
  "%06o\0 " checksum over a spaces-filled field) and the
  end-aware append walk: `fs_mkhdr`/`fs_sum`/`fs_oct`/
  `fs_end`/`fs_new` in `arch/<arch>/fs.s` — host tar
  verifies what it writes.

## 5. Tested & Passing Status Confirmation

`./scripts/smoke.sh` and `./scripts/prove.sh` on
2026-12-11 (milestone 46): all four smoke boots assert
"PYROXENE BLK m=0000000000000078" — both arches on the
modern transport (arm64 mmio Version 2 via the
force-legacy=false global riding every attach string);
prove exits 0 with 35 PASS lines: the negative group
grew arm64-v1, a flagless (Version 1) device that must
be rejected — zero BLK lines, banner, prompt and trap
still present — and the persist group runs on v2
end to end. kernel.bin 13840 of 16384, _end 0x53280
(arm64 is size-uncapped; its kernel.bin is unchanged in
role). Prior record:

`./scripts/smoke.sh` and `./scripts/prove.sh` on
2026-12-11 (milestone 45): all four smoke boots assert
"PYROXENE BLK m=0000000000000078" — the modern-transport
marker — plus the full feature list; prove exits 0 with
34 PASS lines: the matrix grew amd64-mod and
uefi-amd64-mod, modern-ONLY devices (disable-legacy=on,
1af4:1042) under SeaBIOS and OVMF, the latter proving
the BAR4 rewrite relocates OVMF's 0xc000000000
placement into the mapped window. A legacy-only device
(disable-modern=on) was hand-verified to degrade to a
clean diskless boot. kernel.bin 13840 of 16384, _end
0x53280 — both under the M44 guards. Prior record:

`./scripts/smoke.sh` and `./scripts/prove.sh` on
2026-12-11 (milestone 44): prove exits 0 with 32 PASS
lines; the static group now additionally asserts
kernel.bin 13376 <= 16384 and _end 0x53280 < 0x80000 —
each bound was tightened to FAIL once, then restored
("prove the prover"). smoke 4/4 unchanged (no kernel
bytes). Prior record:

`./scripts/smoke.sh` and `./scripts/prove.sh` on
2026-12-11 (milestone 43): prove exits 0 with 32 PASS
lines — the persist group boots each arch twice on one
explicit image copy: boot 1 asserts PUT OK + SAVED OK,
exactly one ? (the bare put), and host tar lists AND
byte-compares note.txt and keep.txt from the mutated
image; boot 2 asserts PYROXENE NOTE OK from nothing but
`cat keep.txt` — boot 1's bytes, re-found by a fresh
boot's walk. smoke stays 4/4 (no kernel change; amd64
_end 0x53280, kernel.bin 13376). Prior record:

`./scripts/smoke.sh` and `./scripts/prove.sh` on
2026-12-11 (milestone 42, `0ae66a3`): all four boots
additionally assert "PYROXENE PUT OK" (the content of a
note.txt the kernel creates on the disk and cats back);
prove exits 0 with 30 PASS lines — props asserts the
note.txt ls line and the persist group boots an
explicit image copy per arch, asserting the bare-put ?
(exactly one) and the host-tar list + byte-compare of
the guest-written file. amd64 _end 0x53280, kernel.bin
13376 of 16384. Prior record:

`./scripts/smoke.sh` and `./scripts/prove.sh` on
2026-12-11 (milestone 41): all four boots additionally
assert "PYROXENE WBLK OK" (a write roundtrips through
the disk's last sector) and "PYROXENE BLK
0000000000000078" (the 120-sector image); prove exits 0
with 28 PASS lines — props drives `write 70 ...` (WRITE
OK) and `write 1000000 1`, asserting EXACTLY two DISK
ERR lines (read + write negatives); the static check
pins fs.img at 61440 B. Guest writes verified not to
touch the build artifacts (md5 before/after a writing
boot, snapshot=on). amd64 _end 0x53280, kernel.bin 12640
of 16384. Prior record:

`./scripts/smoke.sh` and `./scripts/prove.sh` on
2026-12-10 (milestone 40): all four boots additionally
assert "PYROXENE BIG OK" — a two-page program printing
from its second page at UBASE+4096; prove exits 0 with
28 PASS lines — props drives `run big.bin` (BIG OK >= 2
per log) and `run fat.bin` (the oversize ?), the static
check wants big.bin and fat.bin in both archives, ls
lists them (fat.bin at its exact 0x4400). amd64 _end
0x52280, kernel.bin 12272 of 16384. Prior record:

`./scripts/smoke.sh` and `./scripts/prove.sh` on
2026-12-10 (milestone 39): all four boots additionally
assert "PYROXENE HELLO OK" — a disk program printing its
own line through the putc syscall; prove exits 0 with 28
PASS lines — props drives `run hello.bin` (HELLO OK >= 2
per log: boot + shell) and `run nosuch` (?), the static
check wants hello.bin in both archives, ls lists it.
amd64 _end 0x52280, kernel.bin 11648 of 16384. Prior
record:

`./scripts/smoke.sh` and `./scripts/prove.sh` on
2026-12-10 (milestone 38): all four boots additionally
assert "PYROXENE EXEC OK" (a probe.bin loaded from the
data disk ran in its own code page and was reaped clean);
prove exits 0 with 28 PASS lines — the static check now
wants probe.bin in both archives and props asserts its
ls line. amd64 _end 0x52280, kernel.bin 11408 of 16384.
Prior record:

`./scripts/smoke.sh` and `./scripts/prove.sh` on
2026-12-10 (milestone 37): all four boots additionally
assert "PYROXENE DATE 2" (the real clock at boot);
prove exits 0 with 28 PASS lines — time_checks pins
-rtc base and asserts "PYROXENE DATE 2001-02-03 04:0"
at least twice per arch (the boot line and the shell's
date). Prior record:

`./scripts/smoke.sh` and `./scripts/prove.sh` on
2026-12-10 (milestone 36): all four boots additionally
assert "PYROXENE RX OK" (the IRQ-fed ring's first
consumed byte — every interactive run now drives RX
through the interrupt path end to end); prove exits 0
with 26 PASS lines, the props runs additionally
carrying a 40-byte single-write burst that must echo
whole. Prior record:

`./scripts/smoke.sh` and `./scripts/prove.sh` on
2026-12-10 (milestone 35): all four boots additionally
assert "PYROXENE IPC OK" (a receiver task parked in
recv, woken by ksend with a magic it checks against its
seed, exits and reaps clean — the slot's third
lifecycle pass in one boot); prove exits 0 with 26 PASS
lines, the props runs now also asserting "PYROXENE
SENT" with exactly ONE of three sends (ok, mailbox
busy, bad slot) accepted. Prior record:

`make smoke` and `make prove` on 2026-12-10 (milestone
34): all four boots additionally assert
"PYROXENE BLK 0000000000000014" (the data disk's exact
capacity, M32), "PYROXENE DISK OK" (sector 0 read
through the virtqueue parses as the ustar header, M33)
and "PYROXENE FS OK" (fs_check cats boot.txt — the
line is the file's content, M34); prove exits 0 with 26
PASS lines (ustar static proofs; the read-0 roundtrip
7478742e746f6f62 and the past-capacity PYROXENE DISK
ERR negative; ls with both names and exact sizes, the
hello.txt cat roundtrip and the missing-name "?"
negative — all on both arches). Prior full-detail
record:

`make smoke` on 2026-12-09 (milestone 30): PASS amd64,
arm64, uefi-amd64, uefi-arm64 — each asserts banner, MEM
map, TLB PGE/ASID OK (tagged-TLB config proven by
readback), the DTB UART and GIC lines with the exact virt
values (arm64), CPUS 4 (discovered, not assumed), VM OK,
REUSE OK, TICK OK, USER OK (both syscall paths on amd64),
ISOL OK (contained user fault from the probe task),
SCHED OK, SMP x4 OK and MP x4 OK,
SHOOT OK (amd64: every CPU acked the shootdown IPI),
REAP OK (the dead probe's pages all back, by pmm_used
accounting), RESPAWN OK (a new task on the recycled pages
and ASID marks), EXIT OK (that task died by exit(3) and
reaped clean again), SLEEP OK (task B seen parked
WAITING), the `pyx>` prompt, and the TRAP dump driven over
stdin. `make prove` on the same date: 24/24 (static
proofs, 512M/3G/6G matrix with the per-arch TLB, DTB,
SHOOT and CPUS lines, gic-version=3 full boot on the v3
line, -smp 1/2 degradation to SMP/MP x1/x2 with CPUS 1/2,
UEFI at 3G and 6G, ticks monotonicity, poke/peek
roundtrips low and at 5 GiB, kernel text readback, the
kill/spawn lifecycle (KILLED 1, SPAWNED 1 into the freed
slot), exact #PF / translation-fault / breakpoint dumps).
