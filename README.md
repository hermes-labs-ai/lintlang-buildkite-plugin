# LintLang Buildkite Plugin

A [Buildkite plugin](https://buildkite.com/docs/pipelines/integrations/plugins) that runs
[LintLang](https://github.com/hermes-labs-ai/lintlang), the offline static linter for AI agent
configs, tool definitions and prompts, as a pipeline step.

The plugin installs a pinned LintLang release into a private virtual environment, scans the
files you name or the agent instruction files it discovers, and returns LintLang's exit status
as the step's status.

## Requirements

Use the plugin in a dedicated step that has no `command` or `commands`. Its `command` hook
replaces the step's command phase. If you set a command, the plugin skips it and prints
a warning without showing the command text.

Use a Linux or macOS agent with Bash. By default, the plugin needs Python 3.10+
(`python3`) with `venv` and access to PyPI. pip honors the agent's `PIP_*` settings,
including `PIP_INDEX_URL` for a mirror. To use `lintlang` on the agent's `PATH`
instead, set `install: false`.

## Examples

The default step reports findings without enforcing a severity threshold.
It fails if it discovers no files to scan. Recognized files include
`AGENTS.md`, `CLAUDE.md`, `SKILL.md`, `.mcp.json`, `.github/copilot-instructions.md` and Cursor
`*.mdc` rules.

```yaml
steps:
  - label: ":mag: LintLang"
    plugins:
      - hermes-labs-ai/lintlang#v1.0.1: ~
```

To fail the step on CRITICAL or HIGH findings, set `fail-on: fail`. Replace the paths
below with files or directories in your checkout. The optional `annotate: true`
setting adds a build annotation and requires `buildkite-agent` and `python3`.

```yaml
steps:
  - label: ":mag: LintLang"
    plugins:
      - hermes-labs-ai/lintlang#v1.0.1:
          path:
            - agents/
            - .github/copilot-instructions.md
          fail-on: fail
          annotate: true
```

The [Hermes Labs Buildkite guide](https://lintlang.ai/integrations/buildkite#verify-the-step)
shows how to check that a missing tool description fails the step and a clean
`AGENTS.md` passes.

Accept reviewed existing findings and fail only on new MEDIUM or higher ones:

```yaml
steps:
  - label: ":mag: LintLang"
    plugins:
      - hermes-labs-ai/lintlang#v1.0.1:
          path: prompts/
          baseline: .lintlang-baseline.json
          fail-on: review
```

Create the baseline locally with
`lintlang scan prompts/ --write-baseline .lintlang-baseline.json` and review it before
committing. The plugin never writes one.

Use a LintLang that is already installed on the agent, and require its version:

```yaml
steps:
  - label: ":mag: LintLang"
    plugins:
      - hermes-labs-ai/lintlang#v1.0.1:
          path: agents/
          install: false
          version: "0.10.0"
```

## Configuration

| Option | Type | Default | Description |
| --- | --- | --- | --- |
| `path` | string or array of strings | none | Files or directories to scan. Each entry is passed to `lintlang scan` as one literal argument. |
| `discover` | boolean | `true` without `path`, otherwise `false` | Also scan the agent instruction files LintLang recognizes under the checkout (`--discover=.`). |
| `fail-on` | `fail` or `review` | unset (advisory) | `fail` fails the step when any file has CRITICAL or HIGH findings; `review` also fails on MEDIUM. When unset, findings are reported and the verdict never fails the step. |
| `baseline` | string | none | An existing, reviewed LintLang baseline. Only findings missing from it affect the verdict. |
| `version` | string | `0.10.0` | The LintLang release to install from PyPI. Only a plain release number such as `0.10.0` is accepted. |
| `install` | boolean | `true` | Set to `false` to use `lintlang` from the agent's `PATH`. If `version` is also set, the installed version must match it. |
| `annotate` | boolean | `false` | Add a build annotation listing each file's verdict and finding counts. |

An unknown option fails the step with status 2 before anything runs, so a misspelt `fail-on`
cannot silently turn a gate into an advisory scan.

## Exit status

| Status | Meaning |
| --- | --- |
| 0 | The scan completed and no requested gate failed. |
| 1 | From LintLang: the `fail-on` gate failed, a named input or the baseline could not be read, or the scan inspected no files. An unexpected LintLang or Python runtime error also exits 1. |
| 2 | From LintLang: a usage error, such as `-` given as a path. From the plugin: invalid configuration. |
| 3 | From the plugin: LintLang could not be installed or started, or the scan output could not be written to the log. |

LintLang 0.10.0 requires UTF-8. A named Python file in another encoding returns 1,
even alongside a valid file. A directory scan with both valid and malformed files
can report an input error and return 0 in advisory mode. Set `fail-on: fail` to
fail the step on that directory error as well as on CRITICAL or HIGH findings.

Statuses 0, 1 and 2 from LintLang pass through unchanged. Because status 1 also covers input
and runtime errors, `soft_fail` on status 1 would hide them. For a non-blocking scan, leave
`fail-on` unset instead.

## Safety

- The plugin creates its virtual environment and runs pip in Python's isolated mode
  (`python3 -I`) from its private temporary directory, and runs the LintLang it installed with
  `python -I` from the checkout. Modules in the checkout, user site-packages and `PYTHON*`
  variables are therefore not used by the bootstrap or the scan. pip still reads `PIP_*`
  settings. With `install: false`, the agent's `lintlang` runs through its own launcher.
- Scan output passes through a filter before it reaches the job log. Terminal control bytes
  are removed, and lines that begin with Buildkite's log-group markers (`---`, `+++`, `~~~`,
  `^^^`) are indented. Text quoted from a scanned file therefore cannot collapse, hide, restyle
  or overwrite the findings.
- Configuration values are passed to LintLang as separate arguments and are never evaluated by
  a shell. `version` is checked against a plain release-number pattern before pip sees it.
- The annotation contains file names, verdicts and finding counts. It never quotes finding text
  or evidence from the scanned files; those stay in the job log.
- The annotation comes from a second, report-only JSON scan of the same inputs. The step status
  always comes from the first scan, and a failed annotation only prints a warning.
- LintLang is installed in a temporary directory outside the checkout, which is removed when the
  step finishes.

## Development

```sh
docker compose run --rm tests   # bats hook tests in buildkite/plugin-tester
docker compose run --rm lint    # plugin.yml and README checks in buildkite/plugin-linter
shellcheck hooks/command lib/scan.bash tests/smoke.bash
tests/smoke.bash                # real LintLang from PyPI against tests/fixtures
```

## License

Apache-2.0. See [LICENSE](LICENSE).
