#!/usr/bin/env sh
# Offline safety tests for the NormaHub install scripts.
#
#   sh tests/run.sh
#
# The suite needs no network, no root and no write access outside a private
# temporary directory. curl is replaced by tests/bin/curl; the model catalog
# comes from tests/fixtures/catalog.json.
#
# SCRIPTS_DIR=<dir> runs the same suite against a reference copy of the
# scripts (used to check that the tests fail without the fixes).
set -eu
umask 022

TESTS_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH='' cd -- "$TESTS_DIR/.." && pwd)
SCRIPTS_DIR=${SCRIPTS_DIR:-$ROOT}
FIXTURE="$TESTS_DIR/fixtures/catalog.json"
KEY=test-key-123

WORK=$(mktemp -d "${TMPDIR:-/tmp}/normahub-tests.XXXXXX")
cleanup() {
  rm -rf "$WORK"
}
trap cleanup EXIT

mkdir -p "$WORK/bin" "$WORK/tmp"
cp "$TESTS_DIR/bin/curl" "$WORK/bin/curl"
chmod 755 "$WORK/bin/curl"
# Inert DNS helpers keep the diagnostic test hermetic and offline.
printf '#!/bin/sh\nexit 1\n' >"$WORK/bin/getent"
printf '#!/bin/sh\nexit 1\n' >"$WORK/bin/nslookup"
chmod 755 "$WORK/bin/getent" "$WORK/bin/nslookup"

OUT="$WORK/stdout"
ERR="$WORK/stderr"

export PATH="$WORK/bin:$PATH"
export TMPDIR="$WORK/tmp"
export CURL_FIXTURE="$FIXTURE"
export CURL_MODE=ok
export CURL_LOG="$WORK/curl.log"

PASS=0
FAIL=0

ok() {
  PASS=$((PASS + 1))
  printf 'ok   %s\n' "$1"
}

no() {
  FAIL=$((FAIL + 1))
  printf 'FAIL %s\n' "$1"
}

check() {
  desc=$1
  shift
  if "$@" >/dev/null 2>&1; then
    ok "$desc"
  else
    no "$desc"
  fi
}

case_home() {
  CASE_HOME="$WORK/$1"
  rm -rf "$CASE_HOME"
  mkdir -p "$CASE_HOME"
}

mode_of() {
  python3 -c 'import os, stat, sys; print("%o" % stat.S_IMODE(os.stat(sys.argv[1]).st_mode))' "$1"
}

json_ok() {
  python3 -c 'import json, sys
with open(sys.argv[1], encoding="utf-8") as handle:
    json.load(handle)' "$1"
}

toml_ok() {
  python3 -c 'import sys, tomllib
with open(sys.argv[1], "rb") as handle:
    tomllib.load(handle)' "$1"
}

# Runs an installer with the API key piped on stdin, exactly as a user would
# do with "echo $KEY | ./install_x.sh".
run_install() {
  tool=$1
  shift
  printf '%s\n' "$KEY" \
    | HOME=$CASE_HOME CURL_LOG=$CURL_LOG sh "$SCRIPTS_DIR/install_$tool.sh" "$@" >"$OUT" 2>"$ERR"
}

# --- syntax gates -----------------------------------------------------------

syntax_rc=0
for file in "$SCRIPTS_DIR"/*.sh "$TESTS_DIR/run.sh" "$TESTS_DIR/bin/curl"; do
  bash -n "$file" || syntax_rc=1
  sh -n "$file" || syntax_rc=1
done
if [ "$syntax_rc" -eq 0 ]; then
  ok "bash -n and sh -n parse every shell script"
else
  no "bash -n and sh -n parse every shell script"
fi

# --- installers: CLI contract -----------------------------------------------

for tool in claude codex opencode; do
  case_home "help-$tool"
  rc=0
  run_install "$tool" --help || rc=$?
  check "install_$tool.sh --help exits 0" test "$rc" -eq 0
  check "install_$tool.sh --help writes nothing" test -z "$(ls -A "$CASE_HOME")"

  case_home "bogus-$tool"
  rc=0
  run_install "$tool" --definitely-not-an-option || rc=$?
  check "install_$tool.sh rejects an unknown option with exit 2" test "$rc" -eq 2
  check "install_$tool.sh rejects an unknown option without writing" test -z "$(ls -A "$CASE_HOME")"

  case_home "dry-$tool"
  : >"$CURL_LOG"
  rc=0
  run_install "$tool" --dry-run || rc=$?
  check "install_$tool.sh --dry-run exits 0" test "$rc" -eq 0
  check "install_$tool.sh --dry-run writes no file" test -z "$(ls -A "$CASE_HOME")"
  check "install_$tool.sh --dry-run makes no network request" test ! -s "$CURL_LOG"
  check "install_$tool.sh --dry-run reports what it would do" grep -q 'dry-run:' "$OUT"

  # A dry run over an existing configuration must leave it byte-identical.
  case_home "dry-keep-$tool"
  mkdir -p "$CASE_HOME/.claude" "$CASE_HOME/.codex" "$CASE_HOME/.config/opencode"
  printf '{ "keep": true }\n' >"$CASE_HOME/.claude/settings.json"
  printf 'model = "keep"\n' >"$CASE_HOME/.codex/config.toml"
  printf '{ "keep": true }\n' >"$CASE_HOME/.config/opencode/opencode.json"
  cp -a "$CASE_HOME" "$WORK/keep-$tool"
  rc=0
  run_install "$tool" --dry-run || rc=$?
  check "install_$tool.sh --dry-run keeps existing files untouched" diff -r "$WORK/keep-$tool" "$CASE_HOME"

  # Closed stdin and no NORMAHUB_API_KEY: the script must explain itself
  # instead of dying silently.
  case_home "nokey-$tool"
  rc=0
  HOME=$CASE_HOME sh "$SCRIPTS_DIR/install_$tool.sh" </dev/null >"$OUT" 2>"$ERR" || rc=$?
  check "install_$tool.sh fails without a key when stdin is empty" test "$rc" -ne 0
  check "install_$tool.sh explains the missing key on stderr" grep -q 'NORMAHUB_API_KEY' "$ERR"

  # Non-interactive install driven by the environment variable.
  case_home "env-$tool"
  rc=0
  HOME=$CASE_HOME CURL_LOG=$CURL_LOG NORMAHUB_API_KEY=$KEY \
    sh "$SCRIPTS_DIR/install_$tool.sh" </dev/null >"$OUT" 2>"$ERR" || rc=$?
  check "install_$tool.sh accepts NORMAHUB_API_KEY" test "$rc" -eq 0
  check "install_$tool.sh keeps stderr quiet on success" test ! -s "$ERR"
done

# --- installers: results ----------------------------------------------------

case_home "result-claude"
run_install claude || true
check "claude: settings.json is valid JSON" json_ok "$CASE_HOME/.claude/settings.json"
check "claude: settings.json is mode 600" test "$(mode_of "$CASE_HOME/.claude/settings.json")" = 600
check "claude: catalog is valid JSON" json_ok "$CASE_HOME/.claude/cache/gateway-models.json"
check "claude: base URL is configured" grep -q 'api.normahub.cc' "$CASE_HOME/.claude/settings.json"
check "claude: image models are filtered out" sh -c "! grep -q claude-image-1 '$CASE_HOME/.claude/settings.json'"

case_home "result-codex"
run_install codex || true
check "codex: config.toml is valid TOML" toml_ok "$CASE_HOME/.codex/config.toml"
check "codex: config.toml is mode 600" test "$(mode_of "$CASE_HOME/.codex/config.toml")" = 600
check "codex: provider table is configured" grep -q 'model_providers.normahub' "$CASE_HOME/.codex/config.toml"
check "codex: Claude models are filtered out" sh -c "! grep -q claude '$CASE_HOME/.codex/normahub-models.json'"

case_home "result-opencode"
run_install opencode || true
check "opencode: opencode.json is valid JSON" json_ok "$CASE_HOME/.config/opencode/opencode.json"
check "opencode: opencode.json is mode 600" test "$(mode_of "$CASE_HOME/.config/opencode/opencode.json")" = 600
check "opencode: both providers are configured" grep -q 'normahub-anthropic' "$CASE_HOME/.config/opencode/opencode.json"

# --- installers: permissions of pre-existing directories --------------------

case_home "perm"
mkdir -p "$CASE_HOME/.claude"
chmod 755 "$CASE_HOME/.claude"
run_install claude || true
check "installer does not narrow the mode of an existing config directory" \
  test "$(mode_of "$CASE_HOME/.claude")" = 755

# --- installers: idempotency ------------------------------------------------

case_home "idem"
for tool in claude codex opencode; do
  run_install "$tool" || true
done
cp -a "$CASE_HOME" "$WORK/idem-once"
for tool in claude codex opencode; do
  run_install "$tool" || true
done
check "a second run is byte-for-byte idempotent" diff -r "$WORK/idem-once" "$CASE_HOME"

# --- installers: crash safety ----------------------------------------------

# A short file-size limit simulates a full disk in the middle of the write:
# the pre-existing 200 KB user configuration must survive intact.
case_home "crash"
mkdir -p "$CASE_HOME/.claude"
python3 - "$CASE_HOME/.claude/settings.json" <<'PY'
import json
import sys

keep = {"env": {"KEEP-ME": "x" * 200000}, "permissions": {"allow": ["Bash"]}}
with open(sys.argv[1], "w", encoding="utf-8") as handle:
    json.dump(keep, handle)
PY
rc=0
(
  ulimit -f 32
  printf '%s\n' "$KEY" | HOME=$CASE_HOME CURL_LOG=$CURL_LOG \
    sh "$SCRIPTS_DIR/install_claude.sh" >/dev/null 2>&1
) || rc=$?
check "a failed write makes the installer fail" test "$rc" -ne 0
check "a failed write leaves the existing settings.json valid" json_ok "$CASE_HOME/.claude/settings.json"
check "a failed write preserves the existing settings.json content" \
  grep -q 'KEEP-ME' "$CASE_HOME/.claude/settings.json"

# --- installers: curl compatibility and hardening ---------------------------

case_home "oldcurl"
rc=0
printf '%s\n' "$KEY" | CURL_MODE=old HOME=$CASE_HOME CURL_LOG=$CURL_LOG \
  sh "$SCRIPTS_DIR/install_opencode.sh" >/dev/null 2>&1 || rc=$?
check "installer works with curl older than 7.71 (no --retry-all-errors)" test "$rc" -eq 0

case_home "timeouts"
: >"$CURL_LOG"
run_install opencode || true
check "catalog download has a connect timeout" grep -q -- '--connect-timeout' "$CURL_LOG"
check "catalog download has a total timeout" grep -q -- '--max-time' "$CURL_LOG"

# --- installers: terminal safety -------------------------------------------

case_home "echo"
if python3 - "$SCRIPTS_DIR/install_claude.sh" "$CASE_HOME" "$PATH" <<'PY'
import os
import pty
import select
import signal
import sys
import termios
import time

script, home, path = sys.argv[1], sys.argv[2], sys.argv[3]

pid, fd = pty.fork()
if pid == 0:
    env = dict(os.environ, HOME=home, PATH=path)
    os.execvpe("sh", ["sh", script], env)

time.sleep(1.0)
os.kill(pid, signal.SIGINT)            # Ctrl-C while the key is being read
time.sleep(0.5)
try:
    while select.select([fd], [], [], 0.2)[0]:
        os.read(fd, 4096)
except OSError:
    pass

echo_restored = bool(termios.tcgetattr(fd)[3] & termios.ECHO)
_, status = os.waitpid(pid, 0)
exit_code = os.waitstatus_to_exitcode(status)

if echo_restored and exit_code == 130:
    sys.exit(0)
sys.stderr.write(f"echo_restored={echo_restored} exit_code={exit_code}\n")
sys.exit(1)
PY
then
  ok "Ctrl-C at the key prompt restores terminal echo and exits 130"
else
  no "Ctrl-C at the key prompt restores terminal echo and exits 130"
fi

# --- check_normahub.sh ------------------------------------------------------

case_home "check"
: >"$CURL_LOG"
rc=0
NORMAHUB_API_KEY=SECRET-KEY-123 CURL_LOG=$CURL_LOG \
  sh "$SCRIPTS_DIR/check_normahub.sh" </dev/null >"$OUT" 2>"$ERR" || rc=$?
check "check_normahub.sh succeeds against a healthy gateway" test "$rc" -eq 0
check "check_normahub.sh keeps the key out of the curl argv" \
  sh -c "! grep -q 'ARGV:.*SECRET-KEY-123' '$CURL_LOG'"
check "check_normahub.sh still sends the key through stdin" \
  grep -q 'STDIN: header = "Authorization: Bearer SECRET-KEY-123"' "$CURL_LOG"

: >"$CURL_LOG"
rc=0
CURL_LOG=$CURL_LOG sh "$SCRIPTS_DIR/check_normahub.sh" SECRET-ARG-123 </dev/null \
  >"$OUT" 2>"$ERR" || rc=$?
check "check_normahub.sh warns when the key is passed as an argument" \
  grep -q 'NORMAHUB_API_KEY' "$ERR"
check "check_normahub.sh keeps an argument key out of the curl argv" \
  sh -c "! grep -q 'ARGV:.*SECRET-ARG-123' '$CURL_LOG'"

rc=0
CURL_MODE=fail CURL_LOG=$CURL_LOG sh "$SCRIPTS_DIR/check_normahub.sh" --help </dev/null \
  >/dev/null 2>&1 || rc=$?
check "check_normahub.sh --help exits 0" test "$rc" -eq 0

rc=0
CURL_MODE=fail CURL_LOG=$CURL_LOG sh "$SCRIPTS_DIR/check_normahub.sh" --nope </dev/null \
  >/dev/null 2>&1 || rc=$?
check "check_normahub.sh rejects an unknown option with exit 2" test "$rc" -eq 2

rc=0
CURL_MODE=fail CURL_LOG=$CURL_LOG sh "$SCRIPTS_DIR/check_normahub.sh" </dev/null \
  >"$OUT" 2>&1 || rc=$?
check "check_normahub.sh reports a dead gateway as a failure" test "$rc" -ne 0
check "check_normahub.sh does not print a timing OK line for a dead gateway" \
  sh -c "! grep -q 'OK.*DNS: 0.000s' '$OUT'"
check "check_normahub.sh prints an explicit FAIL for the dead gateway" \
  grep -q '\[FAIL\]' "$OUT"

# --- summary ----------------------------------------------------------------

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
if [ "$FAIL" -ne 0 ]; then
  exit 1
fi
