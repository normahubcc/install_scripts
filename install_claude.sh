#!/usr/bin/env sh
# Configure Claude Code to use the NormaHub gateway.
#
# Safe by default: needs no root, only writes inside the Claude config
# directory, supports --dry-run and accepts the key from NORMAHUB_API_KEY.
set -eu
umask 077

API_URL="https://api.normahub.cc/api/v1/public/models"
BASE_URL="https://api.normahub.cc"
CLAUDE_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
SETTINGS_FILE="$CLAUDE_DIR/settings.json"
CACHE_DIR="$CLAUDE_DIR/cache"
CATALOG_FILE="$CACHE_DIR/gateway-models.json"
DRY_RUN=0
TMP_MODELS=""
CURL_RETRY_ALL=""

usage() {
  printf '%s\n' \
    "Usage: install_claude.sh [--dry-run] [--help]" \
    "" \
    "Configures Claude Code for the NormaHub gateway." \
    "" \
    "  --dry-run   print the target paths and the planned changes, then exit." \
    "              No network request is made and no file is written." \
    "  --help      print this help." \
    "" \
    "The API key is taken from NORMAHUB_API_KEY when set; otherwise it is" \
    "prompted for with terminal echo disabled."
}

while [ $# -gt 0 ]; do
  case $1 in
    --dry-run) DRY_RUN=1 ;;
    --help|-h) usage; exit 0 ;;
    *)
      printf 'Error: unknown argument: %s\n' "$1" >&2
      usage >&2
      exit 2
      ;;
  esac
  shift
done

restore_tty() {
  stty echo 2>/dev/null || true
}

cleanup() {
  restore_tty
  if [ -n "$TMP_MODELS" ]; then
    rm -f "$TMP_MODELS"
  fi
}

# EXIT covers normal termination; the signal traps only translate the status.
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

require() {
  if ! command -v "$1" >/dev/null 2>&1; then
    printf 'Error: %s is required.\n' "$1" >&2
    exit 1
  fi
}

require curl
require python3

if [ "$DRY_RUN" -eq 1 ]; then
  printf 'dry-run: would configure Claude Code in %s\n' "$SETTINGS_FILE"
  printf 'dry-run: model catalog: %s\n' "$CATALOG_FILE"
  printf 'dry-run: gateway URL: %s\n' "$BASE_URL"
  if [ -e "$SETTINGS_FILE" ]; then
    printf '%s\n' "dry-run: existing settings.json would be merged and replaced atomically"
  else
    printf '%s\n' "dry-run: settings.json would be created with mode 600"
  fi
  printf '%s\n' "dry-run: no network request made, no file written"
  exit 0
fi

if [ -n "${NORMAHUB_API_KEY:-}" ]; then
  NORMAHUB_KEY=$NORMAHUB_API_KEY
else
  if [ -t 0 ]; then
    printf 'NormaHub API key: '
    stty -echo 2>/dev/null || true
  fi
  if ! IFS= read -r NORMAHUB_KEY; then
    restore_tty
    printf '\n' >&2
    printf '%s\n' "Error: could not read the API key from stdin." >&2
    printf '%s\n' "Set NORMAHUB_API_KEY or run the script interactively." >&2
    exit 1
  fi
  if [ -t 0 ]; then
    restore_tty
    printf '\n'
  fi
fi

if [ -z "$NORMAHUB_KEY" ]; then
  printf '%s\n' "Error: API key cannot be empty." >&2
  exit 1
fi

# Only new files are created here; a pre-existing directory keeps its mode.
mkdir -p "$CACHE_DIR"

# --retry-all-errors needs curl >= 7.71 and older curl aborts on the option.
if curl --retry-all-errors --version >/dev/null 2>&1; then
  CURL_RETRY_ALL=1
fi

TMP_MODELS=$(mktemp "${TMPDIR:-/tmp}/normahub-models.XXXXXX")

download_catalog() {
  set -- --fail --silent --show-error --location \
    --proto '=https' --proto-redir '=https' \
    --connect-timeout 10 --max-time 60 --retry 3
  if [ -n "$CURL_RETRY_ALL" ]; then
    set -- "$@" --retry-all-errors
  fi
  curl "$@" "$API_URL" -o "$TMP_MODELS"
}

if ! download_catalog; then
  printf '%s\n' "Error: failed to download $API_URL" >&2
  exit 1
fi

NORMAHUB_KEY="$NORMAHUB_KEY" SETTINGS_FILE="$SETTINGS_FILE" CATALOG_FILE="$CATALOG_FILE" \
  TMP_MODELS="$TMP_MODELS" BASE_URL="$BASE_URL" python3 <<'PY'
import json
import os
import tempfile
from pathlib import Path


def load_settings(path):
    try:
        return json.loads(path.read_text(encoding="utf-8")) if path.exists() else {}
    except json.JSONDecodeError as exc:
        raise SystemExit(f"Error: refusing to overwrite invalid settings.json: {exc}")
    except OSError as exc:
        raise SystemExit(f"Error: cannot read {path}: {exc}")


def write_atomic(path, text, mode=0o600):
    """Replace path in one step so a crash or full disk cannot truncate it."""
    fd, tmp_name = tempfile.mkstemp(prefix=".normahub-", suffix=".tmp", dir=str(path.parent))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            handle.write(text)
            handle.flush()
            os.fsync(handle.fileno())
        os.chmod(tmp_name, mode)
        os.replace(tmp_name, path)
    except BaseException:
        try:
            os.unlink(tmp_name)
        except OSError:
            pass
        raise


settings_file = Path(os.environ["SETTINGS_FILE"])
catalog_file = Path(os.environ["CATALOG_FILE"])
try:
    with open(os.environ["TMP_MODELS"], encoding="utf-8") as source:
        payload = json.load(source)
except (OSError, json.JSONDecodeError) as exc:
    raise SystemExit(f"Error: NormaHub returned an unreadable or invalid model catalog: {exc}")

items = payload.get("models")
if not isinstance(items, list) or not items:
    raise SystemExit("Error: NormaHub returned an empty or invalid model catalog.")

models = []
model_items = {}
for item in items:
    if not isinstance(item, dict):
        continue
    model_id = item.get("id")
    if not isinstance(model_id, str) or not model_id.strip():
        continue
    slug = model_id.strip().lower()
    if not (slug.startswith("claude") or "claude" in slug.split("-")):
        continue
    if "image" in slug:
        continue
    endpoints = item.get("endpoints") if isinstance(item.get("endpoints"), list) else []
    if any(isinstance(ep, str) and "images" in ep.lower() for ep in endpoints):
        continue
    model_id = model_id.strip()
    models.append(model_id)
    model_items[model_id] = item

if not models:
    raise SystemExit("Error: NormaHub catalog contains no valid Claude model IDs.")

settings = load_settings(settings_file)
if not isinstance(settings, dict):
    raise SystemExit("Error: settings.json must contain a JSON object.")

env = settings.get("env")
if not isinstance(env, dict):
    env = {}
settings["env"] = env
env["ANTHROPIC_BASE_URL"] = os.environ["BASE_URL"]
env["ANTHROPIC_AUTH_TOKEN"] = os.environ["NORMAHUB_KEY"]
env["CLAUDE_CODE_ENABLE_GATEWAY_MODEL_DISCOVERY"] = "1"
# NormaHub exposes the real model IDs as-is and does not accept Claude Code's
# synthetic "[1m]" model suffix used for native 1M-context variants.
env["CLAUDE_CODE_DISABLE_1M_CONTEXT"] = "1"

# The public catalog is ordered by merchandising priority, not compatibility.
# Prefer a released model so an experimental first entry cannot break startup.
preferred = ["claude-opus-4-6", "claude-sonnet-4-6"]
default_model = next((model for model in preferred if model in model_items), models[0])
settings["model"] = default_model

# Claude Code's built-in aliases resolve to future Anthropic IDs unless a
# gateway explicitly pins them. Keep those aliases on IDs exposed by NormaHub.
if "claude-opus-4-6" in model_items:
    env["ANTHROPIC_DEFAULT_OPUS_MODEL"] = "claude-opus-4-6"
if "claude-sonnet-4-6" in model_items:
    env["ANTHROPIC_DEFAULT_SONNET_MODEL"] = "claude-sonnet-4-6"
if "claude-fable-5-1" in model_items:
    env["ANTHROPIC_DEFAULT_FABLE_MODEL"] = "claude-fable-5-1"

write_atomic(settings_file, json.dumps(settings, ensure_ascii=False, indent=2) + "\n")
write_atomic(catalog_file, json.dumps({"data": [{"id": model} for model in models]}, ensure_ascii=False, indent=2) + "\n")
print(f"Configured {len(models)} NormaHub Claude model(s) in {settings_file}")
print(f"Default model: {default_model}")
PY

printf '%s\n' "Restart Claude Code to apply the new configuration."
