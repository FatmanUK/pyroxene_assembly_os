#!/usr/bin/env bash
# Pyroxene proving harness: deterministic assertions beyond
# the smoke test's happy path. Four layers: static proofs
# over the built artifacts and sources, a boot matrix (RAM
# sizes and CPU counts across BIOS and UEFI), shell-driven
# property tests (tick monotonicity, poke/peek roundtrip,
# kernel text vs the ELF bytes), and negative tests (an
# unmapped access must produce the exact trap dump, not
# silence). A harness proves only the invariants it checks;
# grow it with every feature.

set -u
cd "$(dirname "$0")/.."

out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
fail=0
log=""

bad() { echo "FAIL $1"; fail=1; }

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

# ---------------- static proofs ---------------------------

st() { stat -c %s "$1"; }
hx() { od -A n -t x1 -j "$2" -N "$3" "$1" | tr -d ' \n'; }

static_checks() {
	local f viol e pre=$fail
	f=build/amd64/boot.bin
	[ "$(st $f)" = 512 ] || bad "$f: not 512 bytes"
	[ "$(hx $f 510 2)" = 55aa ] || bad "$f: no 0xaa55"
	f=build/amd64/os.img
	[ "$(st $f)" = 16896 ] || bad "$f: image size"
	# budget guards: os.img's truncate silently CUTS an
	# oversize kernel (32-sector BIOS read area), and
	# nothing else enforces the 0x80000 EBDA line
	f=build/amd64/kernel.bin
	[ "$(st $f)" -le 16384 ] || \
		bad "$f: exceeds the 32-sector kernel area"
	e=$(nm build/amd64/kernel.elf | \
		awk '$2 == "B" && $3 == "_end" { print $1 }')
	[ -n "$e" ] || bad "kernel.elf: no _end symbol"
	[ "$((16#$e))" -lt "$((0x80000))" ] || \
		bad "amd64 _end 0x$e: above the EBDA line"
	f=build/arm64/kernel.bin
	[ "$(hx $f 0 2)" = 4d5a ] || bad "$f: no MZ"
	[ "$(hx $f 56 4)" = 41524d64 ] || bad "$f: no ARM64"
	for f in build/amd64/esp/EFI/BOOT/BOOTX64.EFI \
		build/arm64/esp/EFI/BOOT/BOOTAA64.EFI; do
		llvm-readobj --file-headers "$f" > "$out/pe" \
			2>&1 || bad "$f: PE unparsable"
		grep -q 'Subsystem.*EFI_APPLICATION' "$out/pe" \
			|| bad "$f: not an EFI application"
	done
	# the data disk: a real ustar archive, sector-sized
	for f in build/amd64/fs.img build/arm64/fs.img; do
		tar -tf "$f" > "$out/tar" 2>&1 || \
			bad "$f: not a tar archive"
		grep -qx 'boot.txt' "$out/tar" || \
			bad "$f: boot.txt missing"
		grep -qx 'hello.txt' "$out/tar" || \
			bad "$f: hello.txt missing"
		grep -qx 'probe.bin' "$out/tar" || \
			bad "$f: probe.bin missing"
		grep -qx 'hello.bin' "$out/tar" || \
			bad "$f: hello.bin missing"
		grep -qx 'big.bin' "$out/tar" || \
			bad "$f: big.bin missing"
		grep -qx 'fat.bin' "$out/tar" || \
			bad "$f: fat.bin missing"
		[ "$(st $f)" = 61440 ] || \
			bad "$f: not the 120-sector image"
	done
	# style: <=70 columns at 8-char tabs; string lines and
	# comment-only lines are exempt (RULES.md)
	viol=$(for f in arch/*/*.s arch/*.ld; do
		expand -t8 "$f" | awk -v F="$f" \
		'length > 70 && !/"/ && $1 !~ /^(\/[*\/]|\*)/ \
			{ print F ":" FNR }'
	done)
	[ -z "$viol" ] || bad "columns: $viol"
	# PASS only if nothing above failed (the fail-counter
	# lesson: a checker must not print PASS past a bad)
	[ "$pre" = "$fail" ] && echo "PASS static"
}

# ---------------- boot driving ----------------------------

wait_prompt() {
	local i
	for i in $(seq 1 300); do
		grep -q "pyx>" "$log" 2>/dev/null && return 0
		sleep 0.2
	done
	return 1
}

feed_trap() {
	wait_prompt || return
	sleep 0.2
	printf 'trap\r'
}

# run NAME FEEDER QEMU... — FEEDER's stdout is the guest's
# stdin; it can read $log for cues. Ends when the trap dump
# shows or QEMU dies.
run() {
	local name=$1 feeder=$2
	shift 2
	log="$out/$name.log"
	: > "$log"
	( $feeder ) | "$@" > "$log" 2>&1 &
	local pid=$! i
	for i in $(seq 1 600); do
		grep -q "PYROXENE TRAP" "$log" && break
		kill -0 "$pid" 2>/dev/null || break
		sleep 0.1
	done
	kill "$pid" 2>/dev/null
	wait "$pid" 2>/dev/null
}

chk() {			# chk NAME WANT... against its log
	local name=$1 w missing=""
	shift
	for w in "$@"; do
		grep -q "$w" "$out/$name.log" || \
			missing="$missing '$w'"
	done
	if [ -z "$missing" ]; then
		echo "PASS $name"
	else
		bad "$name: missing$missing"
	fi
}

# the virtio data disk rides on every boot. snapshot=on:
# the guest writes (M41); only the persist group boots a
# real copy, everything else must never dirty the
# artifact (the fs.img rule would not rebuild it)
V_AMD="-drive format=raw,file=build/amd64/fs.img,if=none,id=fs0,snapshot=on \
	-device virtio-blk-pci,drive=fs0"
V_A64="-drive format=raw,file=build/arm64/fs.img,if=none,id=fs0,snapshot=on \
	-device virtio-blk-device,drive=fs0 \
	-global virtio-mmio.force-legacy=false"

Q_A64="qemu-system-x86_64 -display none -serial stdio \
	-no-reboot -drive format=raw,file=build/amd64/os.img \
	$V_AMD"
Q_ARM="qemu-system-aarch64 -M virt -cpu cortex-a57 \
	-display none -serial stdio \
	-kernel build/arm64/kernel.bin $V_A64"
Q_ARM3="qemu-system-aarch64 -M virt,gic-version=3 \
	-cpu cortex-a57 -display none -serial stdio \
	-kernel build/arm64/kernel.bin $V_A64"
Q_UA64="qemu-system-x86_64 -display none -serial stdio \
	-no-reboot -drive \
	if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd \
	-drive if=pflash,format=raw,file=build/amd64/OVMF_VARS.fd \
	-drive format=raw,file=fat:rw:build/amd64/esp $V_AMD"
Q_UARM="qemu-system-aarch64 -M virt,acpi=off -cpu cortex-a57 \
	-display none -serial stdio \
	-bios /usr/share/qemu-efi-aarch64/QEMU_EFI.fd \
	-drive format=raw,file=fat:rw:build/arm64/esp $V_A64"

# each CPU-count array also asserts the discovery line
MP4=("PYROXENE CPUS 4" "PYROXENE SMP x4 OK" \
	"PYROXENE MP x4 OK")
MP2=("PYROXENE CPUS 2" "PYROXENE SMP x2 OK" \
	"PYROXENE MP x2 OK")
MP1=("PYROXENE CPUS 1" "PYROXENE SMP x1 OK" \
	"PYROXENE MP x1 OK")
# the virtio disk's exact capacity, computed per image;
# the m= marker proves the MODERN transport ran (M45/46)
blkmline() { printf 'PYROXENE BLK m=%016x' \
	$(( $(stat -c %s "$1") / 512 )); }
# amd64 asserts the reaper's shootdown full ack alongside
# the PGE line.
AMD=("PYROXENE TLB PGE OK" "PYROXENE SHOOT OK" \
	"$(blkmline build/amd64/fs.img)")
# arm64 asserts the DTB discovery with QEMU virt's exact
# values alongside the ASID line.
A64=("PYROXENE TLB ASID OK" \
	"PYROXENE DTB UART base=0000000009000000 clk=00000000016e3600" \
	"PYROXENE DTB GIC d=0000000008000000 c=0000000008010000" \
	"$(blkmline build/arm64/fs.img)")
# gic-version=3: the r= line proves the sysreg path ran
A643=("PYROXENE TLB ASID OK" \
	"PYROXENE DTB UART base=0000000009000000 clk=00000000016e3600" \
	"PYROXENE DTB GIC d=0000000008000000 r=00000000080a0000" \
	"$(blkmline build/arm64/fs.img)")

matrix() {
	local m
	for m in 512M 3G; do
		run amd64-$m feed_trap $Q_A64 -smp 4 -m $m
		chk amd64-$m "${BASE[@]}" "${MP4[@]}" "${AMD[@]}"
		run arm64-$m feed_trap $Q_ARM -smp 4 -m $m
		chk arm64-$m "${BASE[@]}" "${MP4[@]}" "${A64[@]}"
	done
	# GICv3: the sysreg CPU-interface path end to end
	run arm64-gicv3 feed_trap $Q_ARM3 -smp 4
	chk arm64-gicv3 "${BASE[@]}" "${MP4[@]}" "${A643[@]}"
	# single CPU: bring-up AND scheduler must degrade
	run amd64-up feed_trap $Q_A64 -smp 1
	chk amd64-up "${BASE[@]}" "${MP1[@]}" "${AMD[@]}"
	run arm64-up feed_trap $Q_ARM -smp 1
	chk arm64-up "${BASE[@]}" "${MP1[@]}" "${A64[@]}"
	# two CPUs: the discovered list drives the wakes
	run amd64-smp2 feed_trap $Q_A64 -smp 2
	chk amd64-smp2 "${BASE[@]}" "${MP2[@]}" "${AMD[@]}"
	run arm64-smp2 feed_trap $Q_ARM -smp 2
	chk arm64-smp2 "${BASE[@]}" "${MP2[@]}" "${A64[@]}"
	# UEFI with non-default RAM
	run uefi-amd64-3G feed_trap $Q_UA64 -smp 4 -m 3G
	chk uefi-amd64-3G "${BASE[@]}" "${MP4[@]}" "${AMD[@]}"
	run uefi-arm64-3G feed_trap $Q_UARM -smp 4 -m 3G
	chk uefi-arm64-3G "${BASE[@]}" "${MP4[@]}" "${A64[@]}"
	# RAM above 4 GiB: pmm lives in the high region
	run amd64-6G feed_trap $Q_A64 -smp 4 -m 6G
	chk amd64-6G "${BASE[@]}" "${MP4[@]}" "${AMD[@]}"
	run arm64-6G feed_trap $Q_ARM -smp 4 -m 6G
	chk arm64-6G "${BASE[@]}" "${MP4[@]}" "${A64[@]}"
	# modern-ONLY device (1af4:1042, no legacy BAR0):
	# proves the 1042 match and, under OVMF, that the
	# BAR4 rewrite does real work (firmware parks the
	# BAR at 0xc000000000, above the identity map)
	V_AMDM="-drive format=raw,file=build/amd64/fs.img,if=none,id=fs0,snapshot=on \
		-device virtio-blk-pci,disable-legacy=on,drive=fs0"
	run amd64-mod feed_trap qemu-system-x86_64 \
		-display none -serial stdio -no-reboot \
		-drive format=raw,file=build/amd64/os.img \
		$V_AMDM -smp 4
	chk amd64-mod "${BASE[@]}" "${MP4[@]}" "${AMD[@]}"
	run uefi-amd64-mod feed_trap qemu-system-x86_64 \
		-display none -serial stdio -no-reboot \
		-drive \
		if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd \
		-drive if=pflash,format=raw,file=build/amd64/OVMF_VARS.fd \
		-drive format=raw,file=fat:rw:build/amd64/esp \
		$V_AMDM -smp 4
	chk uefi-amd64-mod "${BASE[@]}" "${MP4[@]}" \
		"${AMD[@]}"
	run uefi-amd64-6G feed_trap $Q_UA64 -smp 4 -m 6G
	chk uefi-amd64-6G "${BASE[@]}" "${MP4[@]}" "${AMD[@]}"
}

# ---------------- shell property tests --------------------

# ticks twice (monotonic), poke/peek roundtrip in free pmm
# space (64 pages past the PMM test's page c), peek of the
# kernel's first text bytes, then the deliberate trap.
feed_props() {
	wait_prompt || return
	sleep 0.2
	printf 'ticks\r'
	sleep 0.5
	printf 'ticks\r'
	sleep 0.3
	local c s
	# anchor to the PMM line: the DTB GIC line also
	# carries a bare c= field
	c=$(grep -a 'PYROXENE PMM' "$log" | \
		grep -ao 'c=[0-9a-f]*' | head -1 | cut -c3-)
	s=$(( 0x$c + 0x10000 ))
	printf 'poke %x deadbeef\r' $s
	sleep 0.3
	printf 'peek %x\r' $s
	sleep 0.3
	printf 'peek %s\r' "$KPEEK"
	sleep 0.3
	printf 'read 0\r'
	sleep 0.3
	printf 'read 1000000\r'
	sleep 0.3
	printf 'write 70 1122334455667788\r'
	sleep 0.3
	printf 'write 1000000 1\r'
	sleep 0.3
	printf 'ls\r'
	sleep 0.3
	printf 'cat hello.txt\r'
	sleep 0.3
	printf 'cat nosuch\r'
	sleep 0.3
	printf 'run hello.bin\r'
	sleep 0.5
	printf 'run big.bin\r'
	sleep 0.5
	printf 'run nosuch\r'
	sleep 0.3
	printf 'run fat.bin\r'
	sleep 0.3
	printf 'send 1 5\r'
	sleep 0.3
	printf 'send 1 6\r'
	sleep 0.3
	printf 'send 9 1\r'
	sleep 0.3
	# a 40-byte burst in one write: the IRQ RX ring must
	# carry it whole (the echo and the ? prove it)
	printf 'zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz\r'
	sleep 0.3
	printf 'trap\r'
}

vprops() {		# vprops NAME HEXWIDTH KERNEL.BIN
	local name=$1 w=$2 kbin=$3 exp
	local vals pre=$fail
	mapfile -t vals < <(grep -aoE "^[0-9a-f]{$w}" \
		"$out/$name.log")
	if [ "${#vals[@]}" -lt 4 ]; then
		bad "$name: expected 4 values, got ${#vals[@]}"
		return
	fi
	[ $((16#${vals[1]})) -gt $((16#${vals[0]})) ] || \
		bad "$name: ticks not monotonic"
	case ${vals[2]} in
	*deadbeef) ;;
	*) bad "$name: poke/peek roundtrip" ;;
	esac
	if [ "$w" = 8 ]; then
		exp=$(od -A n -t x4 -N 4 "$kbin" | tr -d ' ')
	else
		exp=$(od -A n -t x8 -N 8 "$kbin" | tr -d ' ')
	fi
	[ "${vals[3]}" = "$exp" ] || \
		bad "$name: kernel text readback"
	grep -q "PYROXENE TRAP" "$out/$name.log" || \
		bad "$name: no trap dump"
	[ "$fail" = "$pre" ] && echo "PASS $name"
}

feed_high() {			# poke/peek above 4 GiB
	wait_prompt || return
	sleep 0.2
	printf 'poke 140000000 cafef00d\r'
	sleep 0.3
	printf 'peek 140000000\r'
	sleep 0.3
	printf 'trap\r'
}

props() {
	KPEEK=8000
	run props-amd64 feed_props $Q_A64 -smp 4
	vprops props-amd64 16 build/amd64/kernel.bin
	KPEEK=40080000
	run props-arm64 feed_props $Q_ARM -smp 4
	vprops props-arm64 16 build/arm64/kernel.bin
	# disk roundtrip: sector 0 starts with the first
	# file's ustar name ("boot.txt" read back LE), and a
	# read past the capacity must fail, not hang or lie;
	# fs: ls lists the files (probe.bin's size is
	# per-arch: name only), cat round-trips hello.txt,
	# a missing name answers ?;
	# ipc: of three sends (ok, mailbox busy, bad slot)
	# exactly the first may say SENT
	local d
	for d in props-amd64 props-arm64; do
		[ "$(grep -ac 'PYROXENE SENT' \
			"$out/$d.log")" = 1 ] || \
			bad "$d: busy/bad send not refused"
		[ "$(grep -ac 'PYROXENE HELLO OK' \
			"$out/$d.log")" -ge 2 ] || \
			bad "$d: shell run printed no HELLO"
		[ "$(grep -ac 'PYROXENE BIG OK' \
			"$out/$d.log")" -ge 2 ] || \
			bad "$d: shell run printed no BIG"
		[ "$(grep -ac 'PYROXENE DISK ERR' \
			"$out/$d.log")" = 2 ] || \
			bad "$d: want exactly 2 DISK ERR (read+write)"
		chk $d "PYROXENE READ 7478742e746f6f62" \
			"PYROXENE WRITE OK" \
			"PYROXENE DISK ERR" \
			"boot.txt 000000000000000f" \
			"hello.txt 000000000000001e" \
			"probe.bin 00000000000000" \
			"hello.bin 00000000000000" \
			"big.bin 0000000000001" \
			"fat.bin 0000000000004400" \
			"note.txt 0000000000000010" \
			"PYROXENE SPAWNED" \
			"Hello from the Pyroxene disk." \
			"PYROXENE SENT" \
			"$(printf 'z%.0s' $(seq 40))" \
			"^?"
	done
	# amd64 roundtrip at 5 GiB (-m 6G: RAM 4-10 GiB)
	run high-amd64 feed_high $Q_A64 -smp 4 -m 6G
	chk high-amd64 "00000000cafef00d" "PYROXENE TRAP"
}

# ---------------- wall-clock time --------------------------

feed_time() {
	wait_prompt || return
	sleep 0.2
	printf 'date\r'
	sleep 0.3
	printf 'trap\r'
}

# -rtc base pins the clock: the boot line AND the shell's
# date must both print the exact civil date (the second
# line proves the command; minutes have :05 slack)
time_checks() {
	local d
	run time-amd64 feed_time $Q_A64 -smp 4 \
		-rtc base=2001-02-03T04:05:06
	run time-arm64 feed_time $Q_ARM -smp 4 \
		-rtc base=2001-02-03T04:05:06
	for d in time-amd64 time-arm64; do
		[ "$(grep -ac 'PYROXENE DATE' \
			"$out/$d.log")" -ge 2 ] || \
			bad "$d: no date from the shell"
		chk $d "PYROXENE DATE 2001-02-03 04:0"
	done
}

# ---------------- shell task control -----------------------

# kill a live task, respawn into the freed slot (cued by
# the KILLED/SPAWNED lines in the live log), then trap
feed_tasks() {
	wait_prompt || return
	sleep 0.2
	printf 'ps\r'
	sleep 0.3
	printf 'kill 1\r'
	local i
	for i in $(seq 1 100); do
		grep -q "PYROXENE KILLED" "$log" && break
		sleep 0.1
	done
	printf 'spawn 0\r'
	for i in $(seq 1 100); do
		grep -q "PYROXENE SPAWNED" "$log" && break
		sleep 0.1
	done
	sleep 0.3
	printf 'trap\r'
}

tasks() {
	run tasks-amd64 feed_tasks $Q_A64 -smp 4
	chk tasks-amd64 "${BASE[@]}" "PYROXENE KILLED 1" \
		"PYROXENE SPAWNED 1"
	run tasks-arm64 feed_tasks $Q_ARM -smp 4
	chk tasks-arm64 "${BASE[@]}" "PYROXENE KILLED 1" \
		"PYROXENE SPAWNED 1"
}

# ---------------- persistence ------------------------------

# Two boots per arch on ONE explicit COPY of fs.img (no
# snapshot): the only prove boots whose writes survive.
# Boot 1 puts keep.txt; host tar then reads the mutated
# image (it verifies the header checksum our fs_hdr
# never does: the interop proof); boot 2's independent
# walk must cat back what boot 1 wrote — persistence.

feed_keep() {
	wait_prompt || return
	sleep 0.2
	printf 'put\r'
	sleep 0.3
	printf 'put keep.txt\r'
	local i
	for i in $(seq 1 100); do
		grep -q "PYROXENE SAVED OK" "$log" && break
		sleep 0.1
	done
	printf 'trap\r'
}

feed_catk() {
	wait_prompt || return
	sleep 0.2
	printf 'cat keep.txt\r'
	sleep 0.3
	printf 'trap\r'
}

persist() {
	local d img
	cp build/amd64/fs.img "$out/persist-amd64.img"
	cp build/arm64/fs.img "$out/persist-arm64.img"
	PQ_AMD="qemu-system-x86_64 -display none \
		-serial stdio -no-reboot \
		-drive format=raw,file=build/amd64/os.img \
		-drive format=raw,file=$out/persist-amd64.img,if=none,id=fs0 \
		-device virtio-blk-pci,drive=fs0"
	PQ_ARM="qemu-system-aarch64 -M virt -cpu cortex-a57 \
		-display none -serial stdio \
		-kernel build/arm64/kernel.bin \
		-drive format=raw,file=$out/persist-arm64.img,if=none,id=fs0 \
		-device virtio-blk-device,drive=fs0 \
		-global virtio-mmio.force-legacy=false"
	run persist1-amd64 feed_keep $PQ_AMD -smp 4
	run persist1-arm64 feed_keep $PQ_ARM -smp 4
	for d in amd64 arm64; do
		img="$out/persist-$d.img"
		[ "$(grep -ac '^?' "$out/persist1-$d.log")" \
			= 1 ] || \
			bad "persist1-$d: bare put not refused"
		tar -tf "$img" > "$out/ptar" 2>&1 || \
			bad "persist1-$d: host tar rejects it"
		grep -qx 'note.txt' "$out/ptar" || \
			bad "persist1-$d: note.txt not listed"
		grep -qx 'keep.txt' "$out/ptar" || \
			bad "persist1-$d: keep.txt not listed"
		tar -xOf "$img" note.txt 2>/dev/null | \
			cmp -s - <(printf 'PYROXENE PUT OK\n') \
			|| bad "persist1-$d: note.txt content"
		tar -xOf "$img" keep.txt 2>/dev/null | \
			cmp -s - <(printf 'PYROXENE NOTE OK\n') \
			|| bad "persist1-$d: keep.txt content"
		chk persist1-$d "PYROXENE PUT OK" \
			"PYROXENE SAVED OK"
	done
	# boot 2, same images: nothing is put — the NOTE OK
	# line can only come from boot 1's bytes
	run persist2-amd64 feed_catk $PQ_AMD -smp 4
	run persist2-arm64 feed_catk $PQ_ARM -smp 4
	chk persist2-amd64 "PYROXENE NOTE OK"
	chk persist2-arm64 "PYROXENE NOTE OK"
}

# ---------------- negative tests --------------------------

feed_neg() {
	wait_prompt || return
	sleep 0.2
	printf 'peek %s\r' "$NADDR"
}

negative() {
	# an unmapped access must fault into the exact dump:
	# amd64 #PF is vector 0xe; arm64 is a level-1
	# translation fault from EL1 (ESR 0x96000005)
	NADDR=f0000000
	run neg-amd64 feed_neg $Q_A64 -smp 4
	chk neg-amd64 "PYROXENE TRAP v=000000000000000e"
	NADDR=200000000
	run neg-arm64 feed_neg $Q_ARM -smp 4
	chk neg-arm64 "esr=0000000096000005"
	# the deliberate trap values, exact, from the matrix
	chk amd64-512M "TRAP v=0000000000000003"
	chk arm64-512M "esr=00000000f2000000"
	# a legacy (Version 1) mmio device — no force-legacy
	# global — must be REJECTED by the probe: no BLK
	# line, but a clean diskless boot to the shell
	V_A64V1="-drive format=raw,file=build/arm64/fs.img,if=none,id=fs0,snapshot=on \
		-device virtio-blk-device,drive=fs0"
	run arm64-v1 feed_trap qemu-system-aarch64 -M virt \
		-cpu cortex-a57 -display none -serial stdio \
		-kernel build/arm64/kernel.bin $V_A64V1 -smp 4
	[ "$(grep -ac 'PYROXENE BLK' "$out/arm64-v1.log")" \
		= 0 ] || bad "arm64-v1: a v1 device must be skipped"
	chk arm64-v1 "PYROXENE ARM64 BOOT OK" "pyx>" \
		"PYROXENE TRAP"
}

static_checks
matrix
props
time_checks
tasks
persist
negative

exit $fail
