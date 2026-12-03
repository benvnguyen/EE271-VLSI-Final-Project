# Agent instructions

## Git

- Never force-push (`git push --force`, `--force-with-lease`, or equivalent)
- Bring a branch up to date by merging its parent, not rebasing -- this is a shared repo and rewritten history breaks teammates' checkouts

## Testing

- Run the test suite before committing a change to `part1/src/`: `make -k -C part1/test run_tests` (`-k` keeps going past a failing suite so every result shows). The tests import `src/` through the `part1/test/src` symlink, so run them via the Makefile rather than from the repo root
- Not every suite passes yet while the design is in progress -- compare against `main` and do not introduce new failures; report any failures plainly with their output
- When adding or changing behavior in a model (PE, buffer, accelerator, ...), add or update the matching test in `part1/test/`

## Generated outputs

Git keeps every committed binary forever, so regenerable outputs bloat the repo for everyone.

- Do not commit build or simulation artifacts (submission zips, `simv`/`csrc/`, waveform dumps like `.vcd`/`.fsdb`, logs) or figures/tables a script produces -- commit the code that makes them instead
- Write outputs to a gitignored directory or a folder outside the repo; add new artifact patterns to `.gitignore` when they appear
- Do not commit large data files or test vectors without asking first
- Exception: `part3/results/final_1.38ns/` keeps the final graded Part 3 run's logs and reports, so the reported FoM can be checked against them. Don't add other runs there

## Pull requests

When writing PR titles or bodies, describe intent and effect -- not a tour of identifiers.

- Prefer what changed and why (behavior, structure, risk)
- Do not verbosely restate variable, function, type, or file names that the diff already shows
- Add at least one fitting label from the repo's label set (`bug`, `enhancement`, `documentation`, ...) -- `gh pr create --label <name>`
- Assign the PR to the person it is opened for (`--assignee @me` when working on the user's behalf)

## Attribution

- Do not credit Claude on commits or PRs: no `Co-Authored-By: Claude ...` trailers, no "Generated with Claude Code" lines -- the human author owns the change

## Comments (code and review)

- Explain intention, invariants, and non-obvious constraints (bit widths, timing/cycle assumptions, hardware behavior being modeled)
- Do not narrate names (`# increment count`, `# set foo to bar`)

## PR size

- Keep each PR's diff as small as possible: one focused change per PR
- Split unrelated or separable work (guidance, refactors, new features, data) into separate PRs, even if they come up in the same session

## Stacked PRs

When a PR depends on another open PR, make it part of a GitHub stack (`gh stack`, from the `github/gh-stack` extension) instead of a loose PR against the parent's branch.

- Open each PR with its base set to the branch below it, then link them bottom to top by PR number: `gh stack link <bottom-pr> <next-pr> ...` (PR numbers push nothing)
- Merge with `gh stack merge`, which merges the stack in one all-or-nothing step
- Do not use `gh stack sync`, `push`, `rebase` or `submit` -- they push with `--force-with-lease`, which is a force-push (see Git). Push with plain `git push`, and bring a branch up to date by merging its parent, not rebasing
- Do not delete a branch while another open PR still targets it -- GitHub closes the child PR and it cannot be reopened
