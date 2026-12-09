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

- M27-31 complete (2026-12-09), gated green (smoke 4
  boots, prove 24 PASS lines), pushed to origin: M27
  GICv3 `efd0c67`, M28 CPU discovery `401b7d9`, docs
  `1a99240`, M29 sleep/WAITING `33d5ce9`, M30 shell
  ps/kill/spawn `8a5e64e`, M31 records (the commit
  carrying this update).
- No live plan: the next milestones come from the pool
  in `~/.claude/plans/pyroxene.md` (amd64 PCID on real
  hardware, IP-KVM board bring-up, keep growing prove).
- Working tree: clean.
