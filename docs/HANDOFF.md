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

- Exec track complete (planned with the user and landed
  2026-12-10): programs from disk. M38 `622b5c3`
  (fs_find/fs_load, per-task code pages, probe.bin, EXEC
  OK); M39 `06f4f8a` (syscall 7 putc gate-only, hello.bin
  prints HELLO OK, shell `run <file>`); M40 (the commit
  carrying this update): UBASE 0x4000000000, vm_umapv
  with non-present-level handling, multi-page loads (cap
  16 KiB), big.bin prints BIG OK from page 2, fat.bin
  oversize negative.
- Gate at this commit: smoke 4/4 boots, prove exit 0
  with 28 PASS lines; amd64 _end 0x52280 (< 0x80000),
  kernel.bin 12272 (< 16384).
- No live plan: next milestones come from the pool in
  `~/.claude/plans/pyroxene.md` (storage follow-ons —
  writes, modern virtio, real-hardware disk; IOAPIC;
  amd64 PCID and board bring-up wait on hardware; keep
  growing prove).
- Earlier tracks: M35 `816e2ad`, M36 `161b480`, M37
  `bad09b7` (plumbing); M32 `25a07f6`, M33 `1ab8ed9`,
  M34 `b6efc7f` (storage). Everything through `bad09b7`
  is pushed; M38 onward NOT pushed yet.
- Working tree at commit: clean.
