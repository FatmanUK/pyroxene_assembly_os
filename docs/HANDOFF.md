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

- Disk-writes track in progress (approved 2026-12-11;
  live plan `~/.claude/plans/pyroxene.md`): M41 (the
  commit carrying this update) — blk_write (T_OUT = the
  read chain with d1's WRITE flag dropped), wblk_check
  last-sector roundtrip (WBLK OK every boot), shell
  `write <s> <v>`, snapshot=on on every test/run attach
  (guest writes never dirty build artifacts), fs.img
  truncated to 120 sectors. Next: M42 fs_new (create a
  file in the ustar archive — NOTE fs_put is the cat
  PRINTER, do not reuse the name), M43 two-boot
  persistence proof — full design in the plan file.
- Gate at this commit: smoke 4/4 boots, prove exit 0
  with 28 PASS lines; amd64 _end 0x53280 (< 0x80000),
  kernel.bin 12640 (< 16384).
- Earlier tracks: exec M38 `622b5c3`, M39 `06f4f8a`,
  M40 `4bc69d3` (+ docs `12bc137`, `92d59b4`); plumbing
  M35 `816e2ad`, M36 `161b480`, M37 `bad09b7`; storage
  M32 `25a07f6`, M33 `1ab8ed9`, M34 `b6efc7f`.
  Everything through `92d59b4` is pushed; M41 onward NOT
  pushed yet.
- Working tree at commit: clean.
