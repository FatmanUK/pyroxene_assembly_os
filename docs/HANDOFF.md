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

- Exec track in progress (planned with the user
  2026-12-10; live plan `~/.claude/plans/pyroxene.md`):
  programs from disk. M38 landed (the commit carrying
  this update): fs_find/fs_load, per-task code pages
  (vm_task arg, mktask %r12/x23, task_ucode freed by
  reap_free iff private), probe.bin per arch on the data
  disk, exec_check -> EXEC OK every boot. Next: M39 putc
  syscall + hello.bin + shell `run <file>`; M40 fixed
  user VA (UBASE 0x4000000000) + multi-page programs —
  full designs in the plan file.
- Gate at this commit: smoke 4/4 boots, prove exit 0
  with 28 PASS lines; amd64 _end 0x52280 (< 0x80000),
  kernel.bin 11408 (< 16384).
- Kernel plumbing track M35 `816e2ad`, M36 `161b480`,
  M37 `bad09b7`; storage track M32 `25a07f6`, M33
  `1ab8ed9`, M34 `b6efc7f`. Everything through `bad09b7`
  is pushed; this commit is NOT pushed yet.
- Working tree at commit: clean.
