#!/usr/bin/env sh
# Configure OpenCode to use the NormaHub gateway.
#
# Safe by default: needs no root, only writes inside the OpenCode config
# directory, supports --dry-run and accepts the key from NORMAHUB_API_KEY.
set -eu
umask 077

API_URL="https://api.normahub.cc/api/v1/public/models"
BASE_URL="https://api.normahub.cc/v1"
OPENCODE_DIR="${OPENCODE_CONFIG_DIR:-$HOME/.config/opencode}"
CONFIG_FILE="$OPENCODE_DIR/opencode.json"
DRY_RUN=0
TMP_MODELS=""
CURL_RETRY_ALL=""

usage() {
  printf '%s\n' \
    "Usage: install_opencode.sh [--dry-run] [--help]" \
    "" \
    "Configures OpenCode for the NormaHub gateway." \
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
  printf 'dry-run: would configure OpenCode in %s\n' "$CONFIG_FILE"
  printf 'dry-run: gateway URL: %s\n' "$BASE_URL"
  if [ -e "$CONFIG_FILE" ]; then
    printf '%s\n' "dry-run: existing opencode.json would be merged and replaced atomically"
  else
    printf '%s\n' "dry-run: opencode.json would be created with mode 600"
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
mkdir -p "$OPENCODE_DIR"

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

NORMAHUB_KEY="$NORMAHUB_KEY" CONFIG_FILE="$CONFIG_FILE" \
  TMP_MODELS="$TMP_MODELS" BASE_URL="$BASE_URL" python3 <<'PY'
import json
import os
import tempfile
from pathlib import Path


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


config_file = Path(os.environ["CONFIG_FILE"])

try:
    with open(os.environ["TMP_MODELS"], encoding="utf-8") as source:
        payload = json.load(source)
except (OSError, json.JSONDecodeError) as exc:
    raise SystemExit(f"Error: NormaHub returned an unreadable or invalid model catalog: {exc}")

items = payload.get("models")
if not isinstance(items, list):
    items = payload.get("data")
if not isinstance(items, list) or not items:
    raise SystemExit("Error: NormaHub returned an empty or invalid model catalog.")

def skip_model(model_id, item):
    slug = model_id.strip().lower()
    if "image" in slug:
        return True
    endpoints = item.get("endpoints") if isinstance(item.get("endpoints"), list) else []
    if any(isinstance(ep, str) and "images" in ep.lower() for ep in endpoints):
        return True
    pricing = item.get("pricing") if isinstance(item.get("pricing"), dict) else {}
    image_price = pricing.get("image_price")
    try:
        if image_price is not None and float(image_price) > 0:
            return True
    except (TypeError, ValueError):
        pass
    return False

openai_models = {}
anthropic_models = {}
for item in items:
    model_id = item.get("id") if isinstance(item, dict) else None
    if not isinstance(model_id, str) or not model_id.strip():
        continue
    if skip_model(model_id, item):
        continue
    context = item.get("context_window")
    context = context if isinstance(context, int) and context > 0 else None
    limits = item.get("limits") if isinstance(item.get("limits"), dict) else {}
    output = item.get("max_output_tokens")
    if not isinstance(output, int) or output <= 0:
        output = item.get("output_tokens")
    if not isinstance(output, int) or output <= 0:
        output = limits.get("output")
    if not isinstance(output, int) or output <= 0:
        output = 65536
    capabilities = item.get("capabilities")
    capabilities = capabilities if isinstance(capabilities, dict) else {}
    model = {
        "name": model_id,
        "modalities": {
            "input": ["text", "image"],
            "output": ["text"]
        }
    }
    model["limit"] = {"context": context or 128000, "output": output}
    slug = model_id.strip().lower()
    if slug.startswith("claude") or "claude" in slug.split("-"):
        anthropic_models[model_id] = model
    else:
        openai_models[model_id] = model

if not openai_models and not anthropic_models:
    raise SystemExit("Error: NormaHub catalog contains no valid model IDs.")

try:
    raw_config = config_file.read_text(encoding="utf-8") if config_file.exists() else ""
    config = json.loads(raw_config) if raw_config.strip() else {}
except json.JSONDecodeError as exc:
    raise SystemExit(f"Error: refusing to overwrite invalid opencode.json: {exc}")
except OSError as exc:
    raise SystemExit(f"Error: cannot read {config_file}: {exc}")
if not isinstance(config, dict):
    raise SystemExit("Error: opencode.json must contain a JSON object.")

if "provider" not in config or not isinstance(config["provider"], dict):
    config["provider"] = {}

providers = config["provider"]
if openai_models:
    providers["normahub"] = {
        "npm": "@ai-sdk/openai-compatible",
        "name": "NormaHub (OpenAI)",
        "options": {
            "apiKey": os.environ["NORMAHUB_KEY"],
            "baseURL": os.environ["BASE_URL"]
        },
        "models": openai_models
    }
if anthropic_models:
    providers["normahub-anthropic"] = {
        "npm": "@ai-sdk/anthropic",
        "name": "NormaHub (Claude)",
        "options": {
            "apiKey": os.environ["NORMAHUB_KEY"],
            "baseURL": os.environ["BASE_URL"],
            "headers": {
                "Authorization": f"Bearer {os.environ['NORMAHUB_KEY']}"
            }
        },
        "models": anthropic_models
    }

if "$schema" not in config:
    config["$schema"] = "https://opencode.ai/config.json"
if not isinstance(config.get("model"), str) or not config["model"]:
    if openai_models:
        config["model"] = f"normahub/{next(iter(openai_models))}"
    else:
        config["model"] = f"normahub-anthropic/{next(iter(anthropic_models))}"

write_atomic(config_file, json.dumps(config, ensure_ascii=False, indent=2) + "\n")
print(f"Configured {len(openai_models) + len(anthropic_models)} NormaHub model(s) in {config_file}")
print(f"Default model: {config['model']}")
PY

printf '%s\n' "Restart OpenCode to apply the new configuration."
