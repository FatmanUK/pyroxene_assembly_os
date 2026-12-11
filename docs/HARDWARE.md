# Pyroxene real-hardware bring-up (IP-KVM)

Written against the tree as of milestone 21, before any
hardware exists, so the first board lands against a
checklist instead of memory. Everything below QEMU proves
is listed in `scripts/smoke.sh` / `scripts/prove.sh`; this
document maps those assertions onto a physical machine and
names every QEMU-only assumption that must be audited
first.

## 1. Boot media per path

### BIOS amd64 (`build/amd64/os.img`)

```
dd if=build/amd64/os.img of=/dev/sdX bs=512
```

The image is an MBR boot sector plus a fixed 32-sector
kernel area, padded to 33 sectors. Known risks on real
firmware:

- The MBR reads the kernel with **INT 13h CHS** (function
  02h). Real BIOSes may require LBA (function 42h) for USB
  or large disks, and USB-HDD vs USB-FDD emulation changes
  the geometry the BIOS reports. If the kernel area fails
  to load, the LBA extension read is the first fix to try
  (`arch/amd64/boot.s`).
- Some BIOSes refuse to boot an MBR without a partition
  table. If the machine ignores the stick, add a dummy
  partition entry to the boot sector (bytes 446-509 are
  currently padding).
- E820 is collected in real mode into the buffer at
  0x4000 (`e820_collect` in the boot sectors). Real
  firmware returns more and stranger entries than QEMU;
  the 256-entry cap and the >=1 MiB largest-region pick
  (`mem.s`) should hold, but verify the MEM lines.

### UEFI amd64 / arm64 (the expected path on modern boards)

FAT32 ESP layout, exactly as `build/<arch>/esp`:

```
EFI/BOOT/BOOTX64.EFI     (amd64: loader embedding the kernel)
EFI/BOOT/BOOTAA64.EFI    (arm64: the dual Image+PE kernel.bin)
```

Copy the tree to a FAT-formatted USB stick and boot with
Secure Boot **disabled** (the PEs are unsigned, and
hand-written — a strict firmware PE parser is itself a
risk; `llvm-readobj --file-headers` both PEs before
blaming the board).

- amd64: the loader translates the UEFI memory map into
  E820 form (merging adjacent same-type regions). Real
  firmware maps are even more fragmented than OVMF's —
  the 256-entry cap should hold, but check the MEM lines
  first if memory looks wrong.
- arm64: the stub needs the **DTB config table**. ACPI-only
  firmware (typical servers) does not publish one — that
  needs either `acpi=off`-style firmware settings or an
  ACPI memory/UART discovery path we have not written.

### arm64 U-Boot

`build/arm64/kernel.bin` carries a Linux Image header
(text_offset 0x80000, magic "ARM\x64"):

```
tftpboot/load ... ${loadaddr} kernel.bin
booti ${loadaddr} - ${fdtaddr}
```

U-Boot passes the DTB in x0 exactly like QEMU `-kernel`.
The kernel links at 0x40080000: on a board whose RAM base
is not 0x40000000 the link address must change
(`KBASE` in the Makefile) — the kernel is not yet
position-independent.

## 2. Serial expectations

The serial console is the only output and the only input.

- amd64: COM1 at I/O 0x3f8, programmed to 115200 8N1
  by `con_init` (real hardware needs that init; QEMU
  merely tolerates it). A board without legacy COM1 (most
  modern amd64) needs a PCIe/MMIO UART port — not written.
- arm64: PL011, 115200 8N1. DONE (M23): the UART base and
  clock are read from the DTB (`fdt.s`:
  `/pl011@.../clocks` -> fixed-clock frequency) and
  `con_init` computes the divisor from the clock; the
  QEMU virt values (0x09000000 / 24 MHz) remain only as
  the DTB-less fallback.
- The IP-KVM's serial capture is the smoke log. Feed
  keystrokes only after `pyx>` shows: bytes sent before
  con_init die in its FIFO clear (same rule the smoke
  feeder follows).

## 3. QEMU-only assumptions to audit, by file

| Assumption | Where | Hardware reality |
|---|---|---|
| PL011 at 0x09000000, 24 MHz | `arch/arm64/console.s` | DONE (M23): read from the DTB, divisor computed |
| GICv2 at 0x08000000/0x08010000 | `arch/arm64/irq.s` | DONE (M24): read from the DTB; DONE (M27): GICv3-only boards use the system-register CPU interface, chosen by the DTB at runtime |
| PSCI on the HVC conduit | `arch/arm64/smp.s` | DONE (M24): conduit from DTB `/psci` "method" (hvc or smc) |
| RAM base 0x40000000, kernel at +0x80000 | `arch/kernel.ld`, Makefile | board-specific KBASE |
| LAPIC at 0xfee00000, PIT present | `arch/amd64/irq.s` | standard on PCs; PIT may be absent on very new boards (use another calibration source) |
| pc E820 shape, GiB-3 PCI hole RAM-free | `arch/amd64/vm.s` | real holes differ; the map trusts E820, only the hole PDE is hardcoded |
| INIT/SIPI trampoline at 0x7000, mailbox 0x6f00 | `arch/amd64/{smp,tramp}.s` | standard MP startup; verify low RAM is actually free |
| `-smp 4` and tick-based AP wait timeouts | `arch/*/smp.s` | DONE (M28): the CPU list is discovered (ACPI MADT / DTB `/cpus`) and `PYROXENE CPUS <n>` prints it; at most 3 secondaries are woken (3 idle slots), and the tick-based wait timeouts still deserve a first-boot eye |
| 33-sector raw disk read, CHS | boot sectors | may need LBA (section 1) |
| TCG DMA is cache-coherent | `arch/arm64/blk.s` | the driver already cleans+invalidates every DMA buffer and ring to PoC (`blk_cl`, dc civac) — QEMU cannot prove it, so the first real virtio/DMA device must verify the maintenance actually suffices (and that the SMMU, if any, is off or mapped) |
| TCG device reads see guest stores (writes, M41) | `arch/arm64/blk.s` (blk_post) | a write's data leaves through the SAME pre-notify civac of blk_buf that reads use — on real DMA verify the device reads the written pattern, not stale lines (wblk_check is the on-target test: it must print WBLK OK on first boot) |
| virtio transports present | `arch/amd64/pci.s`, `arch/<arch>/blk.s` | both arches speak modern (virtio 1.0) only — PCI capability transport on amd64, mmio v2 on arm64 — so any real modern virtio storage device is reachable; legacy-only devices are rejected (diskless boot). Real boards usually have no virtio at all: storage on hardware means an AHCI/NVMe/SD driver later. The blk_cl DMA-maintenance rows above are transport-independent and unchanged |
| BAR4 rewritten to fixed 0xfe000000 | `arch/amd64/pci.s` (pci_bar4) | real firmware may have placed OTHER devices in that window — hardware bring-up needs a BAR audit (or a real allocator) before trusting the fixed address; the neg-amd64 constraint (never cover 0xf0000000) must survive any relocation |
| TCG lacks PCID/INVPCID | commit history (M19) | real amd64 has both: PCID is pooled hardware work |
| QEMU's PL011 raises RX per byte | `arch/arm64/console.s`, `irq.s` | a real PL011 asserts RXIM only at the IFLS fill level; RTIM (enabled, IMSC 0x50) must cover sub-trigger bytes — verify single keystrokes interrupt on first boot |
| QEMU's 16550 ignores MCR.OUT2 | `arch/amd64/irq.s` (rx_init) | real 16550s gate the IRQ line on OUT2; it is set (MCR 0x0b), but verify IRQ4 fires — and that the board's SuperIO actually wires COM1 to IRQ4 |
| 8259->LINT0 virtual wire present | `arch/amd64/irq.s` | modern boards may route ISA IRQs only through the IOAPIC; if RX OK never prints, an IOAPIC driver is the fix (pooled) |

## 4. IP-KVM workflow

1. Power-cycle via the KVM, capture serial from reset.
2. Expect, in order, the same checklist smoke asserts:
   banner (`PYROXENE <ARCH> BOOT OK`), the `DTB UART`/
   `DTB GIC` lines with the board's real values (arm64 —
   the GIC line's ` r=` field means the GICv3 sysreg path,
   ` c=` means v2), `CPUS <n>` with the board's real count
   (capped at 1+3), `MEM` map lines,
   `TLB PGE/ASID OK`, `VM OK`, `PMM ... REUSE OK`,
   `TICK OK`, `SMP x<n> OK`, `USER OK`, `ISOL OK`,
   `SCHED OK`, `MP x<n> OK`, `SHOOT OK` (amd64),
   `REAP OK`, `RESPAWN OK`, `EXIT OK`, `SLEEP OK`,
   then the `pyx>` prompt.
3. At the prompt, drive the property tests by hand (what
   `prove.sh` feeds): `ticks` twice (monotonic), `poke` /
   `peek` roundtrip in free memory, `peek` of the kernel's
   first text bytes, `ps` (slot states + counters), then
   the task lifecycle — `kill 1` (expect `PYROXENE KILLED
   1`), `spawn 0` (expect `PYROXENE SPAWNED 1`), `ps`
   again showing slot 1 running and its counter moving —
   `peek f0000000` (amd64) for the exact #PF dump, and
   finally `trap` for the deliberate breakpoint dump.
4. Any missing line: the feature list above names the file
   that owns it; section 3 names the assumption most
   likely broken.

A first board should come up single-core (`SMP x1`-style
degradation is already proven at `-smp 1`) before chasing
MP lines.
