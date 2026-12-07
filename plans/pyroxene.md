# Pyroxene plan (live)

Forward work only. Landed work: `BOOTSTRAP.md` §2.

## Next

1. Exception handling
   - amd64/x86: IDT, fault handlers that dump vector +
     error code to serial.
   - arm64: EL1 vector table, ESR/ELR dump on sync fault.
2. Common console layer: one klog API per arch backing
   banner/panic output.
3. Memory discovery: E820 via BIOS (collected in real mode,
   handed to kernel); DTB memory node parse on arm64 virt.
4. Physical page allocator over the discovered map.

## Later

- UEFI boot path for amd64/arm64 real hardware (IP-KVM);
  BIOS path stays for QEMU x86.
- Keyboard/input and a tiny monitor shell over serial.
- Real-hardware serial expectations: document IP-KVM setup
  when hardware arrives.

## Handoff

Anticipated handoff break after each numbered item lands;
remind the user to start a fresh session with a handoff
prompt once the chat exceeds ~30 responses.
