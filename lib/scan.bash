#!/usr/bin/env bash
# LintLang Buildkite plugin: implementation of the command hook.
#
# Exit status
#   0, 1, 2  LintLang's own scan status, passed through unchanged
#   2        invalid plugin configuration (LintLang is not run)
#   3        LintLang could not be installed or started, or its log output was lost
set -uo pipefail

readonly PREFIX="BUILDKITE_PLUGIN_LINTLANG_"
readonly DEFAULT_VERSION="0.10.0"
readonly CONFIG_ERROR=2
readonly SETUP_ERROR=3
readonly VERSION_PATTERN='^[0-9]+(\.[0-9]+)*((a|b|rc)[0-9]+)?(\.post[0-9]+)?(\.dev[0-9]+)?$'

# Remove C0 control bytes other than tab and newline (including ESC, BEL, CR
# and backspace, which Buildkite's log renderer interprets) and DEL, and defuse
# Buildkite log-group markers, so text taken from scanned files cannot restyle,
# link, collapse, hide or overwrite log lines.
log_safe() {
  LC_ALL=C tr -d '\000-\010\013-\037\177' | LC_ALL=C sed -E 's/^(---|\+\+\+|~~~|\^\^\^)/ \1/'
}

warn() { printf 'lintlang plugin: warning: %s\n' "$*" | log_safe >&2; }
config_error() {
  printf 'lintlang plugin: configuration error: %s\n' "$*" | log_safe >&2
  exit "$CONFIG_ERROR"
}
setup_error() {
  printf 'lintlang plugin: %s\n' "$*" | log_safe >&2
  exit "$SETUP_ERROR"
}

# A misspelt option must not silently turn a gate into an advisory scan.
check_known_options() {
  local name option
  for name in ${!BUILDKITE_PLUGIN_LINTLANG_@}; do
    option="${name#"$PREFIX"}"
    case "$option" in
      PATH | DISCOVER | FAIL_ON | BASELINE | VERSION | INSTALL | ANNOTATE) ;;
      PATH_*)
        [[ "${option#PATH_}" =~ ^[0-9]+$ ]] || config_error "unknown option ${name}"
        ;;
      *) config_error "unknown option ${name}" ;;
    esac
  done
}

# Sets the global BOOL to the option's value, or to the default when unset.
read_bool() {
  local var="${PREFIX}$1" label="$2" default="$3"
  if [[ -z "${!var+set}" ]]; then
    BOOL="$default"
    return
  fi
  case "${!var}" in
    true | false) BOOL="${!var}" ;;
    *) config_error "${label} must be true or false" ;;
  esac
}

read_config() {
  local var index=0

  PATHS=()
  if [[ -n "${BUILDKITE_PLUGIN_LINTLANG_PATH+set}" ]]; then
    [[ -n "$BUILDKITE_PLUGIN_LINTLANG_PATH" ]] || config_error "path must not be empty"
    PATHS+=("$BUILDKITE_PLUGIN_LINTLANG_PATH")
  fi
  while var="${PREFIX}PATH_${index}" && [[ -n "${!var+set}" ]]; do
    [[ -n "${!var}" ]] || config_error "path entries must not be empty"
    PATHS+=("${!var}")
    index=$((index + 1))
  done

  if [[ ${#PATHS[@]} -eq 0 ]]; then
    read_bool DISCOVER discover true
  else
    read_bool DISCOVER discover false
  fi
  DISCOVER="$BOOL"
  if [[ "$DISCOVER" == false && ${#PATHS[@]} -eq 0 ]]; then
    config_error "set path, or leave discover enabled"
  fi

  FAIL_ON="${BUILDKITE_PLUGIN_LINTLANG_FAIL_ON-}"
  if [[ -n "${BUILDKITE_PLUGIN_LINTLANG_FAIL_ON+set}" ]]; then
    case "$FAIL_ON" in
      fail | review) ;;
      *) config_error "fail-on must be fail or review" ;;
    esac
  fi

  BASELINE="${BUILDKITE_PLUGIN_LINTLANG_BASELINE-}"
  if [[ -n "${BUILDKITE_PLUGIN_LINTLANG_BASELINE+set}" && -z "$BASELINE" ]]; then
    config_error "baseline must not be empty"
  fi

  VERSION_SET=false
  VERSION="$DEFAULT_VERSION"
  if [[ -n "${BUILDKITE_PLUGIN_LINTLANG_VERSION+set}" ]]; then
    VERSION_SET=true
    VERSION="$BUILDKITE_PLUGIN_LINTLANG_VERSION"
    [[ "$VERSION" =~ $VERSION_PATTERN ]] || config_error "version must be a plain release number such as ${DEFAULT_VERSION}"
  fi

  read_bool INSTALL install true
  INSTALL="$BOOL"
  read_bool ANNOTATE annotate false
  ANNOTATE="$BOOL"
}

make_workdir() {
  local base="${TMPDIR:-/tmp}" checkout
  checkout="$(pwd -P)"
  # Never put the private environment where discovery could sweep it in.
  case "$(cd "$base" 2>/dev/null && pwd -P)/" in
    "$checkout"/*) base=/tmp ;;
  esac
  WORKDIR="$(mktemp -d "${base%/}/lintlang-buildkite.XXXXXX")" ||
    setup_error "could not create a temporary directory"
  trap 'rm -rf -- "$WORKDIR"' EXIT
  WORKDIR="$(cd "$WORKDIR" && pwd)" || setup_error "could not resolve the temporary directory"
}

prepare_lintlang() {
  PYTHON=""
  if [[ "$INSTALL" == true ]]; then
    printf '~~~ Installing LintLang %s\n' "$VERSION"
    command -v python3 >/dev/null 2>&1 ||
      setup_error "python3 is required to install LintLang; or set install: false with lintlang on PATH"
    # Isolated mode (-I) run from the private directory: the checkout, user
    # site-packages and PYTHON* variables cannot supply modules to venv,
    # ensurepip or pip.
    (cd "$WORKDIR" && python3 -I -m venv "$WORKDIR/venv") 2>&1 | log_safe
    [[ "${PIPESTATUS[0]}" -eq 0 ]] ||
      setup_error "python3 -m venv failed; install the Python venv module, or set install: false with lintlang on PATH"
    (cd "$WORKDIR" && "$WORKDIR/venv/bin/python" -I -m pip install --disable-pip-version-check \
      --no-input --quiet --prefer-binary "lintlang==${VERSION}") 2>&1 | log_safe
    [[ "${PIPESTATUS[0]}" -eq 0 ]] || setup_error "pip could not install lintlang==${VERSION}"
    PYTHON="$WORKDIR/venv/bin/python"
    # The scan runs from the checkout, so relative paths resolve there; -I keeps
    # the checkout and PYTHON* variables out of the installed LintLang's imports.
    LINTLANG=("$PYTHON" -I "$WORKDIR/venv/bin/lintlang")
  else
    # A LintLang supplied by the agent runs through its own launcher.
    local lintlang_path
    lintlang_path="$(command -v lintlang)" ||
      setup_error "install is false, but lintlang is not on PATH"
    LINTLANG=("$lintlang_path")
    PYTHON="$(command -v python3 || true)"
  fi

  INSTALLED="$("${LINTLANG[@]}" --version 2>/dev/null)" ||
    setup_error "could not run lintlang --version"
  if [[ "$INSTALL" == true || "$VERSION_SET" == true ]] && [[ "$INSTALLED" != "lintlang ${VERSION}" ]]; then
    setup_error "expected lintlang ${VERSION}, found: ${INSTALLED}"
  fi
}

scan_arguments() {
  SCAN_ARGS=(scan)
  [[ "$DISCOVER" == false ]] || SCAN_ARGS+=(--discover=.)
  [[ -z "$BASELINE" ]] || SCAN_ARGS+=(--baseline "$BASELINE")
  SCAN_ARGS+=("$@")
  SCAN_ARGS+=(--)
  SCAN_ARGS+=(${PATHS[@]+"${PATHS[@]}"})
}

run_scan() {
  local gate=()
  [[ -z "$FAIL_ON" ]] || gate=(--fail-on "$FAIL_ON")
  scan_arguments ${gate[@]+"${gate[@]}"}

  printf '+++ LintLang scan\n'
  { printf 'Running: %s' "$INSTALLED"; printf ' %q' "${SCAN_ARGS[@]}"; printf '\n'; } | log_safe
  "${LINTLANG[@]}" "${SCAN_ARGS[@]}" 2>&1 | log_safe
  local statuses=("${PIPESTATUS[@]}")
  SCAN_STATUS="${statuses[0]}"
  if [[ "${statuses[1]}" -ne 0 ]]; then
    printf 'lintlang plugin: the log filter failed with status %s; scan output may be incomplete\n' \
      "${statuses[1]}" >&2
    if [[ "$SCAN_STATUS" -eq 0 || "$SCAN_STATUS" -gt 128 ]]; then
      SCAN_STATUS="$SETUP_ERROR"
    fi
  fi
}

# Summarize per-file verdicts without copying finding text or evidence out of
# the job log, where the agent's secret redaction applies.
write_annotation() {
  local report="$WORKDIR/report.json" body="$WORKDIR/annotation.md" style context
  command -v buildkite-agent >/dev/null 2>&1 || {
    warn "buildkite-agent is not on PATH; skipping the annotation"
    return 0
  }
  [[ -n "$PYTHON" ]] || {
    warn "python3 is not on PATH; skipping the annotation"
    return 0
  }

  # Report-only rerun of the same inputs. The step status always comes from
  # the scan above.
  scan_arguments --format json
  "${LINTLANG[@]}" "${SCAN_ARGS[@]}" >"$report" 2>/dev/null || true

  "$PYTHON" -I - "$report" "$SCAN_STATUS" "$FAIL_ON" "$INSTALLED" >"$body" <<'PY' || return 1
import json
import sys

report, status, mode, version = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4]
SEVERITIES = ("critical", "high", "medium", "low", "info")
MAX_ROWS = 50


def text(value, limit=300):
    value = str(value)
    if len(value) > limit:
        value = value[: limit - 1] + "…"
    out = []
    for char in value:
        if ord(char) < 32 or 127 <= ord(char) < 160:
            out.append("?")
        elif char.isalnum() or char in " ./-":
            out.append(char)
        else:
            out.append("&#%d;" % ord(char))
    return "".join(out)


try:
    with open(report, encoding="utf-8") as handle:
        results = json.load(handle)
    if not isinstance(results, list) or not all(isinstance(r, dict) for r in results):
        raise ValueError("unexpected report shape")
except (OSError, ValueError):
    results = None

rows, verdicts = [], []
for result in results or []:
    verdict = str(result.get("verdict") or ("SKIPPED" if result.get("skipped") else "UNKNOWN"))
    verdicts.append(verdict)
    counts = dict.fromkeys(SEVERITIES, 0)
    for key, findings in result.items():
        if key.endswith("_findings") and isinstance(findings, list):
            for finding in findings:
                severity = finding.get("severity") if isinstance(finding, dict) else None
                if severity in counts:
                    counts[severity] += 1
    summary = ", ".join("%d %s" % (n, s) for s, n in counts.items() if n) or "none"
    rows.append("| <code>%s</code> | %s | %s |" % (text(result.get("file", "?")), text(verdict), summary))

if status != 0:
    style, headline = "error", "scan failed (exit status %d)" % status
elif results is None:
    style, headline = "info", "scan passed; summary unavailable"
elif any(v not in ("PASS", "SKIPPED") for v in verdicts):
    style, headline = "warning", "findings reported"
else:
    style, headline = "success", "no findings"

print(style)
print("#### LintLang: %s" % headline)
print()
gate = "fail-on: %s" % text(mode) if mode else "advisory (no fail-on)"
print("%s, %s. Finding details are in the job log." % (text(version), gate))
if rows:
    print()
    print("| File | Verdict | Findings |")
    print("| --- | --- | --- |")
    print("\n".join(rows[:MAX_ROWS]))
    if len(rows) > MAX_ROWS:
        print()
        print("%d more file(s) are listed in the job log." % (len(rows) - MAX_ROWS))
PY

  IFS= read -r style <"$body" || return 1
  context="lintlang-${BUILDKITE_STEP_ID:-${BUILDKITE_JOB_ID:-job}}"
  tail -n +2 "$body" | buildkite-agent annotate --style "$style" --context "${context:0:100}"
}

# The agent runs a plugin's command hook instead of the step's command.
warn_ignored_command() {
  local step_command="${BUILDKITE_COMMAND-}"
  if [[ -n "${step_command//[[:space:]]/}" ]]; then
    warn "this step's command does not run: the LintLang plugin replaces the command phase. Use a dedicated step with no command."
  fi
}

main() {
  warn_ignored_command
  check_known_options
  read_config
  make_workdir
  prepare_lintlang
  run_scan
  if [[ "$ANNOTATE" == true ]]; then
    write_annotation || warn "the annotation could not be created; the scan status is unchanged"
  fi
  exit "$SCAN_STATUS"
}

main "$@"
