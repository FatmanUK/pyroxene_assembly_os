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
# WANTS is set per arch below (x86 stays uniprocessor and
# has no SMP line).
BASE=("PYROXENE MEM" "PYROXENE VM OK" "REUSE OK" \
	"PYROXENE TICK OK" "PYROXENE USER OK" \
	"PYROXENE SCHED OK" "pyx>" "PYROXENE TRAP")

# check NAME BANNER CMD... — feeds 'trap' to the shell on
# stdin after boot (delayed: bytes sent before the x86
# UART init would be wiped by its FIFO clear), driving the
# RX path, parser and trap dump on every run.
check() {
	local name=$1 banner=$2 last="PYROXENE TRAP"
	shift 2
	( sleep 2; printf 'trap\r' ) | \
		"$@" > "$out/$name.log" 2>&1 &
	local pid=$!
	local i w missing=""
	for i in $(seq 1 100); do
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

WANTS=("${BASE[@]}")
check x86 "PYROXENE X86 BOOT OK" \
	qemu-system-i386 -display none -serial stdio \
	-no-reboot -drive format=raw,file=build/x86/os.img

WANTS=("${BASE[@]}" "PYROXENE SMP x4 OK")
check amd64 "PYROXENE AMD64 BOOT OK" \
	qemu-system-x86_64 -smp 4 -display none -serial stdio \
	-no-reboot -drive format=raw,file=build/amd64/os.img

check arm64 "PYROXENE ARM64 BOOT OK" \
	qemu-system-aarch64 -M virt -cpu cortex-a57 -smp 4 \
	-display none -serial stdio \
	-kernel build/arm64/kernel.bin

exit $fail
