# Changelog

## v1.0.0 (unreleased)

- `command` hook that installs a pinned LintLang release (default 0.9.0) in a private
  virtual environment and runs `lintlang scan` on named paths or discovered agent
  instruction files.
- Options: `path`, `discover`, `fail-on`, `baseline`, `version`, `install`, `annotate`.
- LintLang's exit status passes through unchanged; invalid configuration exits 2 and
  installation failures exit 3.
- Scan output is filtered so scanned text cannot inject terminal control sequences or
  Buildkite log-group markers.
