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

- M32 complete (2026-12-10), gated green (smoke 4 boots
  with the new BLK capacity assert, prove 24 PASS lines +
  ustar static proofs): virtio-blk discovery — amd64 PCI
  bus-0 scan (transitional 1af4:1001, BAR0 I/O base),
  arm64 fdt_early probe of the "virtio,mmio" nodes; the
  ustar data disk rides on every QEMU invocation. The
  commit carrying this update is the M32 commit; M27-31
  are pushed through `f86fe20`.
- Live plan: storage track in `~/.claude/plans/pyroxene.md`
  — next M33 virtio-blk reads (legacy split virtqueue,
  polled, dc civac on arm64), then M34 ustar read-only FS
  + shell ls/cat.
- Working tree at commit: clean.
