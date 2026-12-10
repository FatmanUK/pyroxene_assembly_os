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

- Storage track complete (2026-12-10), gated green at
  every step (smoke 4 boots asserting BLK capacity,
  DISK OK and FS OK; prove 26 PASS lines incl. the
  read-0 roundtrip, the past-capacity DISK ERR negative,
  ls/cat roundtrips and the missing-name negative):
  M32 virtio-blk discovery `25a07f6`, M33 polled legacy
  virtqueue reads `1ab8ed9`, M34 ustar read-only FS +
  shell ls/cat (the commit carrying this update).
  M27-31 are pushed through `f86fe20`; M32-34 are NOT
  pushed yet.
- No live plan: next milestones come from the pool in
  `~/.claude/plans/pyroxene.md` (deferred kernel-plumbing
  track: IPC over WAITING, interrupt-driven UART RX,
  wall-clock time; amd64 PCID and board bring-up wait on
  hardware; keep growing prove).
- Working tree at commit: clean.
