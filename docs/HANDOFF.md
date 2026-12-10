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

- M33 complete (2026-12-10), gated green (smoke 4 boots,
  now asserting BLK capacity + DISK OK; prove 26 PASS
  lines incl. the read-0 roundtrip and the past-capacity
  DISK ERR negative): polled legacy virtqueue reads on
  both arches (blk_read, tick-bounded; dc civac DMA
  maintenance on arm64), shell read <sector>. M32
  (discovery + the ustar data disk on every boot) is the
  prior commit `25a07f6`; M27-31 are pushed through
  `f86fe20`; the commit carrying this update is M33.
- Live plan: storage track in `~/.claude/plans/pyroxene.md`
  — next M34 ustar read-only FS + shell ls/cat (fs_check
  cats boot.txt whose content IS "PYROXENE FS OK").
- Working tree at commit: clean.
