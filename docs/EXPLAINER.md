# Pyroxene code explainer

A guided tour of every source file, written for a reader
with a strong computing background but no prior contact
with this tree. For the decisions behind the shapes, see
`docs/DECISIONS.md`; for the accumulated traps, the
"Architecture notes & traps" section of `CLAUDE.md`.

## The shape of the whole

**TL;DR:** One OS, two CPU families, zero C. Each
architecture has a matching set of files doing the same
jobs, and every feature must prove it works on every
boot by printing a line a test script checks for.

Pyroxene is a bare-metal OS written entirely in assembly
for two architectures, amd64 and arm64, from one source
tree. Every file is GAS syntax (AT&T dialect on amd64),
assembled by clang 18's integrated assembler with the
target triple, linked by ld.lld, flattened where needed
by llvm-objcopy. There is no C and no runtime: what the
linker scripts place is what runs.

The two arch directories mirror each other: a file named
`arch/amd64/X.s` and one named `arch/arm64/X.s` play the
same role with the same exported symbols and (near-)
identical function contracts, so the kernel "design" is
arch-neutral even though every instruction is not. Files
that exist on only one side (acpi.s, pci.s, tramp.s,
uefi.s on amd64; fdt.s on arm64) are that architecture's
version of discovery or boot plumbing the other side
does differently.

The project's testing philosophy shapes the code: every
feature must prove itself on every boot by printing a
`PYROXENE <THING> OK` line that the harness asserts.
Much of what looks like extra code (probe tasks, check
routines, deliberate faults) exists to make the proof
lines honest — a feature that stops working turns a
green gate red, not just a demo stale.

Boot order (both arches), which is also a good reading
order: firmware/boot sector -> kernel entry -> console
-> memory discovery -> trap vectors -> virtual memory ->
physical allocator -> interrupts/timer -> user mode +
scheduler + SMP -> storage -> filesystem + RTC checks ->
user-task proofs (isolation, reap, IPC, exec) -> shell.

## Build system

**TL;DR:** One Makefile assembles and links everything
for both architectures and packs the test disk; the five
small linker scripts decide where each piece of code
sits in memory.

### Makefile

One Makefile builds both arches into `build/<arch>/`.
Per arch it assembles every `.s` with clang's IAS
(`--target=x86_64/aarch64-unknown-none-elf`), links the
kernel ELF against the shared `arch/kernel.ld` (with the
arch's load address injected via `--defsym KBASE=`), and
objcopies flat binaries where a boot path needs raw
bytes. It also builds the standalone artifacts: the
amd64 boot sector and AP trampoline, the amd64 UEFI
loader, the user programs (linked at UBASE against
`arch/uprog.ld`), and `fs.img` — a reproducible POSIX
ustar archive (`tar --mtime=@0 --owner=0 ...`) holding
`fs/*.txt` plus the per-arch program binaries. Disk
images are truncated up to fixed sizes because QEMU's
INT 13h emulation fails short reads. `make run-*` and
`run-uefi-*` boot QEMU with serial on stdio; `make
smoke` / `make prove` run the harness scripts. Two
Make-specific traps are documented inline: chained
pattern intermediates get deleted unless `.PRECIOUS`,
and an inline comment after a variable embeds trailing
whitespace in its value.

### Linker scripts (arch/*.ld)

- `boot.ld` — the amd64 boot sector: 512 bytes at
  0x7c00. The sector pads itself to 510 and supplies
  the 0x55AA signature in source.
- `kernel.ld` — both kernels: `.text/.rodata/.data/.bss`
  at `KBASE` (0x8000 amd64, 0x40080000 arm64), exporting
  `_end` (the kernel's RAM footprint) and the `pe_*`
  size symbols the arm64 PE header needs (the assembler
  cannot do cross-section arithmetic; the linker can).
- `tramp.ld` — the AP trampoline at its fixed 0x7000
  home, so absolute references work after the runtime
  copy.
- `uefi.ld` — the amd64 UEFI loader: one RWX section,
  everything in `.text` so label arithmetic stays
  assembly-constant inside the hand-written PE header.
- `uprog.ld` — user programs at `UBASE` (0x4000000000
  via `--defsym`), text/rodata/data merged into one
  blob, then objcopy'd flat.

## Boot paths

**TL;DR:** How the machine gets from power-on to the
kernel's first instruction — three routes (legacy BIOS,
UEFI firmware, and the ARM Linux-style loader) that all
converge on the same entry state.

### arch/amd64/boot.s — BIOS boot sector

512 bytes of real-mode code at 0x7c00. It reads the
fixed 32-sector kernel area (CHS via INT 13h) to 0x8000,
collects the E820 memory map into a buffer at 0x4000
(dword count, 24-byte entries — real mode is the only
place BIOS calls work, so the map is harvested here and
parsed later), zeroes the UEFI hand-off slot at 0x5ff0
(so the kernel can tell which path booted), builds the
minimal identity paging the mode climb needs (PML4 at
0x1000, PDPT 0x2000, PD 0x3000, one 2 MiB page), then
climbs real -> protected -> long mode and far-jumps into
the kernel. Everything lives in `.text` or the explicit
`.org 510` padding: stray sections break the objcopy
output of a boot sector.

### arch/amd64/uefi.s — UEFI loader (BOOTX64.EFI)

llvm-objcopy cannot emit PE, so the MZ/PE32+ headers are
hand-written assembler data; the code is pure
RIP-relative so the single RWX section needs no
relocations and firmware may load it anywhere. The entry
(MS x64 ABI) looks up the ACPI 2.0 RSDP in the EFI
configuration table and stores it at 0x5ff0 for acpi.s,
takes the memory map, calls ExitBootServices (retrying
while the map key is stale), translates the UEFI map
into the same E820-format buffer at 0x4000 the BIOS path
fills — merging adjacent same-type regions, because
OVMF's 120+ fragmented descriptors would otherwise
overflow any sane cap and silently drop the high-RAM
entries — copies the embedded kernel.bin to 0x8000,
mirrors the BIOS stack (rsp 0x7c00) and jumps. From the
kernel's perspective the two paths are then identical.

### arch/arm64/kernel.s (header + efi_entry) — dual boot

There is no separate arm64 boot sector: QEMU `-kernel`
and U-Boot `booti` speak the Linux arm64 Image protocol,
so kernel.bin opens with a Linux Image header
(text_offset 0x80000, magic "ARM\x64") and is loaded at
0x40080000 with the DTB address in x0. The same file is
simultaneously a PE/COFF UEFI application: `code0` is
the "MZ" magic encoded as a harmless `add` instruction
(the Linux kernel's trick), offset 0x3c points at a
hand-written PE header (sizes from kernel.ld's `pe_*`
symbols; every 16-bit field is `.hword` — `.word` is 4
bytes on aarch64 and shifts the whole header). The UEFI
stub finds the DTB in the EFI config table (AAVMF
publishes it only with `acpi=off`), claims 0x40080000,
exits boot services, copies the image to its link
address, cleans it to PoC with `dc cvac`, turns the
firmware's MMU and caches OFF and branches to the normal
entry — so both arm64 boot paths are bit-identical from
the entry onward.

### arch/amd64/tramp.s — AP trampoline

Not a boot path for the machine but for each secondary
CPU: APs start in real mode at the SIPI vector (0x7000).
The trampoline is linked standalone at 0x7000 (so
absolute symbols are correct), `.incbin`'d into smp.s,
and copied below 1 MiB at runtime. It climbs to long
mode reusing the BSP's CR3, stack and entry pointer from
a mailbox at 0x6f00, and must replay CR4.PGE (the global
page policy is per-CPU state).

## Kernel entry and the main thread

**TL;DR:** The kernel's "main()": bring each subsystem
up in order, run the self-tests, then become the shell.
This one thread is also the only one allowed to use the
disk and the page allocator, which keeps both lock-free.

### arch/amd64/kernel.s, arch/arm64/kernel.s

The kernel entries are deliberately thin: set a stack,
call the init chain in boot order, then become the BSP
"main thread" — the one context allowed to call the pmm
and the block device (both are single-caller by
contract, which is what lets their counters and rings go
unlocked). After bring-up the main thread runs the
proof-check sequence (mp_check, the reaper's two phases,
sleep_check, ipc_check, exec_check, fs_check, rtc_check
— each file's own section below explains what it
proves), then drops into the shell and never returns.
The arm64 entry also saves the DTB pointer from x0
first, needs an early `.bss` stack before any nested
`bl`, and runs `fdt_early` before `con_init` because the
console's base address comes from the device tree.

## Console

**TL;DR:** Everything the OS prints or types goes
through a serial port. Output is polled; input arrives
by interrupt into a small ring buffer.

### arch/amd64/console.s, arch/arm64/console.s

Serial console backends: COM1 (0x3f8) programmed to
115200 8N1 on amd64; PL011 on arm64, base and UARTCLK
discovered from the DTB, with the divisor computed from
the clock (QEMU tolerates an unprogrammed UART; real
hardware will not — this file is written for the real
one). The API is con_init / con_putc / con_puts /
con_puthex (16 hex digits, leading zeros kept) plus
con_getc, with per-arch register conventions documented
at the top of each file; callers must treat con_* as
clobbering scratch registers and keep live state in
preserved ones (a recurring source of bugs — "trap 6").
`con_lock`/`con_unlock` is a spinlock that may only be
taken with IRQs off (a preempted holder deadlocks
IF-off spinners). RX is interrupt-fed: the ISR in irq.s
produces into a 256-byte single-producer single-consumer
ring (ISR owns the head, con_getc owns the tail, a full
ring drops bytes); con_getc prints the one-shot
`RX OK` proof on its first pop, so the proof witnesses
both produce and consume.

## Memory discovery

**TL;DR:** Ask the firmware what RAM and hardware exist:
the BIOS/UEFI memory map on amd64 (plus ACPI tables for
CPUs and a PCI scan for the disk), the device tree on
arm64. Sane QEMU defaults survive any failure.

### arch/amd64/mem.s

Parses the E820 buffer at 0x4000 (filled by either boot
path), prints every entry, and records the largest
usable region >= 1 MiB (`best_base`/`best_len`) for the
allocator, plus `ram_end` — the highest usable end,
which vm.s must map to (the ACPI XSDT lives in a
reclaim hole BETWEEN usable regions; mapping only the
chosen region faulted exactly there at some RAM sizes).

### arch/arm64/mem.s

A minimal, single-purpose FDT walk (kept separate from
the generic walker in fdt.s): find the first
`memory@...` node, read its `reg` (u64 base + size,
big-endian like all FDT data), print one MEM line,
record the region. QEMU-virt defaults survive any
failure so DTB-less ELF debug boots still run.

### arch/arm64/fdt.s

The generic device-tree walker, and the arm64 answer to
"how do I find my hardware". `fdt_early` runs before the
console exists (print-free, MMU off — MMIO probing is
safe there) and fills `.data` variables that everything
else reads: UART base + clock (via a phandle to the
clock node), GIC version and GICD/GICC/GICR bases, the
PSCI conduit (smc vs hvc), the UART's SPI number, the
PL031 RTC base, the CPU list (every node with
device_type "cpu", MPIDR width inferred from the
property length), and the virtio-mmio block device (it
probes every "virtio,mmio" node for DeviceID 2 — most
are empty transports). Every discovered value has a
QEMU-virt default preset in `.data`, so a missing or
malformed DTB degrades to a bootable configuration.
`fdt_report` prints the found values once the console is
up — that line is smoke-asserted, making discovery
itself a tested feature. Key FDT facts encoded here:
all fields are big-endian; "compatible" is a
NUL-separated string LIST matched entry-by-entry; reg
cell counts come from #address-cells/#size-cells.

### arch/amd64/acpi.s

CPU discovery. The RSDP comes from the 0x5ff0 UEFI
hand-off slot, or (BIOS path) from scanning the EBDA and
0xe0000-0xfffff for "RSD PTR " with the v1 checksum.
XSDT (or RSDT fallback) -> "APIC" table (the MADT) ->
enabled type-0 entries give the LAPIC ids, capped at 8,
into `cpu_ids`/`cpu_total` for smp.s. Runs after vm_init
because the XSDT lives in high RAM.

### arch/amd64/pci.s

Config mechanism #1 (ports 0xcf8/0xcfc), bus 0 only.
Scans for the transitional virtio-blk — device id
1af4:1001, not 0x1000, which is virtio-NET; the
transitional id rule is 0x1000 + virtio-ID - 1 — enables
I/O decode + bus mastering, and leaves BAR0's I/O port
base in `blk_io` (0 = no disk).

## Exceptions

**TL;DR:** What happens when the CPU faults: a kernel
fault prints a register dump and stops; a user-program
fault is caught and kills only that program.

### arch/amd64/trap.s

32 ISR stubs normalise every exception to a uniform
[vector][error][iret frame] layout by pushing a dummy
error code where the CPU pushes none. The 64-entry IDT
is filled at runtime from a stub table via `idt_set`
(static gate encoding splits offsets into halves — not
worth hand assembly); gates use selector 0x08 of the
runtime GDT from user.s. Gates 48-63 are zeroed so the
0x30 syscall gate can be installed later. `trap_common`
prints the PYROXENE TRAP dump and halts that CPU. Entry
checks the saved CS RPL: a ring-3 fault is not a kernel
panic but a contained user fault, routed to `ufault` in
user.s.

### arch/arm64/trap.s

The EL1 vector table: 16 entries, 128 bytes apart, 2 KiB
aligned, installed via VBAR_EL1. The IRQ slots branch to
irq_handler; el0_sync dispatches on ESR.EC — 0x15 (svc)
goes to the syscall path in user.s, anything else from
EL0 is a contained user fault; every other entry funnels
to trap_common's ESR/ELR dump-and-park.

## Interrupts and time

**TL;DR:** A 100 Hz timer interrupt drives the scheduler
on every CPU, serial input arrives by interrupt, and the
battery-backed clock chip supplies the calendar date.

### arch/amd64/irq.s

The LAPIC timer ticks at 100 Hz on vector 0x20,
calibrated once against a polled one-shot PIT. Both
8259 PICs are remapped (so a spurious IRQ lands on a
sink gate, not an exception vector) and then fully
masked except IRQ4. The LAPIC lives at 0xfee00000 under
its own uncached PDE; its spurious vector reuses the
0x2f sink. Vector 0x21 is the TLB-shootdown IPI target
(reload CR3, EOI, lock-inc the ack counter). UART RX:
with no IOAPIC, the masked-PIC INTR pin reaches the BSP
through LVT LINT0 programmed ExtINT (firmware does NOT
preset this); the RX stub drains the FIFO into the
console ring and EOIs the PIC — never the LAPIC, which
ExtINT bypasses. The tick stub is where scheduling
happens: it saves the 15-GPR + iretq frame and calls
sched_pick (see sched.s).

### arch/arm64/irq.s

GICv2 or GICv3, decided by the DTB at runtime. v2
drives the MMIO CPU interface; v3 wakes each CPU's
redistributor (frames 0x20000 apart) via GICR_WAKER and
uses the ICC system registers, written as explicit
S3_0_* encodings so clang needs no GIC feature flag.
The load-bearing v3 trap: SGIs/PPIs/SPIs default to
Group 0, which the Group-1 enables never see — write
GICR_IGROUPR0 / GICD_IGROUPR1 first or the boot hangs
tickless. The EL1 physical timer (PPI 30) ticks at
100 Hz, rearmed by writing cntp_tval_el0. Only INTID 30
may reach sched_pick; any other non-spurious INTID
(the UART SPI) EOIs and resumes the same frame.
rx_drain acks the PL011 (ICR before draining — a byte
landing after the drain must re-raise) and feeds the
console ring; IMSC enables RXIM|RTIM because real FIFOs
only assert RXIM at the trigger level.

### arch/amd64/rtc.s, arch/arm64/rtc.s

Wall-clock time. amd64 reads the MC146818 CMOS RTC
(index port 0x70 with bit 7 — the NMI gate — kept
clear; wait out UIP; read twice until stable; BCD
unless status B says binary; the 0x32 century register
is honored). arm64 reads the DTB-discovered PL031,
whose data register counts epoch seconds, and converts
with the era-of-400-years civil-from-days algorithm.
Both print `PYROXENE DATE YYYY-MM-DD HH:MM:SS` at boot
(`rtc_check`) and serve the shell's `date`. The harness
pins QEMU's `-rtc base` and asserts the exact date.

## Virtual memory

**TL;DR:** Page tables. The kernel maps all of RAM
one-to-one for itself; each user task gets its own
private map containing only its own pages, so tasks
cannot see the kernel or each other.

### arch/amd64/vm.s

Replaces the boot sector's 2 MiB map with fresh tables
in `.bss` (zeroed at runtime — flat binaries do not
materialise `.bss`): PML4 -> PDPT -> one PD of 2 MiB
pages per GiB of discovered RAM, PDs drawn from a
64-entry pool (a documented 64 GiB cap; the pool is RAM
not image bytes, but `_end` must stay below the 0x80000
EBDA line). GiB 3 is the pc machine's PCI/MMIO hole and
gets no RAM blocks — write-back-mapping flash or the
IOAPIC is a latent bug. The kernel map is
supervisor-only; kernel-image and device mappings are
GLOBAL (CR4.PGE) so they survive task switches — and the
hard rule that makes that safe is that no global entry
may cover any VA a task can map user-visible (pstart is
rounded up to the 2 MiB block so no user page shares a
global block). `vm_task` builds a per-task PML4 copy
whose only user-visible leaves are that task's pages:
U/S is ANDed across levels, so user bits go only on the
task's own path and copied kernel levels stay protected
for free. The ownership test for copy-on-walk needs no
bookkeeping: kernel tables live in `.bss` below pstart,
task tables are pmm pages at or above it. Since M40 the
general mapper is `vm_umapv(root, va, pa, flags)` —
`vm_umap` is its va==pa shim — and the walk handles
three intermediate-entry cases: present table (copy if
kernel-owned), present block (split to the next level),
and non-present (hang a fresh zeroed table, `vm_tnew` —
the normal case above the identity map, where user
programs live at UBASE). `vm_free` walks a dead task's
tree freeing only task-owned pages — and never 4 KiB
leaves, which is why code pages are freed by hand in
sched.s.

### arch/arm64/vm.s

The same design in VMSAv8 terms: identity map with 1 GiB
L1 blocks from one `.bss` table — L1[0] is a device
block (PL011, GIC), each RAM GiB a write-back EL1-only
block, the first RAM GiB through an L2 table of 2 MiB
blocks ready to split. 4 KiB granule, T0SZ=25 (39-bit
VA), TTBR1 disabled, IPS 40-bit; turning the MMU on
turns the caches on. Instead of global bits, user leaves
and task-table fills carry nG and each task's TTBR0
carries its ASID (= slot index), so switches need no TLB
flush at all. User code pages are EL0-RO+exec, dodging
the VMSAv8 rule that an EL0-writable page is EL1-PXN.
The per-level dispatch is `vm_lvl`
(invalid/block/table -> vm_tnew/vm_bsplit/vm_tcopy),
with the same below/above-pstart ownership test.
Secondaries replay this MMU setup before touching any
exclusive (ldxr/stxr is only reliable on cacheable
mappings). One ISA quirk recorded here: ADD immediates
are 12-bit, so GiB-stepped cursors ride a register.

## Physical memory

**TL;DR:** A bitmap that hands out and takes back 4 KiB
pages of RAM, with a used-page counter that doubles as
the proof that task teardown leaks nothing.

### arch/amd64/pmm.s, arch/arm64/pmm.s

A bitmap page allocator over the discovered region: the
bitmap sits at the region start with its own pages
pre-marked used. amd64 rounds `pstart` up to the 2 MiB
block (the TLB global policy above); arm64 skips the
region's first 2 MiB (DTB at RAM base, kernel at
+0x80000). It is single-caller by contract — only the
BSP main thread (init, reap, respawn, shell) — which is
why `pmm_used` is an unlocked counter, and that counter
doubles as the reaper's accounting proof: after a task
is torn down, pmm_used must equal the pre-task baseline
or REAP/EXIT report nothing. pmm pages are NOT zeroed
on alloc; every consumer zeroes what it needs.

## User mode and syscalls

**TL;DR:** How unprivileged code runs and asks the
kernel for things: seven numbered system calls, two
entry mechanisms on amd64, and a containment path so a
faulting or exiting user task dies cleanly.

### arch/amd64/user.s

Installs the kernel's own GDT (freeing the kernel from
the boot sector's), one TSS per CPU (ltr marks a
descriptor busy, so 4 CPUs need 4 descriptors), and two
syscall paths with one ABI (nr %rax, arg %rdi, second
arg %rsi): the `int $0x30` gate (DPL3 patched into the
gate type after idt_set; the CPU loads RSP0 from the
TSS) and the syscall/sysret fast path — STAR picks
kernel CS 0x08 and the sysret CS/SS pair from base 0x10
(the GDT order was laid out for exactly this), LSTAR
enters syscall_entry, SFMASK clears IF so the
swapgs-to-kernel-rsp window is interrupt-free;
KERNEL_GS_BASE points at a per-CPU slot holding rsp0.
Syscalls 1 (getticks) and 2 (mark) run on either path;
3-7 (exit, sleep, send, recv, putc) are gate-only —
dying or printing on the fast path would run on the
USER stack with GS swapped. The gate's 4-7 dispatch
lives in a `sys_slow` tail (the 40-line function rule).
`ufault` is where any ring-3 exception lands: print the
ISOL line once, then the task dies via `udie` —
sched_exit (slot -> ZOMBIE, no SP save) and a jump into
the irq stub's exported resume tail to run the next
picked frame; the dying kstack is freed later by the
reaper, never by the code standing on it. user_load
copies the built-in demo loops onto the shared blob
page.

### arch/arm64/user.s

The same roles at EL0/EL1: user_load + `ucache` (dc
cvau + ic iallu + isb — D/I coherence before any page
runs at EL0, also used by fs_load), el0_sync -> sys_call
dispatch on x8 with the identical numbering and the same
gate-only rule for 3-7 (svc is the only entry, so the
rule is natural), ufault/udie with the same
ZOMBIE-then-resume shape, and SP_EL0/SP_EL1 living in
the saved frame rather than a TSS.

## Scheduler, tasks, IPC

**TL;DR:** Seven task slots, round-robin, preemptive, on
all CPUs at once. Tasks can sleep, exchange one-word
messages, exit, and be fully torn down afterwards with
every page accounted for.

### arch/amd64/sched.s, arch/arm64/sched.s

The largest files, and the heart of the system. One
global table of seven slots (0 = kernel main, 1-3 = user
tasks, 4-6 = AP idle contexts), states FREE/READY/
RUNNING/ZOMBIE/WAITING, one spinlock (`slock`); per-task
state is exactly one saved stack pointer. Every CPU runs
`sched_pick` from its own timer tick: the tick stub
saves a full frame (15 GPRs + iretq frame on amd64; a
272-byte x0-x30 + ELR + SPSR + SP_EL0 frame on arm64),
sched_pick saves the old slot's SP, scans round-robin
for a READY slot (promoting expired WAITING sleepers in
place as it scans), and the stub resumes the picked
frame. New tasks are born as seeded stacks shaped
exactly like that frame (`seed`/`mktask`). The old slot
stays LOCKED until the picking CPU is off its stack —
marking it READY early lets another CPU resume a frame
the first CPU is still executing on. `mktask` builds a
task from (slot, entry, seed, code page-or-list, count):
it clears the sleep/mailbox state, records the code
pages (`mkrec` -> task_ucode/task_ucnt), allocates the
user stack, has vm_task build the address space, and
seeds the kstack. Sleep (syscall 4) is lazy: the handler
only stores a wake tick and a park-me flag; the task
parks at its NEXT tick, because only the tick path
builds a resumable frame. IPC (5/6) is a one-word
mailbox per slot: recv returns the word or arms the
park; send stores and wakes by zeroing the wake tick —
the pick scan's expiry promotion IS the wakeup; both
ends take slot_lock or a send racing recv's empty-check
is a lost wakeup. Teardown: `sched_exit` (ZOMBIE, no
save) + the reaper on the main thread — `zwait`, a TLB
flush (amd64 `tlb_shoot`: CR3 reload + fixed-vector
0x21 IPI to all-excluding-self with a bounded wait for
acks; arm64: tlbi by ASID inside reap_free), then
`reap_free`: vm_free the table tree, hand-free the
stacks and the task's ucnt code pages (vm_free never
frees leaves; the ucnt=0 blob page is shared and
survives), slot -> FREE, and return the pmm_used
accounting verdict. `prun` (load-run-wait-reap one disk
program in slot 3) and the check routines live here
too: mp_check (user code ran on all CPUs), sleep_check,
ipc_check, exec_check (probe.bin's mark + hello.bin's
output + big.bin's page-2 print, each reaped clean).

## SMP bring-up

**TL;DR:** Waking the other CPU cores and getting each
one into the shared scheduler — a real-mode trampoline
on amd64, a firmware call (PSCI) on arm64.

### arch/amd64/smp.s

Copies the trampoline below 1 MiB, then wakes each
MADT-discovered AP (at most 3 — there are 3 idle slots)
with INIT+SIPI+SIPI through the LAPIC ICR, one at a
time so the single mailbox stack slot is race-free.
Each AP climbs on the BSP's tables, takes the kernel
GDT/IDT and its own TSS, replays CR4.PGE, starts its
LAPIC timer from the BSP's calibration, and idles with
IRQs on — the shared scheduler captures it at its first
tick. Degrades gracefully at -smp 1.

### arch/arm64/smp.s

PSCI CPU_ON through the DTB-named conduit (hvc on QEMU
virt) for each discovered MPIDR, the context-id carrying
the new stack. Secondaries enter EL1 MMU-off, replay the
BSP's MMU setup BEFORE any exclusive access, rerun
trap_init+irq_init (GICC and the PPI enable bits are
banked per CPU), and idle in wfi.

## Storage

**TL;DR:** A virtual disk (virtio) read one 512-byte
sector at a time, with a tar archive on it serving as a
read-only filesystem.

### arch/amd64/blk.s, arch/arm64/blk.s

virtio-blk over the LEGACY interfaces QEMU 8.2 exposes
by default: the transitional PCI device's BAR0 I/O-port
register block on amd64, the Version-1 MMIO transport on
arm64. One legacy split virtqueue in `.bss` (sized for
queue 256 — legacy PCI cannot shrink the device's queue;
avail/used indices are zeroed explicitly because `.bss`
is not zeroed at load), polled, single caller, one
request in flight: `blk_read` posts a 3-descriptor chain
(header / 512-byte data into `blk_buf` / status), kicks,
polls used.idx with a tick bound, and returns the status
byte — reads past capacity return the device's IOERR,
which prove uses as a negative test. amd64 needs no
barriers (TSO, and OUT serialises); arm64 `dc civac`s
every ring and buffer line around each request and
inside the poll loop — a no-op under TCG, required for
real DMA.

### arch/amd64/fs.s, arch/arm64/fs.s

A read-only POSIX ustar "filesystem": 512-byte headers
(name at 0, size as octal text at 124, magic "ustar" at
257), data in the following blocks, archive ended by a
zero block. There is no index — every operation is a
fresh sequential walk over blk_read, bounded by the zero
block, a read error, or the device's IOERR past
capacity, so corrupt images terminate. `fs_find` walks
to a name; `ls` and `cat` are the shell commands
(`fs_put` translates LF->CRLF for the serial console);
`fs_check` cats boot.txt, whose CONTENT is the
"PYROXENE FS OK" line — editing fs/boot.txt breaks the
smoke test by design. `fs_load` is the program loader:
find the file, cap at 16 KiB, allocate up to 4 pmm
pages into the static `plist` (each zeroed first),
copy whole sectors in (dst = plist[s/8] + (s%8)*512 —
ustar's zero padding makes whole-sector copies safe),
ucache every page on arm64, unwind all allocations on
any failure, and return the page count (0 = fail). BSP
main thread only, by the blk + pmm contracts.

## Shell

**TL;DR:** A command prompt over serial for poking at
the machine: inspect memory, read sectors, list and show
files, start, kill and run programs. It is also how the
test harness drives the system.

### arch/amd64/shell.s, arch/arm64/shell.s

A serial monitor on the IRQ-fed RX ring: polled
con_getc, echo, CR ends the line, DEL/BS edits.
Dispatch walks `ctab` ((word, handler) pairs); `word_is`
leaves the cursor on the arguments, `parse_hex` consumes
one hex number. Commands: help, ticks, date, mem,
peek/poke (arbitrary hex addresses — prove drives a
>4 GiB roundtrip through them), read <sector>, ls,
cat <file>, ps, kill <slot>, spawn <sel>, run <file>,
send <slot> <val>, and trap — which raises the
deliberate int3/brk and ends the session with the dump,
the smoke test's exit path. `kill` flips only
READY/WAITING targets to ZOMBIE under slock (with one
bounded retry for a RUNNING target), then flushes and
frees through the same reap path as the boot-time
reaper. `run` sweeps ZOMBIE riders first (`zsweep` — a
voluntarily exited program pins its slot until reaped),
finds the FREE slot BEFORE loading (load-first would
leak the pages), fs_loads, and starts the task via
`spawn_go`, the tail shared with spawn. The shell runs
on the BSP main thread, so all of this keeps the
single-caller contracts.

## User programs (the disk binaries)

**TL;DR:** Four tiny programs that live on the disk, not
in the kernel. Each exists to prove one loader feature;
one is deliberately too big so refusal can be tested.

### arch/*/probe.s, hello.s, big.s (+ fat.bin)

Standalone flat binaries, linked at UBASE against
uprog.ld, objcopy'd, and tarred into fs.img. They are
the exec subsystem's test riders:

- `probe.bin` (~20 B): mark(2) then exit — proves
  LOADED code ran (a counter only it increments) and
  that the reap accounting balances.
- `hello.bin` (~56 B): prints "PYROXENE HELLO OK" one
  char at a time through putc, then exits — proves the
  console syscall end to end.
- `big.bin` (~4.6 KiB): the entry jump clears a page of
  `.fill` padding so the print loop executes on the
  SECOND page at UBASE+4096 — a physical frame nowhere
  near the first — proving multi-page mapping by
  running on it.
- `fat.bin` (17408 B, generated by the Makefile from
  /dev/zero): over the 16 KiB cap; `run fat.bin`
  answering `?` is the oversize negative test.

All are PC-relative, which also means they work across
page boundaries: VAs are contiguous at UBASE even where
the physical frames are not.

## Test harness

**TL;DR:** Two scripts that boot the OS in QEMU and fail
loudly unless every feature prints its proof line — the
project's substitute for unit tests.

### scripts/smoke.sh

The regression gate: four boots (BIOS amd64, Image
arm64, UEFI both), each asserted against the full
feature checklist — every PYROXENE proof line must
appear. QEMU never exits on a halted guest, so the
script polls the live serial log, feeds `trap\r` on
stdin once the prompt shows (bytes sent before con_init
die in the UART init's FIFO clear — the feed is
prompt-triggered, not sleep-timed), asserts the TRAP
dump, and kills QEMU.

### scripts/prove.sh

The deeper proving harness, 28 checks in four groups:
static proofs (artifact sizes and style rules — the
70-column limit; archive contents per tar listing);
a boot matrix (512M/3G/6G RAM, -smp 1 and 2, a forced
gic-version=3 run — the GIC line names which path ran
so assertions prove WHICH); shell-driven property tests
(a >4 GiB poke/peek roundtrip computed from the guest's
own output, kill/spawn lifecycle, send ok/busy/bad-slot
where exactly one answers SENT, run hello.bin and run
big.bin asserting each line appears at least twice —
boot check plus shell run — ls lines for every file);
and exact-fault negative tests (run nosuch and run
fat.bin -> `?`, a read past capacity -> IOERR). Hard-won
harness rules live here: feeder greps anchor on full
proof lines (a bare " c=" once matched the wrong line),
checkers compare the fail counter before and after
(a checker that prints PASS after a failed assertion is
a hole), and the gate never pipes prove through grep —
that masks the exit code.

### fs/

The two seed files for fs.img: `boot.txt`, whose content
is the "PYROXENE FS OK" proof line (cat'ed at boot by
fs_check), and `hello.txt`, a second file so ls/cat have
a non-proof target.

## Glossary

- **ASID** — Address Space ID: a tag arm64 attaches to
  TLB entries so each task's translations coexist and no
  flush is needed on a task switch.
- **Blob page** — the single shared read-only page
  holding the built-in demo task loops; every built-in
  task maps the same one, so it is never freed.
- **.bss** — the section for zero-initialised data. It
  occupies no bytes in a flat binary image, so anything
  in it must be zeroed at runtime before use.
- **BSP / AP** — Bootstrap Processor (the CPU the
  firmware starts) and Application Processors (the rest,
  woken later by the BSP).
- **DTB / FDT** — Device Tree Blob / Flattened Device
  Tree: the data structure ARM firmware passes to the
  kernel describing the hardware (device addresses,
  interrupt numbers, CPUs). arm64's substitute for
  ACPI and PCI discovery.
- **E820** — the BIOS call (and resulting table) listing
  which physical address ranges are usable RAM; the UEFI
  path translates its own map into the same format.
- **EL0 / EL1** — ARM exception levels: EL0 is
  unprivileged user mode, EL1 is the kernel. The x86
  equivalents are ring 3 and ring 0.
- **ESR / ELR** — arm64's fault registers: Exception
  Syndrome (what happened) and Exception Link (where).
- **Flat binary** — a program reduced to raw bytes by
  llvm-objcopy, no ELF headers; it is loaded by copying
  it to its address and jumping there.
- **GDT / IDT / TSS** — x86 tables: segment descriptors,
  interrupt vectors, and per-CPU task state (which holds
  the kernel stack pointer used on ring 3 -> 0 entry).
- **GIC (GICD/GICC/GICR)** — ARM's Generic Interrupt
  Controller: the Distributor routes interrupts, the CPU
  interface acknowledges them, the per-CPU
  Redistributor is v3's extra layer.
- **Global page** — an amd64 TLB entry marked to survive
  task switches (CR4.PGE); only kernel mappings may ever
  be global here, by hard rule.
- **Identity map** — page tables where virtual address
  equals physical address; the kernel's view of RAM.
- **IPI** — Inter-Processor Interrupt: one CPU
  interrupting another (used here for TLB shootdown).
- **ISR** — Interrupt Service Routine: the code that
  runs when an interrupt fires.
- **LAPIC / PIC** — x86 interrupt controllers: the
  per-CPU Local APIC (modern; contains the timer) and
  the legacy 8259 PIC pair (kept masked, except one
  wire borrowed for serial input).
- **MMIO** — memory-mapped I/O: device registers
  accessed as memory addresses (and never cached).
- **OVMF / AAVMF** — the open-source UEFI firmware
  images QEMU uses for x86 and ARM respectively.
- **PA / VA** — physical address / virtual address.
- **PC-relative** — code that addresses its own data
  relative to the program counter, so it runs correctly
  wherever it is loaded.
- **PMM** — physical memory manager: the bitmap page
  allocator in pmm.s.
- **Proof line** — a "PYROXENE <X> OK" string printed
  only when feature X demonstrably worked during this
  boot; the harness asserts every one.
- **PSCI** — ARM's standard firmware interface for CPU
  power control; CPU_ON is how secondary cores start.
- **QEMU / TCG** — the machine emulator the OS is
  developed against, and its software-emulation mode —
  more forgiving than real hardware, hence the recurring
  "real hardware will not" notes.
- **Reap** — tearing down a dead task: freeing its page
  tables, stacks and code pages and checking that the
  allocator's used count returns to its baseline.
- **Ring 0 / ring 3** — x86 privilege levels: kernel and
  user (see EL0/EL1 for the ARM names).
- **SPSC ring** — single-producer single-consumer ring
  buffer: safe with exactly one writer and one reader
  and no lock.
- **Spinlock** — a lock acquired by retrying an atomic
  operation in a loop; here only ever taken with
  interrupts off, to make deadlock impossible.
- **Syscall gate vs fast path** — the two amd64 syscall
  entries: the int 0x30 gate (slower, switches to the
  kernel stack, safe for everything) and syscall/sysret
  (faster, stays on the user stack — only the simple
  calls are allowed to use it).
- **TLB** — Translation Lookaside Buffer: the CPU's
  cache of page-table lookups. Entries left over from a
  dead task must be flushed (by IPI shootdown on amd64,
  by ASID invalidate on arm64).
- **UEFI / PE** — modern firmware and the
  Windows-derived executable format it boots.
- **ustar** — the POSIX tar archive format: one 512-byte
  header block per file, data in the following blocks.
  Used here as the (read-only) filesystem.
- **virtio / virtqueue** — the paravirtual device
  standard QEMU exposes, and its shared-memory
  descriptor ring through which requests are posted.
- **Zombie** — a task that has died but whose resources
  are not yet reaped; its slot is held until the reaper
  runs.
