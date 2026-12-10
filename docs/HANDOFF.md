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

- Kernel plumbing track complete (planned with the user
  and landed 2026-12-10): M35 IPC send/recv over WAITING
  (`816e2ad`), M36 interrupt-driven UART RX (`161b480`),
  M37 wall-clock time — CMOS / DTB-discovered PL031 +
  civil-from-days, shell `date` (the commit carrying
  this update).
- Gate at this commit: smoke 4/4 boots, prove exit 0
  with 28 PASS lines (time_checks pins -rtc base and
  asserts the exact civil date on both arches).
- No live plan: next milestones come from the pool in
  `~/.claude/plans/pyroxene.md` (storage follow-ons —
  writes, modern virtio, real-hardware disk; IOAPIC;
  amd64 PCID and board bring-up wait on hardware; keep
  growing prove).
- Storage track (M32 `25a07f6`, M33 `1ab8ed9`, M34
  `b6efc7f`) landed before this. M27-31 are pushed
  through `f86fe20`; M32 onward NOT pushed yet.
- Working tree at commit: clean.
