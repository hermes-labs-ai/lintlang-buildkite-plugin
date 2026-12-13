#!/usr/bin/env bats
# Hook tests for buildkite/plugin-tester. They replace lintlang, python3 and
# buildkite-agent with recording stubs, so they run offline.

setup() {
  HOOK="$BATS_TEST_DIRNAME/../hooks/command"
  REAL_PYTHON3="$(command -v python3 || true)"
  STUB_DIR="$BATS_TEST_TMPDIR/bin"
  CALLS="$BATS_TEST_TMPDIR/calls"
  ANNOTATION="$BATS_TEST_TMPDIR/annotation"
  export REAL_PYTHON3 STUB_DIR CALLS ANNOTATION
  export TMPDIR="$BATS_TEST_TMPDIR/tmp"
  export PATH="$STUB_DIR:/usr/local/bin:/usr/bin:/bin"
  mkdir -p "$STUB_DIR" "$TMPDIR" "$BATS_TEST_TMPDIR/checkout"
  cd "$BATS_TEST_TMPDIR/checkout" || return 1

  write_stub .lintlang <<'EOF'
#!/usr/bin/env bash
if [[ "${1-}" == "--version" ]]; then
  echo "lintlang ${FAKE_LINTLANG_VERSION:-0.10.0}"
  exit 0
fi
{ printf '[%s]' lintlang "$@"; printf '\n'; } >>"$CALLS"
for arg in "$@"; do
  if [[ "$arg" == "json" ]]; then
    cat "${FAKE_LINTLANG_JSON:-/dev/null}"
    exit 0
  fi
done
if [[ -n "${FAKE_LINTLANG_OUTPUT:-}" ]]; then
  cat "$FAKE_LINTLANG_OUTPUT"
fi
exit "${FAKE_LINTLANG_STATUS:-0}"
EOF

  # The python stubs record their working directory and arguments.
  write_stub python3 <<'EOF'
#!/usr/bin/env bash
{ printf '[%s]' python3 "cwd=$PWD" "$@"; printf '\n'; } >>"$CALLS"
if [[ " $* " == *" -m venv "* ]]; then
  [[ "${FAKE_VENV_STATUS:-0}" -eq 0 ]] || exit "$FAKE_VENV_STATUS"
  mkdir -p "${!#}/bin"
  cp "$STUB_DIR/.venv-python" "${!#}/bin/python"
  exit 0
fi
[[ -n "$REAL_PYTHON3" ]] || exit 127
exec "$REAL_PYTHON3" "$@"
EOF

  write_stub .venv-python <<'EOF'
#!/usr/bin/env bash
{ printf '[%s]' venv-python "cwd=$PWD" "$@"; printf '\n'; } >>"$CALLS"
if [[ " $* " == *" -m pip install "* ]]; then
  [[ "${FAKE_PIP_STATUS:-0}" -eq 0 ]] || exit "$FAKE_PIP_STATUS"
  cp "$STUB_DIR/.lintlang" "$(dirname "$0")/lintlang"
  exit 0
fi
args=("$@")
[[ "${args[0]-}" != "-I" ]] || args=("${args[@]:1}")
if [[ "${args[0]-}" == */venv/bin/lintlang ]]; then
  exec "${args[@]}"
fi
[[ -n "$REAL_PYTHON3" ]] || exit 127
exec "$REAL_PYTHON3" "$@"
EOF
}

# Sets WORKDIR from the recorded venv bootstrap call.
recorded_workdir() {
  local call pattern
  call="$(grep -F "[python3]" "$CALLS")"
  pattern='^\[python3\]\[cwd=([^]]+)\]\[-I\]\[-m\]\[venv\]\[([^]]+)/venv\]$'
  if [[ "$call" =~ $pattern ]] && [[ "${BASH_REMATCH[1]}" == "${BASH_REMATCH[2]}" ]]; then
    WORKDIR="${BASH_REMATCH[1]}"
    return 0
  fi
  echo "unexpected venv bootstrap call: $call" >&2
  return 1
}

write_stub() {
  cat >"$STUB_DIR/$1"
  chmod +x "$STUB_DIR/$1"
}

use_path_lintlang() {
  export BUILDKITE_PLUGIN_LINTLANG_INSTALL=false
  cp "$STUB_DIR/.lintlang" "$STUB_DIR/lintlang"
}

stub_buildkite_agent() {
  write_stub buildkite-agent <<'EOF'
#!/usr/bin/env bash
{ printf '[%s]' buildkite-agent "$@"; printf '\n'; } >>"$CALLS"
cat >"$ANNOTATION"
exit "${FAKE_AGENT_STATUS:-0}"
EOF
}

refute_grep() {
  if grep -Fq -- "$1" "$2"; then
    echo "unexpected match for $1 in $2" >&2
    return 1
  fi
}

require_python() {
  [[ -n "$REAL_PYTHON3" ]] || skip "python3 is not available"
}

@test "scans one path in advisory mode" {
  use_path_lintlang
  export BUILDKITE_PLUGIN_LINTLANG_PATH=agents.yaml

  run "$HOOK"

  [ "$status" -eq 0 ]
  [[ "$output" == *"+++ LintLang scan"* ]]
  [ "$(cat "$CALLS")" = "[lintlang][scan][--][agents.yaml]" ]
}

@test "scans path arrays in order" {
  use_path_lintlang
  export BUILDKITE_PLUGIN_LINTLANG_PATH_0=agents.yaml
  export BUILDKITE_PLUGIN_LINTLANG_PATH_1="prompts dir"

  run "$HOOK"

  [ "$status" -eq 0 ]
  [ "$(cat "$CALLS")" = "[lintlang][scan][--][agents.yaml][prompts dir]" ]
}

@test "discovers agent instruction files when no path is set" {
  use_path_lintlang

  run "$HOOK"

  [ "$status" -eq 0 ]
  [ "$(cat "$CALLS")" = "[lintlang][scan][--discover=.][--]" ]
}

@test "adds discovery to explicit paths on request" {
  use_path_lintlang
  export BUILDKITE_PLUGIN_LINTLANG_PATH=agents.yaml
  export BUILDKITE_PLUGIN_LINTLANG_DISCOVER=true

  run "$HOOK"

  [ "$status" -eq 0 ]
  [ "$(cat "$CALLS")" = "[lintlang][scan][--discover=.][--][agents.yaml]" ]
}

@test "passes the baseline and fail-on gate" {
  use_path_lintlang
  export BUILDKITE_PLUGIN_LINTLANG_PATH=agents.yaml
  export BUILDKITE_PLUGIN_LINTLANG_BASELINE=.lintlang-baseline.json
  export BUILDKITE_PLUGIN_LINTLANG_FAIL_ON=review

  run "$HOOK"

  [ "$status" -eq 0 ]
  [ "$(cat "$CALLS")" = "[lintlang][scan][--baseline][.lintlang-baseline.json][--fail-on][review][--][agents.yaml]" ]
}

@test "returns the scanner's failing status unchanged" {
  use_path_lintlang
  export BUILDKITE_PLUGIN_LINTLANG_PATH=agents.yaml
  export BUILDKITE_PLUGIN_LINTLANG_FAIL_ON=fail
  export FAKE_LINTLANG_STATUS=1

  run "$HOOK"

  [ "$status" -eq 1 ]
}

@test "returns the scanner's usage status unchanged" {
  use_path_lintlang
  export BUILDKITE_PLUGIN_LINTLANG_PATH=agents.yaml
  export FAKE_LINTLANG_STATUS=2

  run "$HOOK"

  [ "$status" -eq 2 ]
}

@test "passes shell metacharacters through as literal arguments" {
  use_path_lintlang
  export BUILDKITE_PLUGIN_LINTLANG_PATH='$(touch pwned); `touch pwned2` *'

  run "$HOOK"

  [ "$status" -eq 0 ]
  [ "$(cat "$CALLS")" = '[lintlang][scan][--][$(touch pwned); `touch pwned2` *]' ]
  [ ! -e pwned ]
  [ ! -e pwned2 ]
}

@test "neutralizes control bytes and log-group markers in scanner output" {
  use_path_lintlang
  export BUILDKITE_PLUGIN_LINTLANG_PATH=agents.yaml
  export FAKE_LINTLANG_OUTPUT="$BATS_TEST_TMPDIR/scanner-output"
  printf 'tool:x\033]1339;url=https://example.invalid/x.png\a\n--- hidden\n+++ shown\n~~~ quiet\n^^^ +++\nover\rwritten\n' \
    >"$FAKE_LINTLANG_OUTPUT"

  run "$HOOK"

  [ "$status" -eq 0 ]
  [[ "$output" != *$'\033'* ]]
  [[ "$output" != *$'\a'* ]]
  [[ "$output" != *$'\r'* ]]
  [[ "$output" == *$'\n --- hidden\n +++ shown\n ~~~ quiet\n ^^^ +++\noverwritten'* ]]
}

@test "warns that a step command does not run, without printing it" {
  use_path_lintlang
  export BUILDKITE_PLUGIN_LINTLANG_PATH=agents.yaml
  export BUILDKITE_COMMAND="echo step-command-text"

  run "$HOOK"

  [ "$status" -eq 0 ]
  [[ "$output" == *"this step's command does not run"* ]]
  [[ "$output" != *"step-command-text"* ]]
  [ "$(cat "$CALLS")" = "[lintlang][scan][--][agents.yaml]" ]
}

@test "does not warn for a plugin-only step" {
  use_path_lintlang
  export BUILDKITE_PLUGIN_LINTLANG_PATH=agents.yaml
  export BUILDKITE_COMMAND=""

  run "$HOOK"

  [ "$status" -eq 0 ]
  [[ "$output" != *"does not run"* ]]
}

@test "rejects unknown options before scanning" {
  use_path_lintlang
  export BUILDKITE_PLUGIN_LINTLANG_PATH=agents.yaml
  export BUILDKITE_PLUGIN_LINTLANG_FAILON=fail

  run "$HOOK"

  [ "$status" -eq 2 ]
  [[ "$output" == *"unknown option BUILDKITE_PLUGIN_LINTLANG_FAILON"* ]]
  [ ! -e "$CALLS" ]
}

@test "rejects an invalid fail-on value" {
  use_path_lintlang
  export BUILDKITE_PLUGIN_LINTLANG_FAIL_ON=high

  run "$HOOK"

  [ "$status" -eq 2 ]
  [[ "$output" == *"fail-on must be fail or review"* ]]
  [ ! -e "$CALLS" ]
}

@test "rejects a version that is not a plain release number" {
  export BUILDKITE_PLUGIN_LINTLANG_VERSION="0.10.0 --index-url https://example.invalid/simple"

  run "$HOOK"

  [ "$status" -eq 2 ]
  [[ "$output" == *"version must be a plain release number"* ]]
  [ ! -e "$CALLS" ]
}

@test "rejects a non-boolean annotate value" {
  use_path_lintlang
  export BUILDKITE_PLUGIN_LINTLANG_ANNOTATE=yes

  run "$HOOK"

  [ "$status" -eq 2 ]
  [[ "$output" == *"annotate must be true or false"* ]]
}

@test "requires a path when discovery is disabled" {
  use_path_lintlang
  export BUILDKITE_PLUGIN_LINTLANG_DISCOVER=false

  run "$HOOK"

  [ "$status" -eq 2 ]
  [[ "$output" == *"set path, or leave discover enabled"* ]]
}

@test "installs the pinned release into a private virtual environment" {
  export BUILDKITE_PLUGIN_LINTLANG_PATH=agents.yaml

  run "$HOOK"

  [ "$status" -eq 0 ]
  [[ "$output" == *"~~~ Installing LintLang 0.10.0"* ]]
  recorded_workdir
  [ "$(dirname "$WORKDIR")" = "$TMPDIR" ]
  grep -Fq "[lintlang==0.10.0]" "$CALLS"
  grep -Fxq "[lintlang][scan][--][agents.yaml]" "$CALLS"
  [ -z "$(ls -A "$TMPDIR")" ]
}

@test "runs venv and pip in isolated mode from the private directory" {
  export BUILDKITE_PLUGIN_LINTLANG_PATH=agents.yaml

  run "$HOOK"

  [ "$status" -eq 0 ]
  recorded_workdir
  [ "$WORKDIR" != "$PWD" ]
  grep -Fxq "[venv-python][cwd=$WORKDIR][-I][-m][pip][install][--disable-pip-version-check][--no-input][--quiet][--prefer-binary][lintlang==0.10.0]" "$CALLS"
  [ "$(grep -cF "[cwd=$WORKDIR]" "$CALLS")" -eq 2 ]
}

@test "runs the installed LintLang in isolated mode from the checkout" {
  export BUILDKITE_PLUGIN_LINTLANG_PATH=agents.yaml

  run "$HOOK"

  [ "$status" -eq 0 ]
  recorded_workdir
  grep -Fxq "[venv-python][cwd=$PWD][-I][$WORKDIR/venv/bin/lintlang][--version]" "$CALLS"
  grep -Fxq "[venv-python][cwd=$PWD][-I][$WORKDIR/venv/bin/lintlang][scan][--][agents.yaml]" "$CALLS"
  [ "$(grep -cF "[venv-python]" "$CALLS")" -eq 3 ]
}

@test "installs a requested release" {
  export BUILDKITE_PLUGIN_LINTLANG_PATH=agents.yaml
  export BUILDKITE_PLUGIN_LINTLANG_VERSION=0.8.3
  export FAKE_LINTLANG_VERSION=0.8.3

  run "$HOOK"

  [ "$status" -eq 0 ]
  grep -Fq "[lintlang==0.8.3]" "$CALLS"
}

@test "reports status 3 when pip cannot install LintLang" {
  export BUILDKITE_PLUGIN_LINTLANG_PATH=agents.yaml
  export FAKE_PIP_STATUS=1

  run "$HOOK"

  [ "$status" -eq 3 ]
  [[ "$output" == *"pip could not install lintlang==0.10.0"* ]]
  refute_grep "[lintlang]" "$CALLS"
  [ -z "$(ls -A "$TMPDIR")" ]
}

@test "reports status 3 when the venv module is unavailable" {
  export BUILDKITE_PLUGIN_LINTLANG_PATH=agents.yaml
  export FAKE_VENV_STATUS=1

  run "$HOOK"

  [ "$status" -eq 3 ]
  [[ "$output" == *"python3 -m venv failed"* ]]
}

@test "reports status 3 when the installed version differs" {
  export BUILDKITE_PLUGIN_LINTLANG_PATH=agents.yaml
  export FAKE_LINTLANG_VERSION=0.8.0

  run "$HOOK"

  [ "$status" -eq 3 ]
  [[ "$output" == *"expected lintlang 0.10.0, found: lintlang 0.8.0"* ]]
  refute_grep "[lintlang][scan]" "$CALLS"
}

@test "uses lintlang from PATH when install is false" {
  use_path_lintlang
  export BUILDKITE_PLUGIN_LINTLANG_PATH=agents.yaml
  export FAKE_LINTLANG_VERSION=0.8.9

  run "$HOOK"

  [ "$status" -eq 0 ]
  [[ "$output" == *"Running: lintlang 0.8.9 scan"* ]]
  [ "$(cat "$CALLS")" = "[lintlang][scan][--][agents.yaml]" ]
}

@test "checks an explicit version against lintlang on PATH" {
  use_path_lintlang
  export BUILDKITE_PLUGIN_LINTLANG_PATH=agents.yaml
  export BUILDKITE_PLUGIN_LINTLANG_VERSION=0.10.0
  export FAKE_LINTLANG_VERSION=0.8.9

  run "$HOOK"

  [ "$status" -eq 3 ]
  [ ! -e "$CALLS" ]
}

@test "reports status 3 when install is false and lintlang is missing" {
  export BUILDKITE_PLUGIN_LINTLANG_INSTALL=false
  export BUILDKITE_PLUGIN_LINTLANG_PATH=agents.yaml

  run "$HOOK"

  [ "$status" -eq 3 ]
  [[ "$output" == *"lintlang is not on PATH"* ]]
}

@test "skips the annotation with a warning when buildkite-agent is missing" {
  use_path_lintlang
  export BUILDKITE_PLUGIN_LINTLANG_PATH=agents.yaml
  export BUILDKITE_PLUGIN_LINTLANG_ANNOTATE=true

  run "$HOOK"

  [ "$status" -eq 0 ]
  [[ "$output" == *"buildkite-agent is not on PATH; skipping the annotation"* ]]
}

@test "annotates verdict counts without finding text" {
  require_python
  use_path_lintlang
  stub_buildkite_agent
  export BUILDKITE_PLUGIN_LINTLANG_PATH=agents.yaml
  export BUILDKITE_PLUGIN_LINTLANG_ANNOTATE=true
  export BUILDKITE_STEP_ID=step-1
  export FAKE_LINTLANG_JSON="$BATS_TEST_TMPDIR/report.json"
  cat >"$FAKE_LINTLANG_JSON" <<'EOF'
[{"file": "agents/<b>x|y</b>.yaml", "verdict": "FAIL", "skipped": null,
  "structural_findings": [{"severity": "critical", "description": "SECRET-DESCRIPTION",
                           "evidence": "SECRET-EVIDENCE", "suggestion": "SECRET-SUGGESTION"}],
  "pipeline_findings": [{"severity": "medium", "evidence": "SECRET-PIPELINE"}]},
 {"file": "clean.yaml", "verdict": "PASS", "skipped": null, "structural_findings": []}]
EOF

  run "$HOOK"

  [ "$status" -eq 0 ]
  grep -Fxq "[buildkite-agent][annotate][--style][warning][--context][lintlang-step-1]" "$CALLS"
  grep -Fq "[python3][cwd=$PWD][-I][-][" "$CALLS"
  grep -Fq "[lintlang][scan][--format][json][--][agents.yaml]" "$CALLS"
  grep -Fq "#### LintLang: findings reported" "$ANNOTATION"
  grep -Fq "| <code>agents/&#60;b&#62;x&#124;y&#60;/b&#62;.yaml</code> | FAIL | 1 critical, 1 medium |" "$ANNOTATION"
  grep -Fq "| <code>clean.yaml</code> | PASS | none |" "$ANNOTATION"
  refute_grep SECRET "$ANNOTATION"
}

@test "annotation style is error when the scan fails" {
  require_python
  use_path_lintlang
  stub_buildkite_agent
  export BUILDKITE_PLUGIN_LINTLANG_PATH=agents.yaml
  export BUILDKITE_PLUGIN_LINTLANG_FAIL_ON=fail
  export BUILDKITE_PLUGIN_LINTLANG_ANNOTATE=true
  export FAKE_LINTLANG_STATUS=1

  run "$HOOK"

  [ "$status" -eq 1 ]
  grep -Fq "[--style][error]" "$CALLS"
  grep -Fq "scan failed (exit status 1)" "$ANNOTATION"
}

@test "an annotation failure leaves the scan status unchanged" {
  require_python
  use_path_lintlang
  stub_buildkite_agent
  export BUILDKITE_PLUGIN_LINTLANG_PATH=agents.yaml
  export BUILDKITE_PLUGIN_LINTLANG_ANNOTATE=true
  export FAKE_AGENT_STATUS=1

  run "$HOOK"

  [ "$status" -eq 0 ]
  [[ "$output" == *"the annotation could not be created; the scan status is unchanged"* ]]
}

@test "the sourced hook leaves no shell options or variables behind" {
  use_path_lintlang
  export BUILDKITE_PLUGIN_LINTLANG_PATH=agents.yaml
  export FAKE_LINTLANG_STATUS=1

  run bash -c '. "$1"; hook_status=$?
    for option in errexit nounset pipefail; do
      if shopt -qo "$option"; then echo "leaked option $option"; fi
    done
    echo "status=$hook_status leaked=${SCAN_STATUS-none}${WORKDIR-}${PREFIX-}"' _ "$HOOK"

  [ "$status" -eq 0 ]
  [[ "$output" != *"leaked option"* ]]
  [[ "$output" == *"status=1 leaked=none" ]]
}
