# AGENTS.md

This repository is the Buildkite plugin for LintLang. The scanner itself lives in
`https://github.com/hermes-labs-ai/lintlang`; change detector behavior there, not here.

- `hooks/command` only starts `lib/scan.bash` in a child process. Keep it that way: the
  agent sources hooks, so options, traps and variables set in the hook would leak.
- Preserve LintLang's exit status (0, 1, 2). The plugin's own failures use 2 for
  configuration and 3 for setup. Never add `|| true` or similar around the scan.
- Every new option needs a `plugin.yml` schema entry, a README row, a case in
  `check_known_options`, and a bats test.
- Scanner output must go through `log_safe`. Annotations must not quote finding text.
- Every Python call the plugin makes uses `-I`; venv and pip run from `$WORKDIR`, never
  from the checkout. Tests assert the arguments and working directory of each call.

Checks: `shellcheck hooks/command lib/scan.bash tests/smoke.bash`,
`docker compose run --rm tests`, `docker compose run --rm lint`, and `tests/smoke.bash`
(needs python3 3.10+ and PyPI).
