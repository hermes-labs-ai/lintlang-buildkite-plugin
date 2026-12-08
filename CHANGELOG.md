# Changelog

## v1.0.0 (unreleased)

The release date is the date the `v1.0.0` tag is published.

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
