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

# check NAME BANNER CMD... — polls for the trap line (it
# prints last), then asserts banner AND trap dump.
check() {
	local name=$1 banner=$2 trap="PYROXENE TRAP"
	shift 2
	"$@" > "$out/$name.log" 2>&1 &
	local pid=$!
	local i
	for i in $(seq 1 100); do
		grep -q "$trap" "$out/$name.log" && break
		kill -0 "$pid" 2>/dev/null || break
		sleep 0.1
	done
	kill "$pid" 2>/dev/null
	wait "$pid" 2>/dev/null
	if grep -q "$banner" "$out/$name.log" &&
	   grep -q "$trap" "$out/$name.log"; then
		echo "PASS $name: $(grep "$trap" "$out/$name.log")"
	else
		echo "FAIL $name: missing banner or trap line:"
		sed 's/^/    /' "$out/$name.log"
		fail=1
	fi
}

check x86 "PYROXENE X86 BOOT OK" \
	qemu-system-i386 -display none -serial stdio \
	-no-reboot -drive format=raw,file=build/x86/os.img

check amd64 "PYROXENE AMD64 BOOT OK" \
	qemu-system-x86_64 -display none -serial stdio \
	-no-reboot -drive format=raw,file=build/amd64/os.img

check arm64 "PYROXENE ARM64 BOOT OK" \
	qemu-system-aarch64 -M virt -cpu cortex-a57 \
	-display none -serial stdio \
	-kernel build/arm64/kernel.elf

exit $fail
