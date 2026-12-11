#!/usr/bin/env bash
# Pyroxene smoke test: boot every arch in QEMU and check
# that the kernel's banner arrives on the serial port.
# QEMU never exits on hlt/wfe, so each run is polled for
# the banner and then killed.

set -u
cd "$(dirname "$0")/.."

out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
fail=0

# Every boot must emit the banner plus each of these, in
# any order; the TRAP line prints last and ends the poll.
# WANTS is set per arch below.
BASE=("PYROXENE MEM" "PYROXENE VM OK" "REUSE OK" \
	"PYROXENE TICK OK" "PYROXENE USER OK" \
	"PYROXENE ISOL OK" "PYROXENE SCHED OK" \
	"PYROXENE REAP OK" "PYROXENE RESPAWN OK" \
	"PYROXENE EXIT OK" "PYROXENE SLEEP OK" \
	"PYROXENE IPC OK" "PYROXENE RX OK" \
	"PYROXENE EXEC OK" "PYROXENE HELLO OK" \
	"PYROXENE BIG OK" \
	"PYROXENE DISK OK" "PYROXENE WBLK OK" \
	"PYROXENE FS OK" "PYROXENE PUT OK" \
	"PYROXENE DATE 2" \
	"pyx>" "PYROXENE TRAP")

# check NAME BANNER CMD... — feeds 'trap' to the shell on
# stdin once the prompt shows in the log (bytes sent before
# the UART init would be wiped by its FIFO clear, and UEFI
# firmware takes seconds to reach the kernel), driving the
# RX path, parser and trap dump on every run.
check() {
	local name=$1 banner=$2 last="PYROXENE TRAP"
	shift 2
	( for i in $(seq 1 300); do
		grep -q "pyx>" "$out/$name.log" 2>/dev/null \
			&& break
		sleep 0.2
	  done
	  sleep 0.2; printf 'trap\r' ) | \
		"$@" > "$out/$name.log" 2>&1 &
	local pid=$!
	local i w missing=""
	for i in $(seq 1 600); do
		grep -q "$last" "$out/$name.log" && break
		kill -0 "$pid" 2>/dev/null || break
		sleep 0.1
	done
	kill "$pid" 2>/dev/null
	wait "$pid" 2>/dev/null
	for w in "$banner" "${WANTS[@]}"; do
		grep -q "$w" "$out/$name.log" ||
			missing="$missing '$w'"
	done
	if [ -z "$missing" ]; then
		echo "PASS $name"
		sed 's/^/    /' "$out/$name.log"
	else
		echo "FAIL $name: missing$missing; log:"
		sed 's/^/    /' "$out/$name.log"
		fail=1
	fi
}

# the virtio disk's exact capacity, computed per image;
# the m= marker proves the MODERN transport ran (M45 —
# amd64 now; arm64 keeps the legacy line until M46)
blk() { printf 'PYROXENE BLK %016x' \
	$(( $(stat -c %s "$1") / 512 )); }
blkm() { printf 'PYROXENE BLK m=%016x' \
	$(( $(stat -c %s "$1") / 512 )); }
# snapshot=on: the guest writes (M41); boots must never
# dirty the build artifact
VBLK_AMD="-drive format=raw,file=build/amd64/fs.img,if=none,id=fs0,snapshot=on"
VBLK_AMD="$VBLK_AMD -device virtio-blk-pci,drive=fs0"
VBLK_A64="-drive format=raw,file=build/arm64/fs.img,if=none,id=fs0,snapshot=on"
VBLK_A64="$VBLK_A64 -device virtio-blk-device,drive=fs0"

MP4=("PYROXENE SMP x4 OK" "PYROXENE MP x4 OK")
# amd64 asserts the reaper's shootdown full ack alongside
# the PGE line.
AMD=("PYROXENE TLB PGE OK" "PYROXENE SHOOT OK" \
	"PYROXENE CPUS 4" "$(blkm build/amd64/fs.img)")
# arm64 asserts the DTB discovery with QEMU virt's exact
# values alongside the ASID line.
A64=("PYROXENE TLB ASID OK" "PYROXENE CPUS 4" \
	"PYROXENE DTB UART base=0000000009000000 clk=00000000016e3600" \
	"PYROXENE DTB GIC d=0000000008000000 c=0000000008010000" \
	"$(blk build/arm64/fs.img)")

WANTS=("${BASE[@]}" "${MP4[@]}" "${AMD[@]}")
check amd64 "PYROXENE AMD64 BOOT OK" \
	qemu-system-x86_64 -smp 4 -display none -serial stdio \
	-no-reboot -drive format=raw,file=build/amd64/os.img \
	$VBLK_AMD

WANTS=("${BASE[@]}" "${MP4[@]}" "${A64[@]}")
check arm64 "PYROXENE ARM64 BOOT OK" \
	qemu-system-aarch64 -M virt -cpu cortex-a57 -smp 4 \
	-display none -serial stdio \
	-kernel build/arm64/kernel.bin $VBLK_A64

WANTS=("${BASE[@]}" "${MP4[@]}" "${AMD[@]}")
check uefi-amd64 "PYROXENE AMD64 BOOT OK" \
	qemu-system-x86_64 -smp 4 -display none -serial stdio \
	-no-reboot \
	-drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd \
	-drive if=pflash,format=raw,file=build/amd64/OVMF_VARS.fd \
	-drive format=raw,file=fat:rw:build/amd64/esp \
	$VBLK_AMD

WANTS=("${BASE[@]}" "${MP4[@]}" "${A64[@]}")
check uefi-arm64 "PYROXENE ARM64 BOOT OK" \
	qemu-system-aarch64 -M virt,acpi=off -cpu cortex-a57 \
	-smp 4 -display none -serial stdio \
	-bios /usr/share/qemu-efi-aarch64/QEMU_EFI.fd \
	-drive format=raw,file=fat:rw:build/arm64/esp \
	$VBLK_A64

exit $fail
