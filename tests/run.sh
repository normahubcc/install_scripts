#!/usr/bin/env sh
# Offline cross-shell safety & conformance tests for NormaHub install_scripts.
# Works cleanly under sh (dash), bash, and busybox sh.
set -eu
umask 022

TESTS_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH='' cd -- "$TESTS_DIR/.." && pwd)
SCRIPTS_DIR=${SCRIPTS_DIR:-$ROOT}
FIXTURE="$TESTS_DIR/fixtures/catalog.json"
KEY=nr_hub_test_key_123

WORK=$(mktemp -d "${TMPDIR:-/tmp}/normahub-tests.XXXXXX")
cleanup() {
  rm -rf "$WORK"
}
trap cleanup EXIT

mkdir -p "$WORK/bin" "$WORK/tmp"
cp "$TESTS_DIR/bin/curl" "$WORK/bin/curl"
chmod 755 "$WORK/bin/curl"
# Deterministic offline DNS stubs (avoid host network lookup).
printf '#!/bin/sh\necho "198.51.100.10 api.normahub.cc"\n' >"$WORK/bin/getent"
printf '#!/bin/sh\nexit 1\n' >"$WORK/bin/dig"
printf '#!/bin/sh\nexit 1\n' >"$WORK/bin/dscacheutil"
chmod 755 "$WORK/bin/getent" "$WORK/bin/dig" "$WORK/bin/dscacheutil"

OUT="$WORK/stdout"
ERR="$WORK/stderr"

export PATH="$WORK/bin:$PATH"
export TMPDIR="$WORK/tmp"
export CURL_FIXTURE="$FIXTURE"
export CURL_MODE=ok
unset XDG_CONFIG_HOME OPENCODE_CONFIG_DIR CODEX_HOME CLAUDE_CONFIG_DIR CONTINUE_GLOBAL_DIR
export CURL_LOG="$WORK/curl.log"
export NORMAHUB_NO_TTY=1
export PYTHONDONTWRITEBYTECODE=1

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
  python3 -c 'import sys
try:
    import tomllib
except ModuleNotFoundError:
    import tomli as tomllib
with open(sys.argv[1], "rb") as handle:
    tomllib.load(handle)' "$1"
}

run_install() {
  script=$1
  shift
  printf '%s\n' "$KEY" \
    | HOME=$CASE_HOME CURL_LOG=$CURL_LOG sh "$SCRIPTS_DIR/$script" "$@" >"$OUT" 2>"$ERR"
}

# --- Build drift & syntax gates ---------------------------------------------

check "scripts/build.py --check reports no drift" \
  python3 "$ROOT/scripts/build.py" --check

if command -v sha256sum >/dev/null 2>&1; then
  check "sha256sum -c SHA256SUMS passes" \
    sh -c "cd '$ROOT' && sha256sum -c SHA256SUMS"
fi

syntax_rc=0
for file in "$SCRIPTS_DIR"/*.sh "$ROOT/src/unix/common.sh" "$ROOT/src/unix/doctor.sh" "$TESTS_DIR/run.sh" "$TESTS_DIR/bin/curl"; do
  sh -n "$file" || syntax_rc=1
  if command -v bash >/dev/null 2>&1; then
    bash -n "$file" || syntax_rc=1
  fi
done
if [ "$syntax_rc" -eq 0 ]; then
  ok "sh -n and bash -n parse every shell script"
else
  no "sh -n and bash -n parse every shell script"
fi

# --- CLI contract across all 4 installers -----------------------------------

for script in install.sh install_claude.sh install_codex.sh install_opencode.sh install_continue.sh install_roo.sh install_cline.sh install_cursor.sh; do
  case_home "help-$script"
  rc=0
  run_install "$script" --help || rc=$?
  check "$script --help exits 0" test "$rc" -eq 0
  check "$script --help writes nothing" test -z "$(ls -A "$CASE_HOME")"

  case_home "bogus-$script"
  rc=0
  run_install "$script" --definitely-not-an-option || rc=$?
  check "$script rejects unknown option with exit 2" test "$rc" -eq 2
  check "$script unknown option writes nothing" test -z "$(ls -A "$CASE_HOME")"

  case_home "dry-$script"
  : >"$CURL_LOG"
  rc=0
  run_install "$script" --dry-run || rc=$?
  check "$script --dry-run exits 0" test "$rc" -eq 0
  check "$script --dry-run writes no file" test -z "$(ls -A "$CASE_HOME")"
  check "$script --dry-run makes no network request" test ! -s "$CURL_LOG"
  check "$script --dry-run reports target actions" grep -q 'dry-run:' "$OUT"

  case_home "nokey-$script"
  rc=0
  HOME=$CASE_HOME sh "$SCRIPTS_DIR/$script" </dev/null >"$OUT" 2>"$ERR" || rc=$?
  check "$script fails without key when stdin empty" test "$rc" -ne 0
  check "$script mentions NORMAHUB_API_KEY on stderr" grep -q 'NORMAHUB_API_KEY' "$ERR"

  case_home "env-$script"
  rc=0
  HOME=$CASE_HOME CURL_LOG=$CURL_LOG NORMAHUB_API_KEY=$KEY \
    sh "$SCRIPTS_DIR/$script" </dev/null >"$OUT" 2>"$ERR" || rc=$?
  check "$script accepts NORMAHUB_API_KEY" test "$rc" -eq 0
  check "$script keeps stderr quiet on success" test ! -s "$ERR"

  # Test --api-key-file
  case_home "keyfile-$script"
  kf="$WORK/secret-$script.txt"
  printf '%s\n' "$KEY" >"$kf"
  chmod 600 "$kf"
  rc=0
  HOME=$CASE_HOME CURL_LOG=$CURL_LOG \
    sh "$SCRIPTS_DIR/$script" --api-key-file "$kf" </dev/null >"$OUT" 2>"$ERR" || rc=$?
  check "$script accepts --api-key-file" test "$rc" -eq 0
done

# Reject --model with install.sh --tool all
case_home "bad-model-all"
rc=0
HOME=$CASE_HOME NORMAHUB_API_KEY=$KEY sh "$SCRIPTS_DIR/install.sh" --tool all --model gpt-6.2-sol \
  </dev/null >"$OUT" 2>"$ERR" || rc=$?
check "install.sh rejects --model combined with --tool all (exit 2)" test "$rc" -eq 2

# Reject whitespace / newline / control characters in keys
for badkey in "has space" "has	tab" "has
newline"; do
  case_home "badkey-install"
  rc=0
  HOME=$CASE_HOME NORMAHUB_API_KEY="$badkey" sh "$SCRIPTS_DIR/install_claude.sh" \
    </dev/null >"$OUT" 2>"$ERR" || rc=$?
  check "install_claude.sh rejects key containing whitespace/control byte" test "$rc" -eq 2

  rc=0
  HOME=$CASE_HOME NORMAHUB_API_KEY="$badkey" sh "$SCRIPTS_DIR/check_normahub.sh" \
    </dev/null >"$OUT" 2>"$ERR" || rc=$?
  check "check_normahub.sh rejects key containing whitespace/control byte (anti-curl-injection)" test "$rc" -eq 2
done

# API key verification failures + --skip-verify + captive portal HTML
case_home "verify-401"
rc=0
(CURL_MODE=401 run_install install_claude.sh) || rc=$?
check "install_claude.sh fails cleanly on 401 invalid API key" test "$rc" -ne 0
check "install_claude.sh writes no settings.json after 401" test ! -e "$CASE_HOME/.claude/settings.json"

case_home "verify-402"
rc=0
(CURL_MODE=402 run_install install_claude.sh) || rc=$?
check "install_claude.sh fails cleanly on 402 depleted balance" test "$rc" -ne 0

case_home "skip-verify"
rc=0
(CURL_MODE=401 run_install install_claude.sh --skip-verify) || rc=$?
check "install_claude.sh --skip-verify skips live auth check" test "$rc" -eq 0

case_home "captive-html"
rc=0
(CURL_MODE=html run_install install_claude.sh --skip-verify) || rc=$?
check "installer rejects captive-portal HTML payload cleanly" test "$rc" -ne 0
check "installer captive-portal rejection mentions HTML" grep -qi 'HTML' "$ERR"

# --- Claude Code assertions -------------------------------------------------

case_home "result-claude"
mkdir -p "$CASE_HOME/.claude"
printf '{"env":{"ANTHROPIC_DEFAULT_FABLE_MODEL":"stale-fable","CUSTOM_VAR":"keep"}}\n' >"$CASE_HOME/.claude/settings.json"
printf '{"theme":"dark"}\n' >"$CASE_HOME/.claude.json"
rc=0
run_install install_claude.sh || rc=$?
check "claude: install exits 0" test "$rc" -eq 0
check "claude: settings.json valid JSON and mode 600" sh -c "
  test '$(mode_of "$CASE_HOME/.claude/settings.json")' = 600
"
check "claude: deep functional assertions match 2026 contract" python3 - "$CASE_HOME" <<'PY'
import json, sys
from pathlib import Path
home = Path(sys.argv[1])
settings = json.loads((home / ".claude/settings.json").read_text())
env = settings["env"]
assert env["ANTHROPIC_BASE_URL"] == "https://api.normahub.cc", env["ANTHROPIC_BASE_URL"]
assert env["ANTHROPIC_AUTH_TOKEN"] == "nr_hub_test_key_123"
assert env["CUSTOM_VAR"] == "keep"
assert "ANTHROPIC_DEFAULT_FABLE_MODEL" not in env
assert env["ANTHROPIC_DEFAULT_SONNET_MODEL"] == "claude-sonnet-5-5"
assert env["ANTHROPIC_DEFAULT_OPUS_MODEL"] == "claude-opus-5-5"
assert env["ANTHROPIC_DEFAULT_HAIKU_MODEL"] == "claude-fable-5"
assert settings["model"] == "claude-sonnet-5-5"

cat_ids = [m["id"] for m in json.loads((home / ".claude/cache/gateway-models.json").read_text())["data"]]
assert "claude-opus-5-5" in cat_ids
assert "claude-fable-5-2" not in cat_ids, "must exclude models lacking /v1/messages"
assert "grok-imagine-video" not in cat_ids
assert "gpt-image-2" not in cat_ids

cj = json.loads((home / ".claude.json").read_text())
assert cj["hasCompletedOnboarding"] is True
assert cj["theme"] == "dark"
PY

# --- Codex assertions -------------------------------------------------------

case_home "result-codex"
mkdir -p "$CASE_HOME/.codex"
cat <<'TOML' >"$CASE_HOME/.codex/config.toml"
  model = "old-dead-model"
multiline_note = """
[not.a.table]
experimental_bearer_token = "untouched"
"""

[model_providers.normahub]
name = "Old"
[model_providers.normahub.http_headers]
X-Old = "gone"

[model_providers.other]
name = "OtherProvider"
TOML
rc=0
run_install install_codex.sh || rc=$?
check "codex: install exits 0" test "$rc" -eq 0
check "codex: config.toml is valid TOML and mode 600" sh -c "
  test '$(mode_of "$CASE_HOME/.codex/config.toml")' = 600
"
check "codex: valid TOML parse" toml_ok "$CASE_HOME/.codex/config.toml"
check "codex: uses env_key by default, ranks gpt-6.2-sol, preserves multiline & subtables" python3 - "$CASE_HOME" <<'PY'
import json, sys
try:
    import tomllib
except ModuleNotFoundError:
    import tomli as tomllib
from pathlib import Path
home = Path(sys.argv[1])
cfg_text = (home / ".codex/config.toml").read_text()
cfg = tomllib.loads(cfg_text)
assert cfg["model"] == "gpt-6.2-sol", cfg["model"]
assert cfg["model_provider"] == "normahub"
assert "[not.a.table]" in cfg["multiline_note"]
assert cfg["model_providers"]["other"]["name"] == "OtherProvider"
assert "http_headers" not in cfg["model_providers"]["normahub"]
nh = cfg["model_providers"]["normahub"]
assert nh["env_key"] == "NORMAHUB_API_KEY"
assert "experimental_bearer_token" not in nh
assert Path(cfg["model_catalog_json"]).is_absolute()

cat = json.loads((home / ".codex/normahub-models.json").read_text())["models"]
by_slug = {m["slug"]: m for m in cat}
assert "claude-opus-5-5" not in by_slug
assert "grok-imagine-image" not in by_slug
assert "grok-imagine-video" not in by_slug
assert by_slug["gpt-6.2-sol"]["input_modalities"] == ["text"]
assert by_slug["deepseek-v4.1-flash-1017"]["input_modalities"] == ["text", "image"]
PY

case_home "codex-inline"
rc=0
run_install install_codex.sh --inline-key || rc=$?
check "codex --inline-key stores experimental_bearer_token safely" python3 - "$CASE_HOME" <<'PY'
import sys
try:
    import tomllib
except ModuleNotFoundError:
    import tomli as tomllib
from pathlib import Path
cfg = tomllib.loads((Path(sys.argv[1]) / ".codex/config.toml").read_text())
assert cfg["model_providers"]["normahub"]["experimental_bearer_token"] == "nr_hub_test_key_123"
assert "env_key" not in cfg["model_providers"]["normahub"]
PY

# --- OpenCode (JSONC + XDG + URL without /v1) assertions --------------------

case_home "result-opencode"
xdg="$CASE_HOME/xdg"
mkdir -p "$xdg/opencode"
cat <<'JSONC' >"$xdg/opencode/opencode.jsonc"
{
  // existing comment
  "model": "normahub/gpt-5.5", /* dead model */
  "theme": "tokyo",
}
JSONC
rc=0
printf '%s\n' "$KEY" | HOME=$CASE_HOME XDG_CONFIG_HOME="$xdg" CURL_LOG=$CURL_LOG \
  sh "$SCRIPTS_DIR/install_opencode.sh" >"$OUT" 2>"$ERR" || rc=$?
check "opencode: updates XDG opencode.jsonc cleanly" test "$rc" -eq 0
check "opencode: verifies providers, anthropic baseURL without /v1, {env:...} auth" python3 - "$xdg/opencode/opencode.jsonc" <<'PY'
import json, sys
from pathlib import Path
cfg = json.loads(Path(sys.argv[1]).read_text())
assert cfg["theme"] == "tokyo"
assert cfg["model"] == "normahub/gpt-6.2-sol", cfg["model"]
p = cfg["provider"]
assert p["normahub"]["options"]["baseURL"] == "https://api.normahub.cc/v1"
assert p["normahub"]["options"]["apiKey"] == "{env:NORMAHUB_API_KEY}"
assert p["normahub-anthropic"]["options"]["baseURL"] == "https://api.normahub.cc"
assert p["normahub-anthropic"]["options"]["apiKey"] == "{env:NORMAHUB_API_KEY}"
assert "claude-opus-5-5" in p["normahub-anthropic"]["models"]
assert "claude-fable-5-2" in p["normahub"]["models"], "no /v1/messages -> route to openai provider"
assert p["normahub"]["models"]["gpt-6.2-sol"]["modalities"]["input"] == ["text"]
assert p["normahub"]["models"]["deepseek-v4.1-flash-1017"]["modalities"]["input"] == ["text", "image"]
PY

# --- Unified install.sh + curl|sh piped script simulation + symlinks --------

case_home "piped-script"
rc=0
kf="$WORK/pipe-key.txt"
printf '%s\n' "$KEY" >"$kf"
{ cat "$SCRIPTS_DIR/install_claude.sh"; true; } \
  | HOME=$CASE_HOME CURL_LOG=$CURL_LOG sh -s -- --api-key-file "$kf" >"$OUT" 2>"$ERR" || rc=$?
check "piped script (install_claude.sh | sh) succeeds cleanly" test "$rc" -eq 0

case_home "symlink-preserve"
mkdir -p "$CASE_HOME/dotfiles" "$CASE_HOME/.claude"
printf '{"env":{"KEEP":"1"}}\n' >"$CASE_HOME/dotfiles/claude-settings.json"
ln -s "$CASE_HOME/dotfiles/claude-settings.json" "$CASE_HOME/.claude/settings.json"
chmod 755 "$CASE_HOME/.claude"
run_install install_claude.sh
check "symlink dotfile stays a symlink after update" test -L "$CASE_HOME/.claude/settings.json"
check "existing directory keeps mode 755" test "$(mode_of "$CASE_HOME/.claude")" = 755

# --- Idempotency, --sync-models, --uninstall, --restore ---------------------

case_home "idem-lifecycle"
HOME=$CASE_HOME NORMAHUB_API_KEY=$KEY sh "$SCRIPTS_DIR/install.sh" --tool all </dev/null >"$OUT" 2>"$ERR"
mkdir -p "$WORK/idem-snap"
cp -R "$CASE_HOME"/. "$WORK/idem-snap/"
HOME=$CASE_HOME NORMAHUB_API_KEY=$KEY sh "$SCRIPTS_DIR/install.sh" --tool all </dev/null >"$OUT" 2>"$ERR"
check "second run of install.sh --tool all is byte-identical (no duplicate backups)" diff -r "$WORK/idem-snap" "$CASE_HOME"

rc=0
HOME=$CASE_HOME sh "$SCRIPTS_DIR/install.sh" --tool all --sync-models </dev/null >"$OUT" 2>"$ERR" || rc=$?
check "install.sh --sync-models succeeds without API key" test "$rc" -eq 0

# Pre-seed an existing config, install over it (creating backup), uninstall, then restore.
case_home "backup-restore"
mkdir -p "$CASE_HOME/.claude" "$CASE_HOME/.codex"
printf '{"customUserKey": 42}\n' >"$CASE_HOME/.claude/settings.json"
printf 'user_setting = "before"\n' >"$CASE_HOME/.codex/config.toml"
HOME=$CASE_HOME NORMAHUB_API_KEY=$KEY sh "$SCRIPTS_DIR/install.sh" --tool all </dev/null >"$OUT" 2>"$ERR"
check "backup created inside .claude/.normahub-backups" sh -c "ls '$CASE_HOME/.claude/.normahub-backups'/settings.json.*.bak >/dev/null 2>&1"
check "backup permissions are mode 600" sh -c "
  b=\$(ls '$CASE_HOME/.claude/.normahub-backups'/settings.json.*.bak | head -n 1)
  test \"\$(python3 -c 'import os,stat,sys; print(\"%o\"%stat.S_IMODE(os.stat(sys.argv[1]).st_mode))' \"\$b\")\" = 600
"
HOME=$CASE_HOME sh "$SCRIPTS_DIR/install.sh" --tool all --uninstall </dev/null >"$OUT" 2>"$ERR"
check "uninstall removes NormaHub provider from Codex config.toml" sh -c "! grep -q 'model_providers.normahub' '$CASE_HOME/.codex/config.toml'"
check "uninstall removes NormaHub ANTHROPIC_BASE_URL from Claude settings.json" sh -c "! grep -q 'api.normahub.cc' '$CASE_HOME/.claude/settings.json'"
HOME=$CASE_HOME sh "$SCRIPTS_DIR/install.sh" --tool all --restore </dev/null >"$OUT" 2>"$ERR"
check "restore brings back original customUserKey in Claude settings.json" grep -q 'customUserKey' "$CASE_HOME/.claude/settings.json"
check "restore removes NormaHub gateway URL after install -> uninstall -> restore" sh -c "! grep -q 'api.normahub.cc' '$CASE_HOME/.claude/settings.json'"
check "restore brings back original user_setting in Codex config.toml" grep -q 'user_setting' "$CASE_HOME/.codex/config.toml"
check "restore does not re-install NormaHub Codex provider" sh -c "! grep -q 'model_providers.normahub' '$CASE_HOME/.codex/config.toml'"

# --- Crash safety (disk full simulation) ------------------------------------

case_home "crash"
mkdir -p "$CASE_HOME/.claude"
python3 - "$CASE_HOME/.claude/settings.json" <<'PY'
import json, sys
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
check "failed write returns non-zero" test "$rc" -ne 0
check "failed write preserves valid JSON and KEEP-ME" sh -c "
  python3 -c 'import json; d=json.load(open(\"$CASE_HOME/.claude/settings.json\")); assert \"KEEP-ME\" in d[\"env\"]'
"

# --- old curl & Ctrl-C PTY echo safety --------------------------------------

case_home "oldcurl"
rc=0
printf '%s\n' "$KEY" | CURL_MODE=old HOME=$CASE_HOME CURL_LOG=$CURL_LOG \
  sh "$SCRIPTS_DIR/install_opencode.sh" >/dev/null 2>&1 || rc=$?
check "works with curl older than 7.71 (no --retry-all-errors)" test "$rc" -eq 0

case_home "echo"
if python3 - "$SCRIPTS_DIR/install_claude.sh" "$CASE_HOME" "$PATH" <<'PY'
import os, pty, select, signal, sys, termios, time
script, home, path = sys.argv[1], sys.argv[2], sys.argv[3]
pid, fd = pty.fork()
if pid == 0:
    os.execvpe("sh", ["sh", script], dict(os.environ, HOME=home, PATH=path))

captured = bytearray()
deadline = time.monotonic() + 3.0
while time.monotonic() < deadline and b"API key:" not in captured:
    if select.select([fd], [], [], 0.1)[0]:
        try:
            chunk = os.read(fd, 4096)
            if not chunk:
                break
            captured.extend(chunk)
        except OSError:
            break

time.sleep(0.15)
try:
    os.write(fd, b"\x03")
except OSError:
    pass
try:
    os.killpg(pid, signal.SIGINT)
except ProcessLookupError:
    pass

echo_restored = False
status = None
wait_deadline = time.monotonic() + 5.0
while time.monotonic() < wait_deadline:
    try:
        echo_restored = bool(termios.tcgetattr(fd)[3] & termios.ECHO)
    except termios.error:
        pass
    try:
        while select.select([fd], [], [], 0.02)[0]:
            if not os.read(fd, 4096):
                break
    except OSError:
        pass
    waited_pid, st = os.waitpid(pid, os.WNOHANG)
    if waited_pid == pid:
        status = st
        break
    time.sleep(0.05)

if status is None:
    try:
        os.killpg(pid, signal.SIGKILL)
    except ProcessLookupError:
        pass
    os.waitpid(pid, 0)
    os.close(fd)
    sys.exit(1)

try:
    echo_restored = bool(termios.tcgetattr(fd)[3] & termios.ECHO)
except termios.error:
    pass
os.close(fd)
exit_code = os.waitstatus_to_exitcode(status)
sys.exit(0 if (echo_restored and exit_code == 130) else 1)
PY
then
  ok "Ctrl-C at key prompt restores terminal echo and exits 130"
else
  no "Ctrl-C at key prompt restores terminal echo and exits 130"
fi

# --- doctor.sh & check_normahub.sh ------------------------------------------

case_home "doctor"
: >"$CURL_LOG"
rc=0
HOME=$CASE_HOME NORMAHUB_API_KEY=SECRET-KEY-123 CURL_LOG=$CURL_LOG \
  sh "$SCRIPTS_DIR/check_normahub.sh" --no-color </dev/null >"$OUT" 2>"$ERR" || rc=$?
check "check_normahub.sh succeeds against healthy gateway" test "$rc" -eq 0
check "check_normahub.sh keeps key out of curl argv" sh -c "! grep -q 'ARGV:.*SECRET-KEY-123' '$CURL_LOG'"
check "check_normahub.sh passes key via stdin" grep -q 'STDIN: header = "Authorization: Bearer SECRET-KEY-123"' "$CURL_LOG"

: >"$CURL_LOG"
rc=0
printf '%s\n' "STDIN-SECRET-999" | HOME=$CASE_HOME CURL_LOG=$CURL_LOG \
  sh "$SCRIPTS_DIR/doctor.sh" --api-key-stdin --json >"$OUT" 2>"$ERR" || rc=$?
check "doctor.sh --api-key-stdin --json exits 0 and emits valid redacted JSON" python3 - "$OUT" <<'PY'
import json, sys
raw = open(sys.argv[1]).read()
assert "STDIN-SECRET-999" not in raw
data = json.loads(raw)
assert data["errors"] == 0
assert data["auth_status"] == "valid"
PY

for badmode in 401 402 403 429 502_gw badssl html fail; do
  rc=0
  HOME=$CASE_HOME CURL_MODE="$badmode" NORMAHUB_API_KEY="$KEY" \
    sh "$SCRIPTS_DIR/doctor.sh" --no-color </dev/null >"$OUT" 2>"$ERR" || rc=$?
  check "doctor.sh fails (non-zero) on CURL_MODE=$badmode" test "$rc" -ne 0
done

# Local config audit detects broken /v1 in ANTHROPIC_BASE_URL
case_home "doctor-local-audit"
mkdir -p "$CASE_HOME/.claude"
printf '{"env":{"ANTHROPIC_BASE_URL":"https://api.normahub.cc/v1"}}\n' >"$CASE_HOME/.claude/settings.json"
chmod 600 "$CASE_HOME/.claude/settings.json"
rc=0
HOME=$CASE_HOME sh "$SCRIPTS_DIR/doctor.sh" --no-color </dev/null >"$OUT" 2>"$ERR" || rc=$?
check "doctor.sh fails when local Claude settings.json mistakenly appends /v1" test "$rc" -ne 0
check "doctor.sh reports /v1 misconfiguration clearly" grep -q 'must NOT include /v1' "$OUT"

# --- Synthetic chaos scenarios ----------------------------------------------

# 1. Stdin keys WITHOUT trailing newline across default stdin, --api-key-stdin, and doctor.sh
case_home "no-nl-stdin"
rc=0
printf '%s' "$KEY" | HOME=$CASE_HOME CURL_LOG=$CURL_LOG \
  sh "$SCRIPTS_DIR/install_claude.sh" >"$OUT" 2>"$ERR" || rc=$?
check "install_claude.sh accepts piped stdin key without trailing newline" test "$rc" -eq 0

rc=0
printf '%s' "$KEY" | HOME=$CASE_HOME CURL_LOG=$CURL_LOG \
  sh "$SCRIPTS_DIR/install_codex.sh" --api-key-stdin >"$OUT" 2>"$ERR" || rc=$?
check "install_codex.sh --api-key-stdin accepts key without trailing newline" test "$rc" -eq 0

rc=0
printf '%s' "NO-NL-DOC-KEY" | HOME=$CASE_HOME CURL_LOG=$CURL_LOG \
  sh "$SCRIPTS_DIR/doctor.sh" --api-key-stdin --json >"$OUT" 2>"$ERR" || rc=$?
check "doctor.sh --api-key-stdin accepts key without trailing newline" python3 - "$OUT" "$rc" <<'PY'
import json, sys
assert int(sys.argv[2]) == 0
d = json.loads(open(sys.argv[1]).read())
assert d["auth_status"] == "valid"
PY

# 2. CLI traps: --model --dry-run, --uninstall --restore, unset HOME with CODEX_HOME, TMPDIR=/, leading - key
case_home "cli-traps"
rc=0
HOME=$CASE_HOME sh "$SCRIPTS_DIR/install_claude.sh" --model --dry-run </dev/null >"$OUT" 2>"$ERR" || rc=$?
check "rejects flag token '--dry-run' consumed as value for --model (exit 2)" test "$rc" -eq 2

rc=0
HOME=$CASE_HOME sh "$SCRIPTS_DIR/install_claude.sh" --uninstall --restore </dev/null >"$OUT" 2>"$ERR" || rc=$?
check "rejects conflicting --uninstall --restore flags (exit 2)" test "$rc" -eq 2

rc=0
(unset HOME; CODEX_HOME="$CASE_HOME/.codex" sh "$SCRIPTS_DIR/install_codex.sh" --dry-run </dev/null >"$OUT" 2>"$ERR") || rc=$?
check "install_codex.sh --dry-run succeeds cleanly when HOME is unset and CODEX_HOME is set" test "$rc" -eq 0

rc=0
HOME=$CASE_HOME CURL_LOG=$CURL_LOG TMPDIR="$WORK/tmp/" sh "$SCRIPTS_DIR/check_normahub.sh" -- -nr_hub_leading_dash </dev/null >"$OUT" 2>"$ERR" || rc=$?
check "check_normahub.sh accepts '-- -key' and trailing-slash TMPDIR" test "$rc" -eq 0
check "doctor.sh normalizes TMPDIR=/ without double slash" grep -Fq '_nh_tmp_prefix' "$SCRIPTS_DIR/doctor.sh"

# 3. $HOME containing spaces & single quote, plus OpenCode JSONC headers-before-baseURL + doctor.sh error isolation
case_home "space'quote home"
mkdir -p "$CASE_HOME/.claude" "$CASE_HOME/.codex" "$CASE_HOME/.config/opencode"
printf '{"env":{"ANTHROPIC_BASE_URL":"https://api.normahub.cc/v1"}}\n' >"$CASE_HOME/.claude/settings.json"
chmod 600 "$CASE_HOME/.claude/settings.json"
# Unreadable codex config.toml MUST NOT hide Claude /v1 FAIL or OpenCode /v1 FAIL in Step 5
printf 'secret = "unreadable"\n' >"$CASE_HOME/.codex/config.toml"
chmod 000 "$CASE_HOME/.codex/config.toml"
cat <<'JSONC' >"$CASE_HOME/.config/opencode/opencode.jsonc"
{
  // OpenCode provider with headers BEFORE baseURL
  "provider": {
    "normahub-anthropic": {
      "options": {
        "headers": {"Authorization": "Bearer test"},
        "baseURL": "https://api.normahub.cc/v1",
      }
    }
  }
}
JSONC
chmod 600 "$CASE_HOME/.config/opencode/opencode.jsonc"
rc=0
HOME=$CASE_HOME sh "$SCRIPTS_DIR/doctor.sh" --no-color </dev/null >"$OUT" 2>"$ERR" || rc=$?
chmod 600 "$CASE_HOME/.codex/config.toml"
if [ "$(id -u)" -ne 0 ]; then
  check "doctor.sh exits non-zero even when codex config.toml is chmod 000" test "$rc" -ne 0
  check "doctor.sh still detects Claude /v1 FAIL when codex config.toml is unreadable" grep -q 'settings.json: ANTHROPIC_BASE_URL must NOT include /v1' "$OUT"
  check "doctor.sh catches normahub-anthropic /v1 even when headers precede baseURL in JSONC" grep -q 'opencode.jsonc: normahub-anthropic baseURL must NOT include /v1' "$OUT"
fi

# Test space'quote HOME with full install -> opencode.jsonc URLs inside strings
rm -rf "$CASE_HOME/.claude" "$CASE_HOME/.codex" "$CASE_HOME/.config"
mkdir -p "$CASE_HOME/.config/opencode"
printf '{"theme":"tok//en","url":"https://example.com//v1",}\n' >"$CASE_HOME/.config/opencode/opencode.jsonc"
rc=0
HOME=$CASE_HOME NORMAHUB_API_KEY="$KEY" sh "$SCRIPTS_DIR/install.sh" --tool all </dev/null >"$OUT" 2>"$ERR" || rc=$?
check "install.sh --tool all handles HOME with spaces & quote cleanly" test "$rc" -eq 0

# 4. Data-key catalog, video-only catalog rejection, curl timeout, and doctor.sh --json WITHOUT python3
case_home "minimal-host"
rc=0
CURL_MODE=data_key HOME=$CASE_HOME sh "$SCRIPTS_DIR/doctor.sh" --json </dev/null >"$OUT" 2>"$ERR" || rc=$?
check "doctor.sh accepts {'data': [...]} catalog shape" python3 - "$OUT" "$rc" <<'PY'
import json, sys
assert int(sys.argv[2]) == 0
d = json.loads(open(sys.argv[1]).read())
assert d["catalog_http"] == 200
assert d["errors"] == 0
PY

rc=0
(CURL_MODE=video_only run_install install_claude.sh --skip-verify) || rc=$?
check "install_claude.sh rejects video-only catalog cleanly" test "$rc" -ne 0

rc=0
CURL_MODE=timeout HOME=$CASE_HOME sh "$SCRIPTS_DIR/doctor.sh" --no-color </dev/null >"$OUT" 2>"$ERR" || rc=$?
check "doctor.sh reports curl timeout cleanly (non-zero)" grep -qi 'timeout' "$OUT"

MINBIN="$WORK/minbin"
mkdir -p "$MINBIN"
cp "$WORK/bin/curl" "$MINBIN/curl"
cp "$WORK/bin/getent" "$MINBIN/getent"
for cmd in sh rm mktemp tr wc grep cut sed awk chmod cat cp ls; do
  sys_cmd=$(command -v "$cmd" 2>/dev/null || true)
  if [ -z "$sys_cmd" ] || [ ! -x "$sys_cmd" ]; then
    for dir in /usr/bin /bin /usr/local/bin; do
      if [ -x "$dir/$cmd" ]; then
        sys_cmd="$dir/$cmd"
        break
      fi
    done
  fi
  if [ -n "$sys_cmd" ] && [ -x "$sys_cmd" ]; then
    ln -sf "$sys_cmd" "$MINBIN/$cmd"
  fi
done
rc=0
PATH="$MINBIN" HOME="$CASE_HOME" sh "$SCRIPTS_DIR/doctor.sh" --json </dev/null >"$OUT" 2>"$ERR" || rc=$?
check "doctor.sh --json works and emits valid JSON on minimal hosts without python3" python3 - "$OUT" "$rc" <<'PY'
import json, sys
assert int(sys.argv[2]) == 0
d = json.loads(open(sys.argv[1]).read())
assert d["errors"] == 0
assert d["catalog_http"] == 200
PY

# 5. IDE group targets (--tool ide / --tool everything), permissions, uninstall & doctor audit
case_home "ide-targets"
rc=0
HOME=$CASE_HOME NORMAHUB_API_KEY="$KEY" sh "$SCRIPTS_DIR/install.sh" --tool everything </dev/null >"$OUT" 2>"$ERR" || rc=$?
check "install.sh --tool everything exits 0 with quiet stderr" test "$rc" -eq 0 -a ! -s "$ERR"
check "ide-targets: Continue config.yaml has mode 600" test "$(mode_of "$CASE_HOME/.continue/config.yaml")" = 600
check "ide-targets: Roo profile has mode 600" test "$(mode_of "$CASE_HOME/.normahub/profiles/roo-code-settings.json")" = 600
check "ide-targets: Cline profile has mode 600" test "$(mode_of "$CASE_HOME/.normahub/profiles/cline-openai-compatible.json")" = 600
check "ide-targets: Cursor manifest has mode 600" test "$(mode_of "$CASE_HOME/.normahub/profiles/cursor-normahub.json")" = 600
check "ide-targets: IDE outputs mention normahub-vscode-extension" grep -q 'normahub-vscode-extension' "$OUT"

rc=0
HOME=$CASE_HOME sh "$SCRIPTS_DIR/install.sh" --tool ide --uninstall </dev/null >"$OUT" 2>"$ERR" || rc=$?
check "install.sh --tool ide --uninstall removes profiles cleanly" test "$rc" -eq 0 -a ! -e "$CASE_HOME/.normahub/profiles/roo-code-settings.json" -a ! -e "$CASE_HOME/.normahub/profiles/cursor-normahub.json"

case_home "doctor-continue-v1"
mkdir -p "$CASE_HOME/.continue"
printf 'models:\n  - name: Bad\n    apiBase: https://api.normahub.cc\n' >"$CASE_HOME/.continue/config.yaml"
chmod 600 "$CASE_HOME/.continue/config.yaml"
rc=0
HOME=$CASE_HOME sh "$SCRIPTS_DIR/doctor.sh" --no-color </dev/null >"$OUT" 2>"$ERR" || rc=$?
check "doctor.sh fails if Continue apiBase lacks /v1" test "$rc" -ne 0
check "doctor.sh reports Continue /v1 misconfiguration clearly" grep -q 'Continue apiBase must include /v1' "$OUT"

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
if [ "$FAIL" -ne 0 ]; then
  exit 1
fi
