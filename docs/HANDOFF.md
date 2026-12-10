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

- Kernel plumbing track in progress (planned with the
  user 2026-12-10; live plan `~/.claude/plans/
  pyroxene.md`): M35 IPC send/recv over WAITING
  (`816e2ad`), M36 interrupt-driven UART RX (the commit
  carrying this update — SPSC ring, amd64 PIC-via-LINT0
  ExtINT, arm64 DTB-parsed SPI routed on both GIC
  versions, only the timer INTID reschedules; RX OK on
  every boot, 40-byte burst proven). Next: M37
  wall-clock time + shell `date` (full design in the
  plan file).
- Gate at this commit: smoke 4/4 boots, prove exit 0
  with 26 PASS lines.
- Storage track (M32 `25a07f6`, M33 `1ab8ed9`, M34
  `b6efc7f`) landed before this. M27-31 are pushed
  through `f86fe20`; M32 onward NOT pushed yet.
- Working tree at commit: clean.
