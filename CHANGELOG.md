# Changelog

## v1.0.1 (2026-12-13)

- Install LintLang 0.10.0 by default. A named non-UTF-8 Python file alongside valid
  instructions now produces an input error and exit 1. The previous default could
  skip the file and return 0. Explicit version pins still take precedence.
- Discovery now includes Kiro steering files, Claude Code project subagents and
  legacy Windsurf rules. Existing gates may report new findings.

## v1.0.0 (2026-12-08)

- `command` hook that installs a pinned LintLang release (default 0.9.0) in a private
  virtual environment and runs `lintlang scan` on named paths or discovered agent
  instruction files.
- Default LintLang version 0.9.0, published on PyPI and GitHub on 2026-12-04.
- Warns, without printing it, when the step also sets a command, which the hook replaces.
- Options: `path`, `discover`, `fail-on`, `baseline`, `version`, `install`, `annotate`.
- LintLang's exit status passes through unchanged; invalid configuration exits 2 and
  installation failures exit 3.
- Scan output is filtered so scanned text cannot inject terminal control sequences or
  Buildkite log-group markers.
- venv and pip run with `python3 -I` from a private temporary directory, and the installed
  LintLang runs with `python -I`, so the checkout and `PYTHON*` variables cannot supply
  modules to them.
