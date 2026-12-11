# Session handoff

Updated at every milestone commit. Paste the prompt below
into a fresh session to continue the project with no other
context.

## Handoff prompt

> Continue Pyroxene at ~/Repos/pyroxene_assembly_os
> (branch `mother`). Re-read `RULES.md`, `CLAUDE.md`,
> `BOOTSTRAP.md` and `docs/DECISIONS.md` first. The live
> plan file is `~/.claude/plans/pyroxene.md` (the only
> pyroxene file in the plans directory); if it holds no
> forward work, plan the next milestones from its
> candidate pool with the user before touching code. Gate
> every milestone with `make clean && make`, then
> `./scripts/smoke.sh` and `./scripts/prove.sh` run
> separately with their REAL exit codes checked (never
> through a grep pipe). Commits are GPG-signed per-commit
> (`--gpg-sign=D6BC665B6A4A9F4314AA474B91D1F5FFE7745FB4`);
> never push unless directly asked. Keep
> `docs/HANDOFF.md` and `docs/DECISIONS.md` up to date.

## State at last update

- Modern-virtio track complete (approved and landed
  2026-12-11): M44 `fef5a7b` — prove enforces
  kernel.bin <= 16384 and amd64 _end < 0x80000. M45
  `32c0fd0` — amd64 modern virtio-PCI: capability walk,
  fixed BAR4 rewrite to 0xfe000000 (OVMF parks it at
  0xc000000000, above the identity map), VERSION_1 +
  FEATURES_OK, "BLK m=" marker, modern-only prove boots
  under both firmwares. M46 (the commit carrying this
  update) — arm64 virtio-mmio v2: force-legacy=false
  inside all four attach strings, v1 rejection counted
  as prove's arm64-v1 negative. Both arches speak only
  virtio 1.0 now.
- Gate at this commit: smoke 4/4 boots, prove exit 0
  with 35 PASS lines; kernel.bin 13840 (< 16384), _end
  0x53280 (< 0x80000).
- No live plan: next milestones come from the pool in
  `~/.claude/plans/pyroxene.md` (real-hardware disk
  driver, IOAPIC; amd64 PCID and board bring-up wait on
  hardware; keep growing prove).
- Earlier: disk-writes M41 `036eb63`, M42 `0ae66a3`,
  M43 `f4386a7` (all pushed; M44 onward not pushed).
- Earlier tracks: exec M38 `622b5c3`, M39 `06f4f8a`,
  M40 `4bc69d3` (+ docs `12bc137`, `92d59b4`); plumbing
  M35 `816e2ad`, M36 `161b480`, M37 `bad09b7`; storage
  M32 `25a07f6`, M33 `1ab8ed9`, M34 `b6efc7f`.
  Everything through `92d59b4` is pushed; M41 onward NOT
  pushed yet.
- Working tree at commit: clean.
