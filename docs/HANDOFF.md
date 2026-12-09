# Session handoff

Updated at every milestone commit. Paste the prompt below
into a fresh session to continue the project with no other
context.

## Handoff prompt

> Continue Pyroxene at ~/Repos/pyroxene_assembly_os
> (branch `mother`). Re-read `RULES.md`, `CLAUDE.md`,
> `BOOTSTRAP.md` and `docs/DECISIONS.md` first. The live
> plan is the M27-31 plan in the Claude plans directory
> (the only pyroxene plan file there). Gate every
> milestone with `make clean && make`, then
> `./scripts/smoke.sh` and `./scripts/prove.sh` run
> separately with their REAL exit codes checked (never
> through a grep pipe). Commits are GPG-signed per-commit
> (`--gpg-sign=D6BC665B6A4A9F4314AA474B91D1F5FFE7745FB4`);
> never push unless directly asked. Keep
> `docs/HANDOFF.md` and `docs/DECISIONS.md` up to date.

## State at last update

- Landed and green, all **unpushed**: M27 GICv3
  (`efd0c67`), M28 CPU discovery (`401b7d9`), docs
  (`1a99240`), M29 sleep/WAITING (`33d5ce9`), M30 shell
  ps/kill/spawn (gated with prove at 24 PASS lines).
- Remaining plan work: M31 records pass, then the plan
  is complete.
- Working tree: clean apart from forward work in
  progress.
