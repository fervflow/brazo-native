# Contributing workflow

## Conventional Commits (mandatory)

All commits use [Conventional Commits](https://www.conventionalcommits.org/):

```text
<type>(optional-scope): <short imperative summary>
```

Common types used in this repository:

- `feat`: new capability (for example `feat(gate1): add native userland runtime`)
- `fix`: bug fix (for example `fix(hook): fix renamed env length checks`)
- `chore`: tooling/scaffolding/maintenance (`chore(wp0): ...`)
- `build`: build scripts, image/container pipeline, dependencies
- `test`: tests, correctness matrix, benchmarks, evidence harnesses
- `docs`: documentation and dated reports
- `perf`: performance-only changes
- `refactor`: restructuring without behaviour change
- `ci`: CI/workflow automation

Rules:

- Use a lowercase imperative summary after `: `, no trailing period, aim for
  <= 72 characters on the subject line.
- Scope is optional but useful: `wp0`, `gate1`, `gate2`, `hook`, `exec`,
  `image`, `app`, `bench`, `docs`, `toolchain`.
- Use the body for what changed and why, and list verification commands/results
  on device or host. Do not commit logs, APKs, `.toolchain/`, images or signing
  keys.
- Commit progress in small, coherent steps; do not leave a whole gate in one
  uncommitted pile.

## Dated documents and timestamps

Dated snapshot documents under `research/` use UTC timestamps to the second in
their filenames: `YYYY-MM-DDTHHMMSSZ-slug.md` (for example
`research/2026-12-15T171101Z-hyprland-vs-sway.md`). Headers use the readable
form `YYYY-MM-DDTHH:MM:SSZ` (`**Checked:**`, `**Written:**` or
`**Timestamp:**`). Use the original recording time, never the current time when
backfilling an older document; later edits add an `**Updated:**` line instead
of renaming the file. Filenames omit colons to stay Windows/NTFS-safe. Stable
living documents (`PLAN.md`, `SETUP.md`, `AGENTS.md`, `decisions/gate-0.md`,
`spikes/gate-1-and-gate-2.md`) keep their names.

## Branches and squash merges

- `main` is the stable integration branch and must stay buildable.
- Start each gate or feature on its own branch from `main`:
  - gates: `gate/<number>-<short-name>` (for example
    `gate/2-wayland-compositor`)
  - features/fixes: `feat/<short-name>`, `fix/<short-name>`,
    `docs/<short-name>`, `chore/<short-name>`
- Make Conventional Commits on the branch as work progresses.
- **Do not squash-merge a gate automatically.** Only squash-merge a gate branch
  into `main` after the owner has explicitly reviewed it and stated that the
  gate is considered done. Iteration fixes requested by the owner stay on the
  same gate branch and are included before the final merge; do not merge a gate
  merely because its tests pass.
- After the owner approves the gate as done, squash-merge the branch into
  `main` with a single Conventional Commit:
  ```bash
  git switch main
  git merge --squash gate/2-wayland-compositor
  git commit -m "feat(gate2): add app-hosted Wayland server and nested Hyprland"
  git branch -d gate/2-wayland-compositor
  ```
- Keep branches short-lived; do not mix unrelated gates in one branch. Gate 1
  and WP0 were completed directly on `main` and their messages were reworded to
  Conventional Commits; from Gate 2 onward work uses a gate branch and squash
  merges.
