#!/usr/bin/env sh
# Configure Codex to use the NormaHub gateway.
#
# Safe by default: needs no root, only writes inside the Codex home,
# supports --dry-run and accepts the key from NORMAHUB_API_KEY.
set -eu
umask 077

API_URL="https://api.normahub.cc/api/v1/public/models"
BASE_URL="https://api.normahub.cc/v1"
CODEX_DIR="${CODEX_HOME:-$HOME/.codex}"
CONFIG_FILE="$CODEX_DIR/config.toml"
CATALOG_FILE="$CODEX_DIR/normahub-models.json"
DRY_RUN=0
TMP_MODELS=""
CURL_RETRY_ALL=""

usage() {
  printf '%s\n' \
    "Usage: install_codex.sh [--dry-run] [--help]" \
    "" \
    "Configures Codex for the NormaHub gateway." \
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
  printf 'dry-run: would configure Codex in %s\n' "$CONFIG_FILE"
  printf 'dry-run: model catalog: %s\n' "$CATALOG_FILE"
  printf 'dry-run: gateway URL: %s\n' "$BASE_URL"
  if [ -e "$CONFIG_FILE" ]; then
    printf '%s\n' "dry-run: existing config.toml would be updated in place (atomic replace)"
  else
    printf '%s\n' "dry-run: config.toml would be created with mode 600"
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
mkdir -p "$CODEX_DIR"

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

NORMAHUB_KEY="$NORMAHUB_KEY" CONFIG_FILE="$CONFIG_FILE" CATALOG_FILE="$CATALOG_FILE" \
  TMP_MODELS="$TMP_MODELS" BASE_URL="$BASE_URL" python3 <<'PY'
import json
import os
import re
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
catalog_file = Path(os.environ["CATALOG_FILE"])

try:
    with open(os.environ["TMP_MODELS"], encoding="utf-8") as source:
        payload = json.load(source)
except (OSError, json.JSONDecodeError) as exc:
    raise SystemExit(f"Error: NormaHub returned an unreadable or invalid model catalog: {exc}")

items = payload.get("models")
if not isinstance(items, list) or not items:
    raise SystemExit("Error: NormaHub returned an empty or invalid model catalog.")

def skip_model(model_id, item):
    slug = model_id.strip().lower()
    if slug.startswith("claude") or "claude" in slug.split("-"):
        return True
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

catalog = []
priority = 0
for item in items:
    model_id = item.get("id") if isinstance(item, dict) else None
    if not isinstance(model_id, str) or not model_id.strip():
        continue
    if skip_model(model_id, item):
        continue
    priority += 1
    context = item.get("context_window")
    context = context if isinstance(context, int) and context > 0 else None
    capabilities = item.get("capabilities")
    capabilities = capabilities if isinstance(capabilities, dict) else {}
    catalog.append({
        "slug": model_id,
        "display_name": model_id,
        "description": "Available through NormaHub",
        "default_reasoning_level": "medium",
        "supported_reasoning_levels": [
            {"effort": "low", "description": "Faster responses"},
            {"effort": "medium", "description": "Balanced reasoning"},
            {"effort": "high", "description": "Deeper reasoning"},
        ],
        "shell_type": "unified_exec",
        "visibility": "list",
        "supported_in_api": True,
        "priority": priority,
        "availability_nux": None,
        "upgrade": None,
        "base_instructions": "You are Codex, a coding agent. Work with the user in the current workspace to complete software engineering tasks.",
        "support_verbosity": bool(capabilities.get("verbosity", True)),
        "default_verbosity": None,
        "apply_patch_tool_type": "freeform",
        "truncation_policy": {"mode": "tokens", "limit": 10000},
        "supports_parallel_tool_calls": True,
        "context_window": context,
        "max_context_window": context,
        "experimental_supported_tools": [],
        "input_modalities": ["text", "image"],
    })

if not catalog:
    raise SystemExit("Error: NormaHub catalog contains no valid model IDs.")

write_atomic(catalog_file, json.dumps({"models": catalog}, ensure_ascii=False, indent=2) + "\n")

text = config_file.read_text(encoding="utf-8") if config_file.exists() else ""
text = re.sub(r"(?ms)^# BEGIN NORMAHUB CODEX ROOT\n.*?^# END NORMAHUB CODEX ROOT\n?", "", text)
text = re.sub(r"(?ms)^# BEGIN NORMAHUB CODEX PROVIDER\n.*?^# END NORMAHUB CODEX PROVIDER\n?", "", text)
text = re.sub(r"(?ms)^\[model_providers\.normahub\]\s*\n.*?(?=^\[|\Z)", "", text)
table = re.search(r"(?m)^\s*\[", text)
split = table.start() if table else len(text)
root_text, table_text = text[:split], text[split:]
root_text = re.sub(r"(?m)^(model|model_provider|model_catalog_json)\s*=.*\n?", "", root_text)
text = root_text + table_text

def toml(value):
    return json.dumps(str(value), ensure_ascii=False)

root = (
    "# BEGIN NORMAHUB CODEX ROOT\n"
    f"model = {toml(catalog[0]['slug'])}\n"
    'model_provider = "normahub"\n'
    f"model_catalog_json = {toml(catalog_file)}\n"
    "# END NORMAHUB CODEX ROOT\n\n"
)
provider = (
    "\n# BEGIN NORMAHUB CODEX PROVIDER\n"
    "[model_providers.normahub]\n"
    'name = "NormaHub"\n'
    f"base_url = {toml(os.environ['BASE_URL'])}\n"
    'wire_api = "responses"\n'
    f"experimental_bearer_token = {toml(os.environ['NORMAHUB_KEY'])}\n"
    "# END NORMAHUB CODEX PROVIDER\n"
)
result = root + text.strip() + provider
try:
    import tomllib
    tomllib.loads(result)
except ImportError:
    pass
except tomllib.TOMLDecodeError as exc:
    raise SystemExit(f"Error: refusing to write invalid config.toml: {exc}")
write_atomic(config_file, result)
print(f"Configured {len(catalog)} NormaHub model(s) in {config_file}")
print(f"Default model: {catalog[0]['slug']}")
PY

printf '%s\n' "Restart Codex to apply the new configuration."
