#!/usr/bin/env sh
# Configure Continue (~/.continue/config.yaml) for NormaHub.
# GENERATED FILE — edit src/unix/common.sh or src/unix/configure.py, then run python3 scripts/build.py.
set -eu
INSTALL_SCRIPT_NAME="install_continue.sh"
DEFAULT_TOOL="continue"

# Shared POSIX installer logic bundled into install*.sh by scripts/build.py.
# Assumes INSTALL_SCRIPT_NAME and DEFAULT_TOOL are defined by the header.

main() {
  umask 077

  API_URL="https://api.normahub.cc/api/v1/public/models"
  VERIFY_URL="https://api.normahub.cc/v1/models"
  DOCS_URL="https://normahub.cc/docs"
  DASHBOARD_URL="https://normahub.cc/dashboard"

  ACTION="install"
  ACTION_CONFLICTS=0
  TOOL="${DEFAULT_TOOL}"
  MODEL=""
  INLINE_KEY=0
  SKIP_VERIFY=0
  DRY_RUN=0
  KEY_FROM_STDIN=0
  KEY_FILE_ARG=""

  TMP_MODELS=""
  TMP_VERIFY=""
  TMP_KEY=""
  ECHO_DISABLED=0
  CURL_RETRY_ALL=""

  usage() {
    if [ "$DEFAULT_TOOL" = "auto" ]; then
      printf '%s\n' "Usage: ${INSTALL_SCRIPT_NAME} [--tool NAME] [OPTIONS]"
    else
      printf '%s\n' "Usage: ${INSTALL_SCRIPT_NAME} [OPTIONS]"
    fi
    printf '%s\n' \
      "" \
      "Configure AI coding tools for the NormaHub gateway (https://normahub.cc/docs)." \
      ""
    if [ "$DEFAULT_TOOL" = "auto" ]; then
      printf '%s\n' \
        "  --tool NAME         claude, codex, opencode, continue, roo, cline, cursor," \
        "                      all (CLI trio), ide (4 IDE targets), or everything (all 7)."
    fi
    printf '%s\n' \
      "  --model ID          pin a specific default model ID from the live catalog." \
      "  --inline-key        store raw API key in tool config (mode 600) instead of env ref." \
      "  --sync-models       refresh model catalogs without prompting for an API key." \
      "  --skip-verify       skip live API key verification before writing configs." \
      "  --api-key-stdin     read the API key strictly from stdin (for CI pipelines)." \
      "  --api-key-file PATH read the API key from a file without env/argv exposure." \
      "  --dry-run           print planned target paths and actions without writing." \
      "  --uninstall         remove NormaHub entries while keeping other settings." \
      "  --restore           restore the latest backup created by this installer." \
      "  --help, -h          print this help and exit." \
      "" \
      "API key lookup priority: --api-key-file > --api-key-stdin > NORMAHUB_API_KEY >" \
      "interactive /dev/tty prompt (works cleanly with 'curl -fsSL ... | sh')."
  }

  require_arg() {
    if [ $# -lt 2 ] || [ -z "$2" ] || [ "${2#-}" != "$2" ]; then
      printf 'Error: option %s requires a value.\n' "$1" >&2
      exit 2
    fi
  }

  while [ $# -gt 0 ]; do
    case $1 in
      --tool)
        if [ "$DEFAULT_TOOL" != "auto" ]; then
          printf '%s\n' "Error: --tool is only supported by install.sh." >&2
          exit 2
        fi
        require_arg "$@"
        TOOL=$2
        shift 2
        ;;
      --model)
        require_arg "$@"
        MODEL=$2
        shift 2
        ;;
      --inline-key)
        INLINE_KEY=1
        shift
        ;;
      --sync-models)
        if [ "$ACTION_CONFLICTS" -ne 0 ] && [ "$ACTION" != "sync-models" ]; then
          printf '%s\n' "Error: conflicting action flags (--sync-models, --uninstall, --restore)." >&2
          exit 2
        fi
        ACTION="sync-models"
        ACTION_CONFLICTS=1
        shift
        ;;
      --skip-verify)
        SKIP_VERIFY=1
        shift
        ;;
      --api-key-stdin)
        KEY_FROM_STDIN=1
        shift
        ;;
      --api-key-file)
        require_arg "$@"
        KEY_FILE_ARG=$2
        shift 2
        ;;
      --dry-run)
        DRY_RUN=1
        shift
        ;;
      --uninstall)
        if [ "$ACTION_CONFLICTS" -ne 0 ] && [ "$ACTION" != "uninstall" ]; then
          printf '%s\n' "Error: conflicting action flags (--sync-models, --uninstall, --restore)." >&2
          exit 2
        fi
        ACTION="uninstall"
        ACTION_CONFLICTS=1
        shift
        ;;
      --restore)
        if [ "$ACTION_CONFLICTS" -ne 0 ] && [ "$ACTION" != "restore" ]; then
          printf '%s\n' "Error: conflicting action flags (--sync-models, --uninstall, --restore)." >&2
          exit 2
        fi
        ACTION="restore"
        ACTION_CONFLICTS=1
        shift
        ;;
      --help|-h)
        usage
        exit 0
        ;;
      *)
        printf 'Error: unknown argument: %s\n' "$1" >&2
        usage >&2
        exit 2
        ;;
    esac
  done

  restore_tty() {
    if [ "$ECHO_DISABLED" -eq 1 ]; then
      stty echo </dev/tty 2>/dev/null || stty echo 2>/dev/null || true
      ECHO_DISABLED=0
    fi
  }

  cleanup() {
    _nh_rc=$?
    restore_tty
    if [ -n "$TMP_MODELS" ]; then
      rm -f -- "$TMP_MODELS"
    fi
    if [ -n "$TMP_VERIFY" ]; then
      rm -f -- "$TMP_VERIFY"
    fi
    if [ -n "$TMP_KEY" ]; then
      rm -f -- "$TMP_KEY"
    fi
    exit "$_nh_rc"
  }

  trap cleanup EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  trap 'exit 129' HUP

  case $TOOL in
    auto|claude|codex|opencode|continue|roo|cline|cursor|all|ide|everything) ;;
    *)
      printf 'Error: invalid --tool "%s" (expected claude, codex, opencode, continue, roo, cline, cursor, all, ide, or everything).\n' "$TOOL" >&2
      exit 2
      ;;
  esac

  if [ -n "$KEY_FILE_ARG" ] && [ "$KEY_FROM_STDIN" -eq 1 ]; then
    printf '%s\n' "Error: --api-key-file and --api-key-stdin cannot be combined." >&2
    exit 2
  fi

  if [ -n "$MODEL" ]; then
    case $TOOL in
      all|auto|ide|everything)
        if [ "$ACTION" = "install" ] || [ "$ACTION" = "sync-models" ]; then
          printf '%s\n' "Error: --model requires a specific --tool (claude, codex, opencode, continue, roo, cline, or cursor)." >&2
          exit 2
        fi
        ;;
    esac
  fi

  _nh_tmp_dir=${TMPDIR:-/tmp}
  _nh_tmp_prefix="${_nh_tmp_dir%/}/"

  _nh_home=${HOME:-}
  claude_dir=${CLAUDE_CONFIG_DIR:-${_nh_home:+${_nh_home%/}/.claude}}
  claude_dir=${claude_dir:-"<HOME>/.claude"}
  claude_json=${CLAUDE_CONFIG_DIR:+${CLAUDE_CONFIG_DIR%/}/.claude.json}
  claude_json=${claude_json:-${_nh_home:+${_nh_home%/}/.claude.json}}
  claude_json=${claude_json:-"<HOME>/.claude.json"}
  codex_dir=${CODEX_HOME:-${_nh_home:+${_nh_home%/}/.codex}}
  codex_dir=${codex_dir:-"<HOME>/.codex"}
  if [ -n "${OPENCODE_CONFIG_DIR:-}" ]; then
    opencode_dir=$OPENCODE_CONFIG_DIR
  elif [ -n "${XDG_CONFIG_HOME:-}" ]; then
    opencode_dir="${XDG_CONFIG_HOME%/}/opencode"
  elif [ -n "$_nh_home" ]; then
    opencode_dir="${_nh_home%/}/.config/opencode"
  else
    opencode_dir="<HOME>/.config/opencode"
  fi
  opencode_file="${opencode_dir%/}/opencode.json"
  if [ -e "${opencode_dir%/}/opencode.jsonc" ] && [ ! -e "$opencode_file" ]; then
    opencode_file="${opencode_dir%/}/opencode.jsonc"
  fi
  continue_dir=${CONTINUE_GLOBAL_DIR:-${_nh_home:+${_nh_home%/}/.continue}}
  continue_dir=${continue_dir:-"<HOME>/.continue"}
  profiles_dir=${NORMAHUB_PROFILES_DIR:-${_nh_home:+${_nh_home%/}/.normahub/profiles}}
  profiles_dir=${profiles_dir:-"<HOME>/.normahub/profiles"}

  if [ "$DRY_RUN" -eq 1 ]; then
    _nh_dry_tools=$TOOL
    if [ "$_nh_dry_tools" = "auto" ]; then
      _nh_dry_tools="all"
    fi
    _nh_verb="update"
    case $ACTION in
      uninstall) _nh_verb="remove NormaHub block from" ;;
      restore) _nh_verb="restore latest backup for" ;;
    esac
    printf 'dry-run: plan action=%s tool=%s inline_key=%s\n' "$ACTION" "$_nh_dry_tools" "$INLINE_KEY"
    case $_nh_dry_tools in
      claude|all|everything)
        printf 'dry-run:   %-10s %s -> %s, %s\n' \
          "claude" "$_nh_verb" "${claude_dir%/}/settings.json" "$claude_json"
        if [ "$ACTION" = "install" ] || [ "$ACTION" = "sync-models" ]; then
          printf 'dry-run:   %-10s catalog -> %s\n' "claude" "${claude_dir%/}/cache/gateway-models.json"
        fi
        ;;
    esac
    case $_nh_dry_tools in
      codex|all|everything)
        printf 'dry-run:   %-10s %s -> %s, %s\n' \
          "codex" "$_nh_verb" "${codex_dir%/}/config.toml" "${codex_dir%/}/normahub-models.json"
        ;;
    esac
    case $_nh_dry_tools in
      opencode|all|everything)
        printf 'dry-run:   %-10s %s -> %s\n' "opencode" "$_nh_verb" "$opencode_file"
        ;;
    esac
    case $_nh_dry_tools in
      continue|ide|everything)
        printf 'dry-run:   %-10s %s -> %s\n' "continue" "$_nh_verb" "${continue_dir%/}/config.yaml"
        ;;
    esac
    case $_nh_dry_tools in
      roo|ide|everything)
        printf 'dry-run:   %-10s %s -> %s\n' "roo" "$_nh_verb" "${profiles_dir%/}/roo-code-settings.json"
        ;;
    esac
    case $_nh_dry_tools in
      cline|ide|everything)
        printf 'dry-run:   %-10s %s -> %s\n' "cline" "$_nh_verb" "${profiles_dir%/}/cline-openai-compatible.json"
        ;;
    esac
    case $_nh_dry_tools in
      cursor|ide|everything)
        printf 'dry-run:   %-10s %s -> %s\n' "cursor" "$_nh_verb" "${profiles_dir%/}/cursor-normahub.json"
        ;;
    esac
    printf '%s\n' "dry-run: no network request made, no file written"
    exit 0
  fi

  require_cmd() {
    if ! command -v "$1" >/dev/null 2>&1; then
      printf 'Error: %s is required.\n' "$1" >&2
      exit 1
    fi
  }

  require_cmd python3
  if ! python3 --version >/dev/null 2>&1; then
    printf '%s\n' "Error: python3 is present as an uninitialized stub (install Python 3)." >&2
    exit 1
  fi

  if [ "$ACTION" = "install" ] || [ "$ACTION" = "sync-models" ]; then
    require_cmd curl
  fi

  read_secret_tty() {
    _nh_src=${1:-/dev/tty}
    _nh_tty_rc=0
    NORMAHUB_KEY=$(
      python3 -c '
import os, sys, termios
src = sys.argv[1]
close_fd = False
fd = 0
if src != "-":
    fd = os.open(src, os.O_RDWR)
    close_fd = True
old_attrs = None
try:
    try:
        old_attrs = termios.tcgetattr(fd)
        new_attrs = termios.tcgetattr(fd)
        new_attrs[3] &= ~termios.ECHO
        termios.tcsetattr(fd, termios.TCSADRAIN, new_attrs)
    except termios.error:
        old_attrs = None
    os.write(2, b"NormaHub API key: ")
    buf = bytearray()
    got_nl = False
    while True:
        ch = os.read(fd, 1)
        if not ch:
            break
        if ch in (b"\n", b"\r"):
            got_nl = True
            break
        buf.extend(ch)
    os.write(2, b"\n")
    if not got_nl and not buf:
        sys.exit(1)
    sys.stdout.write(buf.decode("utf-8", errors="surrogateescape"))
except KeyboardInterrupt:
    os.write(2, b"\n")
    sys.exit(130)
finally:
    if old_attrs is not None:
        try:
            termios.tcsetattr(fd, termios.TCSADRAIN, old_attrs)
        except termios.error:
            pass
    if close_fd:
        os.close(fd)
' "$_nh_src"
    ) || _nh_tty_rc=$?
    if [ "$_nh_tty_rc" -eq 130 ]; then
      exit 130
    fi
    return "$_nh_tty_rc"
  }

  read_key_from_tty() {
    read_secret_tty /dev/tty
  }

  PROMPTED_FROM_TTY=0
  NORMAHUB_KEY=""

  if [ "$ACTION" = "install" ]; then
    if [ -n "$KEY_FILE_ARG" ]; then
      if [ ! -r "$KEY_FILE_ARG" ] || [ -d "$KEY_FILE_ARG" ]; then
        printf 'Error: cannot read API key file: %s\n' "$KEY_FILE_ARG" >&2
        exit 1
      fi
      NORMAHUB_KEY=""
      IFS= read -r NORMAHUB_KEY <"$KEY_FILE_ARG" || [ -n "$NORMAHUB_KEY" ] || true
      NORMAHUB_KEY=$(printf '%s' "$NORMAHUB_KEY" | tr -d '\r')
    elif [ "$KEY_FROM_STDIN" -eq 1 ]; then
      NORMAHUB_KEY=""
      if IFS= read -r NORMAHUB_KEY || [ -n "$NORMAHUB_KEY" ]; then
        NORMAHUB_KEY=$(printf '%s' "$NORMAHUB_KEY" | tr -d '\r')
      else
        printf '%s\n' "Error: could not read the API key from stdin." >&2
        exit 1
      fi
    elif [ -n "${NORMAHUB_API_KEY:-}" ]; then
      NORMAHUB_KEY=$NORMAHUB_API_KEY
    elif [ -t 0 ]; then
      if ! read_secret_tty -; then
        printf '%s\n' "Error: could not read the API key from terminal." >&2
        exit 1
      fi
      PROMPTED_FROM_TTY=1
    else
      # Supports piped key input (echo "$KEY" / printf '%s') AND
      # interactive `curl ... | sh` where stdin reaches EOF after buffering main().
      NORMAHUB_KEY=""
      if IFS= read -r NORMAHUB_KEY || [ -n "$NORMAHUB_KEY" ]; then
        NORMAHUB_KEY=$(printf '%s' "$NORMAHUB_KEY" | tr -d '\r')
      elif [ "${NORMAHUB_NO_TTY:-0}" != "1" ] && [ -r /dev/tty ] && [ -w /dev/tty ]; then
        if ! read_key_from_tty; then
          printf '%s\n' "Error: could not read the API key from /dev/tty." >&2
          printf '%s\n' "Set NORMAHUB_API_KEY or pass --api-key-stdin / --api-key-file." >&2
          exit 1
        fi
        PROMPTED_FROM_TTY=1
      else
        printf '%s\n' "Error: could not read the API key from stdin." >&2
        printf '%s\n' "Set NORMAHUB_API_KEY or run the script interactively." >&2
        exit 1
      fi
    fi

    if [ -z "$NORMAHUB_KEY" ]; then
      printf '%s\n' "Error: API key cannot be empty." >&2
      exit 1
    fi

    _nh_bad_bytes=$(printf '%s' "$NORMAHUB_KEY" | LC_ALL=C tr -d '\041-\176' | wc -c)
    if [ "$_nh_bad_bytes" -ne 0 ]; then
      printf '%s\n' "Error: API key contains whitespace or non-printable control characters." >&2
      exit 2
    fi
  fi

  if [ "$TOOL" = "auto" ]; then
    if [ "$PROMPTED_FROM_TTY" -eq 1 ] && [ "${NORMAHUB_NO_TTY:-0}" != "1" ] && [ -r /dev/tty ]; then
      _nh_found=""
      for _nh_c in claude codex opencode code cursor; do
        if command -v "$_nh_c" >/dev/null 2>&1; then
          if [ -n "$_nh_found" ]; then
            _nh_found="$_nh_found, $_nh_c"
          else
            _nh_found="$_nh_c"
          fi
        fi
      done
      if [ -n "$_nh_found" ]; then
        printf 'Detected tools in PATH: %s\n' "$_nh_found" >&2
      fi
      printf 'Select target [all/claude/codex/opencode/ide/everything] (default: all): ' >&2
      _nh_choice=""
      IFS= read -r _nh_choice </dev/tty || true
      _nh_choice=$(printf '%s' "$_nh_choice" | tr -d '\r' | tr '[:upper:]' '[:lower:]')
      case $_nh_choice in
        ""|all) TOOL="all" ;;
        claude|codex|opencode|continue|roo|cline|cursor|ide|everything) TOOL="$_nh_choice" ;;
        *)
          printf 'Error: invalid selection "%s".\n' "$_nh_choice" >&2
          exit 2
          ;;
      esac
    else
      TOOL="all"
    fi
  fi

  if [ -n "$MODEL" ]; then
    case $TOOL in
      all|auto|ide|everything)
        if [ "$ACTION" = "install" ] || [ "$ACTION" = "sync-models" ]; then
          printf '%s\n' "Error: --model requires a specific --tool (claude, codex, opencode, continue, roo, cline, or cursor)." >&2
          exit 2
        fi
        ;;
    esac
  fi

  escape_curl_config() {
    printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'
  }

  if curl --retry-all-errors --version >/dev/null 2>&1; then
    CURL_RETRY_ALL=1
  fi

  download_catalog() {
    set -- --fail --silent --show-error --location \
      --proto '=https' --proto-redir '=https' \
      --connect-timeout 10 --max-time 60 --retry 3
    if [ -n "$CURL_RETRY_ALL" ]; then
      set -- "$@" --retry-all-errors
    fi
    curl "$@" "$API_URL" -o "$TMP_MODELS"
  }

  verify_api_key() {
    TMP_VERIFY=$(mktemp "${_nh_tmp_prefix}normahub-verify.XXXXXX")
    _nh_code=$(
      curl -sS -o "$TMP_VERIFY" -w '%{http_code}' \
        --proto '=https' --proto-redir '=https' \
        --connect-timeout 10 --max-time 15 \
        --config - "$VERIFY_URL" <<EOF || true
header = "Authorization: Bearer $(escape_curl_config "$NORMAHUB_KEY")"
EOF
    )
    if [ -z "$_nh_code" ]; then
      _nh_code="000"
    fi
    case $_nh_code in
      200) return 0 ;;
      401)
        printf 'Error: API key rejected by NormaHub (HTTP 401 Unauthorized). Check %s\n' \
          "$DASHBOARD_URL" >&2
        return 1
        ;;
      402)
        printf 'Error: NormaHub account balance or key spend limit depleted (HTTP 402). Top up at %s\n' \
          "$DASHBOARD_URL" >&2
        return 1
        ;;
      403)
        printf 'Error: access forbidden for this API key (HTTP 403). Verify key scopes at %s\n' \
          "$DASHBOARD_URL" >&2
        return 1
        ;;
      429)
        printf 'Error: rate or budget limit reached while verifying API key (HTTP 429). Check %s\n' \
          "$DASHBOARD_URL" >&2
        return 1
        ;;
      000)
        printf 'Error: could not reach %s to verify API key (use --skip-verify or run check_normahub.sh).\n' \
          "$VERIFY_URL" >&2
        return 1
        ;;
      *)
        printf 'Error: unexpected response HTTP %s while verifying API key at %s.\n' \
          "$_nh_code" "$VERIFY_URL" >&2
        return 1
        ;;
    esac
  }

  if [ "$ACTION" = "install" ] && [ "$SKIP_VERIFY" -eq 0 ]; then
    verify_api_key
  fi

  if [ "$ACTION" = "install" ] || [ "$ACTION" = "sync-models" ]; then
    TMP_MODELS=$(mktemp "${_nh_tmp_prefix}normahub-models.XXXXXX")
    if ! download_catalog; then
      printf 'Error: failed to download %s\n' "$API_URL" >&2
      exit 1
    fi
  fi

  if [ -n "$NORMAHUB_KEY" ]; then
    TMP_KEY=$(mktemp "${_nh_tmp_prefix}normahub-key.XXXXXX")
    printf '%s' "$NORMAHUB_KEY" >"$TMP_KEY"
  fi

  NH_ACTION="$ACTION" \
  NH_TOOL="$TOOL" \
  NH_MODEL="$MODEL" \
  NH_INLINE_KEY="$INLINE_KEY" \
  NH_CATALOG_FILE="$TMP_MODELS" \
  NH_KEY_FILE="$TMP_KEY" \
  python3 - <<'__NORMAHUB_CONFIGURE_PY_EOF__'
#!/usr/bin/env python3
"""Configure Claude Code, Codex CLI, and OpenCode for NormaHub."""

from __future__ import annotations

import datetime as _dt
import json
import os
import re
import stat
import sys
import tempfile
from pathlib import Path
from typing import Any

ANTHROPIC_BASE_URL = "https://api.normahub.cc"
OPENAI_BASE_URL = "https://api.normahub.cc/v1"

CLAUDE_ENV_KEYS = (
    "ANTHROPIC_BASE_URL",
    "ANTHROPIC_AUTH_TOKEN",
    "CLAUDE_CODE_ENABLE_GATEWAY_MODEL_DISCOVERY",
    "CLAUDE_CODE_DISABLE_1M_CONTEXT",
    "ANTHROPIC_DEFAULT_OPUS_MODEL",
    "ANTHROPIC_DEFAULT_SONNET_MODEL",
    "ANTHROPIC_DEFAULT_HAIKU_MODEL",
    "ANTHROPIC_DEFAULT_FABLE_MODEL",
)

CODEX_ROOT_BEGIN = "# BEGIN NORMAHUB CODEX ROOT"
CODEX_ROOT_END = "# END NORMAHUB CODEX ROOT"
CODEX_PROVIDER_BEGIN = "# BEGIN NORMAHUB CODEX PROVIDER"
CODEX_PROVIDER_END = "# END NORMAHUB CODEX PROVIDER"
CODEX_ROOT_KEYS = {"model", "model_provider", "model_catalog_json"}


class ConfigError(Exception):
    """Controlled configuration failure reported cleanly without tracebacks."""


def eprint(message: str) -> None:
    print(message, file=sys.stderr)


def read_text_safe(path: Path, description: str) -> str:
    if path.is_dir():
        raise ConfigError(f"Error: expected file at {path}, found directory.")
    try:
        return path.read_text(encoding="utf-8-sig")
    except (OSError, UnicodeDecodeError) as exc:
        raise ConfigError(f"Error: cannot read {description} ({path}): {exc}") from exc


def read_key_from_env() -> str:
    key_file = os.environ.get("NH_KEY_FILE", "").strip()
    if key_file:
        path = Path(key_file)
        try:
            key = read_text_safe(path, "temporary key file")
        finally:
            try:
                path.unlink()
            except OSError:
                pass
        return key.rstrip("\r\n")
    return os.environ.get("NORMAHUB_KEY", "").rstrip("\r\n")


def load_catalog_items(catalog_path: str) -> list[dict[str, Any]]:
    raw = read_text_safe(Path(catalog_path), "model catalog")

    stripped = raw.lstrip()
    if stripped.startswith("<"):
        raise ConfigError(
            "Error: NormaHub returned HTML instead of JSON (check proxy or captive portal)."
        )
    try:
        payload = json.loads(raw)
    except json.JSONDecodeError as exc:
        raise ConfigError(f"Error: NormaHub returned an invalid JSON model catalog: {exc}") from exc

    if not isinstance(payload, dict):
        raise ConfigError("Error: NormaHub model catalog root must be a JSON object.")

    items = payload.get("models")
    if not isinstance(items, list):
        items = payload.get("data")
    if not isinstance(items, list) or not items:
        raise ConfigError("Error: NormaHub returned an empty or invalid model catalog.")
    return [item for item in items if isinstance(item, dict)]


def _positive_price(value: Any) -> bool:
    if value is None or isinstance(value, bool):
        return False
    try:
        return float(value) > 0.0
    except (TypeError, ValueError):
        return False


def is_media_model(model_id: str, item: dict[str, Any]) -> bool:
    slug = model_id.strip().lower()
    if "image" in slug or "video" in slug:
        return True
    endpoints = item.get("endpoints")
    if isinstance(endpoints, list):
        for ep in endpoints:
            if not isinstance(ep, str):
                continue
            low = ep.lower()
            if "/images" in low or "/video" in low:
                return True
    pricing = item.get("pricing")
    if isinstance(pricing, dict):
        for price_key in (
            "image_price",
            "video_price_480p_per_sec",
            "video_price_720p_per_sec",
            "video_price_1080p_per_sec",
            "video_price_4k_per_sec",
        ):
            if _positive_price(pricing.get(price_key)):
                return True
    return False


def is_claude_model(model_id: str) -> bool:
    slug = model_id.strip().lower()
    return slug.startswith("claude") or "claude" in slug.split("-")


def model_endpoints(item: dict[str, Any]) -> list[str]:
    eps = item.get("endpoints")
    if not isinstance(eps, list):
        return []
    return [ep.strip().lower() for ep in eps if isinstance(ep, str) and ep.strip()]


def model_supports_messages(item: dict[str, Any]) -> bool:
    eps = model_endpoints(item)
    return not eps or "/v1/messages" in eps


def model_supports_responses(item: dict[str, Any]) -> bool:
    eps = model_endpoints(item)
    return not eps or "/v1/responses" in eps


def model_supports_openai_chat(item: dict[str, Any]) -> bool:
    eps = model_endpoints(item)
    if not eps:
        return True
    return "/v1/chat/completions" in eps


def model_supports_text_chat(item: dict[str, Any]) -> bool:
    eps = model_endpoints(item)
    if not eps:
        return True
    return any(
        ep in ("/v1/chat/completions", "/v1/responses", "/v1/messages", "/v1/completions")
        for ep in eps
    )


def model_supports_vision(item: dict[str, Any]) -> bool:
    caps = item.get("capabilities")
    return isinstance(caps, dict) and caps.get("vision") is True


def _extract_output_tokens(item: dict[str, Any], default: int = 65536) -> int:
    limits = item.get("limits") if isinstance(item.get("limits"), dict) else {}
    for candidate in (
        item.get("max_output_tokens"),
        item.get("output_tokens"),
        limits.get("output"),
    ):
        if isinstance(candidate, int) and not isinstance(candidate, bool) and candidate > 0:
            return candidate
    return default


def _version_tuple(model_id: str) -> tuple[tuple[int, ...], int]:
    """Extract semantic version tuple separately from trailing 8-digit release dates."""
    date_score = 0
    cleaned = model_id
    date_match = re.search(r"-(?:19|20)\d{6}(?=-|$)", model_id)
    if date_match:
        date_score = int(date_match.group(0)[1:])
        cleaned = model_id[: date_match.start()] + model_id[date_match.end() :]
    nums = [int(part) for part in re.findall(r"\d+", cleaned)]
    return (tuple(nums), date_score)


def _rank_key(item: dict[str, Any], family_prefixes: tuple[str, ...]) -> tuple[Any, ...]:
    model_id = str(item.get("id", "")).strip()
    slug = model_id.lower()
    fam_score = 0
    for idx, prefix in enumerate(family_prefixes):
        if slug.startswith(prefix):
            fam_score = len(family_prefixes) - idx
            break
    pricing = item.get("pricing")
    featured = 1 if isinstance(pricing, dict) and pricing.get("is_featured") is True else 0
    ver, date_score = _version_tuple(slug)
    # Pad version numbers to fixed length 4 so (4, 6) > (4, 0) cleanly even with date suffixes.
    padded_ver = (ver + (0, 0, 0, 0))[:4]
    return (fam_score, padded_ver, date_score, featured, slug)


def pick_best_model(
    items: list[dict[str, Any]],
    family_prefixes: tuple[str, ...],
) -> str | None:
    candidates = [
        item
        for item in items
        if any(str(item.get("id", "")).strip().lower().startswith(p) for p in family_prefixes)
    ]
    if not candidates:
        return None
    best = max(candidates, key=lambda it: _rank_key(it, family_prefixes))
    return str(best["id"]).strip()


def _home_path() -> Path | None:
    raw = os.environ.get("HOME", "").strip()
    if raw:
        return Path(raw)
    try:
        return Path.home()
    except RuntimeError:
        return None


def _allowed_roots(extra_dir: Path | None = None) -> tuple[Path, ...]:
    roots: list[Path] = []
    if extra_dir is not None:
        roots.append(Path(os.path.realpath(extra_dir)))
    home = _home_path()
    if home is not None:
        roots.append(Path(os.path.realpath(home)))
    return tuple(roots)


def resolve_target(path: Path, allowed_roots: tuple[Path, ...] | None = None) -> Path:
    """Resolve dotfile symlinks while rejecting targets pointing outside allowed roots."""
    if path.is_symlink():
        resolved = Path(os.path.realpath(path))
        roots = allowed_roots if allowed_roots is not None else _allowed_roots(path.parent)
        if not any(resolved == root or resolved.is_relative_to(root) for root in roots):
            raise ConfigError(
                f"Error: refusing to follow symlink outside allowed directories: {path} -> {resolved}"
            )
        return resolved
    return path


def _assert_safe_dir_chain(path: Path, stop_at: Path | None = None) -> None:
    for parent in (path, *path.parents):
        if stop_at is not None and parent == stop_at:
            break
        if parent.is_symlink():
            raise ConfigError(f"Error: refusing symlink directory {parent}")


def write_atomic(
    path: Path,
    text: str,
    mode: int = 0o600,
    allowed_roots: tuple[Path, ...] | None = None,
) -> None:
    target = resolve_target(path, allowed_roots=allowed_roots)
    if target.is_dir():
        raise ConfigError(f"Error: expected config file at {path}, found directory.")
    try:
        target.parent.mkdir(parents=True, exist_ok=True)
        fd, tmp_name = tempfile.mkstemp(
            prefix=".normahub-", suffix=".tmp", dir=str(target.parent)
        )
    except OSError as exc:
        raise ConfigError(f"Error: cannot write {path}: {exc}") from exc
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            handle.write(text)
            handle.flush()
            os.fsync(handle.fileno())
        os.chmod(tmp_name, mode)
        os.replace(tmp_name, target)
    except OSError as exc:
        try:
            os.unlink(tmp_name)
        except OSError:
            pass
        raise ConfigError(f"Error: cannot write {path}: {exc}") from exc
    except BaseException:
        try:
            os.unlink(tmp_name)
        except OSError:
            pass
        raise


def _next_backup_path(backup_dir: Path, backup_tag: str, suffix: str) -> Path:
    ts = _dt.datetime.now(_dt.timezone.utc).strftime("%Y%m%dT%H%M%S_%fZ")
    candidate = backup_dir / f"{backup_tag}.{ts}{suffix}"
    idx = 1
    while os.path.lexists(candidate):
        candidate = backup_dir / f"{backup_tag}.{ts}.{idx}{suffix}"
        idx += 1
    return candidate


def write_with_backup(
    path: Path,
    text: str,
    backup_dir: Path,
    backup_tag: str,
    mode: int = 0o600,
    allowed_roots: tuple[Path, ...] | None = None,
    is_uninstall: bool = False,
) -> bool:
    """Write atomically; create a unique 0600 backup if existing bytes changed."""
    target = resolve_target(path, allowed_roots=allowed_roots)
    if os.path.lexists(target) and target.exists():
        existing = read_text_safe(target, str(path))
        if existing == text:
            try:
                if stat.S_IMODE(target.stat().st_mode) != mode:
                    os.chmod(target, mode)
            except OSError as exc:
                raise ConfigError(f"Error: cannot set permissions on {path}: {exc}") from exc
            return False
        if backup_dir.is_symlink():
            raise ConfigError(f"Error: refusing symlink backup directory {backup_dir}")
        try:
            backup_dir.mkdir(parents=True, exist_ok=True)
            os.chmod(backup_dir, 0o700)
        except OSError as exc:
            raise ConfigError(f"Error: cannot prepare backup directory {backup_dir}: {exc}") from exc
        suffix = ".pre-uninstall.bak" if is_uninstall else ".bak"
        bak_path = _next_backup_path(backup_dir, backup_tag, suffix)
        write_atomic(bak_path, existing, mode=0o600, allowed_roots=(Path(os.path.realpath(backup_dir)),))
    write_atomic(path, text, mode=mode, allowed_roots=allowed_roots)
    return True


def _restore_candidates(backup_dir: Path, tag: str) -> list[Path]:
    if backup_dir.is_symlink() or not backup_dir.is_dir():
        return []
    return sorted(
        p
        for p in backup_dir.glob(f"{tag}.*.bak")
        if not p.name.endswith(".pre-uninstall.bak")
    )


def restore_latest_backup(
    backup_dir: Path,
    mapping: dict[str, Path],
    allowed_roots: tuple[Path, ...] | None = None,
) -> list[str]:
    if backup_dir.is_symlink():
        raise ConfigError(f"Error: refusing symlink backup directory {backup_dir}")
    restored: list[str] = []
    if not backup_dir.is_dir():
        return restored
    for tag, dest in mapping.items():
        candidates = _restore_candidates(backup_dir, tag)
        if not candidates:
            continue
        latest = candidates[-1]
        if latest.is_symlink():
            raise ConfigError(f"Error: refusing symlink backup file {latest}")
        content = read_text_safe(latest, f"backup {latest.name}")
        write_atomic(dest, content, mode=0o600, allowed_roots=allowed_roots)
        applied_name = latest.name
        try:
            latest.rename(latest.with_name(f"{latest.name}.restored"))
        except OSError:
            pass
        restored.append(f"{dest} <- {applied_name}")
    return restored


def strip_jsonc(raw: str) -> str:
    """Remove // comments, /* ... */ blocks, and trailing commas outside JSON strings."""
    out: list[str] = []
    i = 0
    n = len(raw)
    in_string = False
    while i < n:
        ch = raw[i]
        if in_string:
            out.append(ch)
            if ch == "\\":
                if i + 1 < n:
                    out.append(raw[i + 1])
                    i += 2
                    continue
            elif ch == '"':
                in_string = False
            i += 1
            continue

        if ch == '"':
            in_string = True
            out.append(ch)
            i += 1
        elif ch == "/" and i + 1 < n and raw[i + 1] == "/":
            i += 2
            while i < n and raw[i] not in ("\n", "\r"):
                i += 1
        elif ch == "/" and i + 1 < n and raw[i + 1] == "*":
            i += 2
            while i + 1 < n and not (raw[i] == "*" and raw[i + 1] == "/"):
                i += 1
            if i + 1 >= n:
                raise ConfigError("Error: unterminated /* comment in JSONC config.")
            i += 2
        else:
            out.append(ch)
            i += 1

    without_comments = "".join(out)
    # Remove trailing commas before } or ] outside strings.
    cleaned: list[str] = []
    i = 0
    m = len(without_comments)
    in_string = False
    while i < m:
        ch = without_comments[i]
        if in_string:
            cleaned.append(ch)
            if ch == "\\" and i + 1 < m:
                cleaned.append(without_comments[i + 1])
                i += 2
                continue
            if ch == '"':
                in_string = False
            i += 1
            continue
        if ch == '"':
            in_string = True
            cleaned.append(ch)
            i += 1
            continue
        if ch == ",":
            j = i + 1
            while j < m and without_comments[j] in " \t\r\n":
                j += 1
            if j < m and without_comments[j] in ("}", "]"):
                i += 1
                continue
        cleaned.append(ch)
        i += 1
    return "".join(cleaned)


def load_json_object(
    path: Path,
    allow_jsonc: bool = False,
    allowed_roots: tuple[Path, ...] | None = None,
) -> dict[str, Any]:
    target = resolve_target(path, allowed_roots=allowed_roots)
    if not os.path.lexists(target) or not target.exists():
        return {}
    raw = read_text_safe(target, str(path))
    if not raw.strip():
        return {}
    try:
        parsed_raw = strip_jsonc(raw) if allow_jsonc else raw
        data = json.loads(parsed_raw)
    except json.JSONDecodeError as exc:
        raise ConfigError(f"Error: refusing to overwrite invalid {path.name}: {exc}") from exc
    if not isinstance(data, dict):
        raise ConfigError(f"Error: {path.name} must contain a JSON object.")
    return data


# --- TOML line-scanner, marker cleaner, and fallback validator ---------------


def _scan_multiline_delimiter(line: str, active_delim: str | None) -> str | None:
    """Track triple-quoted multiline strings (\"\"\" or ''') across TOML lines."""
    i = 0
    n = len(line)
    in_single: str | None = None
    while i < n:
        if active_delim is not None:
            if line[i : i + 3] == active_delim:
                if active_delim == '"""':
                    bs = 0
                    j = i - 1
                    while j >= 0 and line[j] == "\\":
                        bs += 1
                        j -= 1
                    if bs % 2 == 1:
                        i += 1
                        continue
                active_delim = None
                i += 3
                continue
            if active_delim == '"""' and line[i] == "\\":
                i += 2
                continue
            i += 1
            continue

        ch = line[i]
        if in_single is not None:
            if ch == "\\" and in_single == '"':
                i += 2
                continue
            if ch == in_single:
                in_single = None
            i += 1
            continue

        if ch == "#":
            break
        if line[i : i + 3] in ('"""', "'''"):
            active_delim = line[i : i + 3]
            i += 3
            continue
        if ch in ('"', "'"):
            in_single = ch
        i += 1
    return active_delim


def _strip_toml_comment(line: str, active_delim: str | None = None) -> tuple[str, str | None]:
    """Strip # comments outside single-line and triple-quoted TOML strings."""
    i = 0
    n = len(line)
    in_quote: str | None = None
    while i < n:
        if active_delim is not None:
            if line[i : i + 3] == active_delim:
                if active_delim == '"""':
                    bs = 0
                    j = i - 1
                    while j >= 0 and line[j] == "\\":
                        bs += 1
                        j -= 1
                    if bs % 2 == 1:
                        i += 1
                        continue
                active_delim = None
                i += 3
                continue
            if active_delim == '"""' and line[i] == "\\":
                i += 2
                continue
            i += 1
            continue

        ch = line[i]
        if in_quote is not None:
            if ch == "\\" and in_quote == '"':
                i += 2
                continue
            if ch == in_quote:
                in_quote = None
            i += 1
            continue

        if ch == "#":
            return line[:i], None
        if line[i : i + 3] in ('"""', "'''"):
            active_delim = line[i : i + 3]
            i += 3
            continue
        if ch in ('"', "'"):
            in_quote = ch
        i += 1
    return line, active_delim


def _parse_header_info(stripped_no_comment: str) -> tuple[str, bool] | None:
    if not (stripped_no_comment.startswith("[") and stripped_no_comment.endswith("]")):
        return None
    is_array = stripped_no_comment.startswith("[[") and stripped_no_comment.endswith("]]")
    inner = stripped_no_comment[2:-2].strip() if is_array else stripped_no_comment[1:-1].strip()
    parts = [p.strip().strip('"').strip("'") for p in inner.split(".")]
    name = ".".join(p for p in parts if p)
    return (name, is_array) if name else None


def _parse_table_header(stripped_no_comment: str) -> str | None:
    info = _parse_header_info(stripped_no_comment)
    return info[0] if info is not None else None


def _bracket_delta_outside_strings(line: str, active_delim: str | None = None) -> tuple[int, bool, str | None]:
    """Return net ([ - ], brace_delta? handled separately) via tuple, unclosed string, active_delim."""
    in_q: str | None = None
    delta = 0
    i = 0
    n = len(line)
    while i < n:
        if active_delim is not None:
            if line[i : i + 3] == active_delim:
                if active_delim == '"""':
                    bs = 0
                    j = i - 1
                    while j >= 0 and line[j] == "\\":
                        bs += 1
                        j -= 1
                    if bs % 2 == 1:
                        i += 1
                        continue
                active_delim = None
                i += 3
                continue
            if active_delim == '"""' and line[i] == "\\":
                i += 2
                continue
            i += 1
            continue
        ch = line[i]
        if in_q is not None:
            if ch == "\\" and in_q == '"':
                i += 2
                continue
            if ch == in_q:
                in_q = None
            i += 1
            continue
        if ch == "#":
            break
        if line[i : i + 3] in ('"""', "'''"):
            active_delim = line[i : i + 3]
            i += 3
            continue
        if ch in ('"', "'"):
            in_q = ch
        elif ch == "[":
            delta += 1
        elif ch == "]":
            delta -= 1
        i += 1
    return delta, in_q is not None, active_delim


def _root_codex_provider(text: str) -> str:
    try:
        import tomllib

        data = tomllib.loads(text)
        prov = data.get("model_provider")
        return prov.strip() if isinstance(prov, str) else ""
    except Exception:
        pass
    active_delim: str | None = None
    for line in text.splitlines():
        no_c, active_delim = _strip_toml_comment(line, active_delim)
        s = no_c.strip()
        if not s:
            continue
        if _parse_header_info(s) is not None:
            break
        m = re.match(r'^model_provider\s*=\s*"([^"]*)"', s)
        if m:
            return m.group(1).strip()
        m2 = re.match(r"^model_provider\s*=\s*'([^']*)'", s)
        if m2:
            return m2.group(1).strip()
    return ""


def _strip_normahub_codex_toml(text: str, strip_root_keys: bool = True) -> str:
    """Safely strip NormaHub markers, root keys, dotted keys, and normahub subtables."""
    lines = text.splitlines(keepends=True)
    kept: list[str] = []
    active_delim: str | None = None
    bracket_depth = 0
    in_marker_block: str | None = None
    skip_normahub_table = False
    skip_inline_braces = 0
    current_table = ""
    seen_first_table = False

    def _count_braces(s: str) -> int:
        depth = 0
        in_q: str | None = None
        idx = 0
        while idx < len(s):
            c = s[idx]
            if in_q is not None:
                if c == "\\" and in_q == '"':
                    idx += 2
                    continue
                if c == in_q:
                    in_q = None
            else:
                if c == "#":
                    break
                if c in ('"', "'"):
                    in_q = c
                elif c == "{":
                    depth += 1
                elif c == "}":
                    depth -= 1
            idx += 1
        return depth

    for line in lines:
        if active_delim is not None:
            if not (in_marker_block or skip_normahub_table or skip_inline_braces > 0):
                kept.append(line)
            if skip_inline_braces > 0:
                _, active_delim = _strip_toml_comment(line, active_delim)
            else:
                delta, _, active_delim = _bracket_delta_outside_strings(line, active_delim)
                if active_delim is None:
                    bracket_depth = max(0, bracket_depth + delta)
            continue

        if skip_inline_braces > 0:
            skip_inline_braces = max(0, skip_inline_braces + _count_braces(line))
            continue

        stripped = line.strip()
        if in_marker_block is not None:
            if stripped == in_marker_block:
                in_marker_block = None
                continue
            no_c_tmp, next_delim = _strip_toml_comment(line, None)
            if _parse_header_info(no_c_tmp.strip()) is not None:
                # Guard against corrupted missing END marker: do not delete subsequent user tables.
                in_marker_block = None
            else:
                active_delim = next_delim
                continue

        if stripped == CODEX_ROOT_BEGIN:
            in_marker_block = CODEX_ROOT_END
            continue
        if stripped == CODEX_PROVIDER_BEGIN:
            in_marker_block = CODEX_PROVIDER_END
            continue

        no_comment_raw, next_delim = _strip_toml_comment(line, None)
        no_comment = no_comment_raw.strip()

        if bracket_depth == 0:
            header_info = _parse_header_info(no_comment)
            if header_info is not None:
                table_name, _ = header_info
                seen_first_table = True
                current_table = table_name
                if table_name == "model_providers.normahub" or table_name.startswith(
                    "model_providers.normahub."
                ):
                    skip_normahub_table = True
                    continue
                skip_normahub_table = False
                kept.append(line)
                continue

        if skip_normahub_table:
            active_delim = next_delim
            continue

        if bracket_depth == 0 and "=" in no_comment:
            key_part = no_comment.split("=", 1)[0].strip()
            norm_key = ".".join(p.strip().strip('"').strip("'") for p in key_part.split("."))
            is_normahub_dotted = (
                norm_key == "model_providers.normahub"
                or norm_key.startswith("model_providers.normahub.")
                or (
                    current_table == "model_providers"
                    and (norm_key == "normahub" or norm_key.startswith("normahub."))
                )
            )
            if is_normahub_dotted:
                val_part = no_comment.split("=", 1)[1]
                br_delta = _count_braces(val_part)
                if br_delta > 0:
                    skip_inline_braces = br_delta
                active_delim = next_delim
                continue
            if strip_root_keys and not seen_first_table and norm_key in CODEX_ROOT_KEYS:
                active_delim = next_delim
                continue

        kept.append(line)
        delta, _, active_delim = _bracket_delta_outside_strings(line, None)
        if active_delim is None:
            bracket_depth = max(0, bracket_depth + delta)

    return "".join(kept)


def validate_toml_basic(text: str) -> None:
    """Pure-Python structural TOML fallback validator for Python < 3.11."""
    active_delim: str | None = None
    bracket_depth = 0
    brace_depth = 0
    seen_keys: dict[str, set[str]] = {"": set()}
    current_table = ""

    def _count_braces(s: str) -> int:
        d = 0
        q: str | None = None
        k = 0
        while k < len(s):
            c = s[k]
            if q:
                if c == "\\" and q == '"':
                    k += 2
                    continue
                if c == q:
                    q = None
            else:
                if c == "#":
                    break
                if c in ('"', "'"):
                    q = c
                elif c == "{":
                    d += 1
                elif c == "}":
                    d -= 1
            k += 1
        return d

    for lineno, line in enumerate(text.splitlines(), start=1):
        if active_delim is not None:
            delta, _, active_delim = _bracket_delta_outside_strings(line, active_delim)
            if active_delim is None:
                bracket_depth += delta
                if bracket_depth < 0:
                    raise ConfigError(f"Error: unmatched ']' in config.toml line {lineno}")
            continue

        if bracket_depth > 0 or brace_depth > 0:
            delta, unclosed, active_delim = _bracket_delta_outside_strings(line, None)
            if active_delim is None and unclosed:
                raise ConfigError(f"Error: unterminated string in config.toml line {lineno}")
            bracket_depth += delta
            if active_delim is None:
                brace_depth += _count_braces(line)
            if bracket_depth < 0 or brace_depth < 0:
                raise ConfigError(f"Error: unmatched bracket/brace in config.toml line {lineno}")
            continue

        no_c_raw, next_delim = _strip_toml_comment(line, None)
        no_c = no_c_raw.strip()
        if not no_c:
            continue

        if no_c.startswith("["):
            if not no_c.endswith("]"):
                raise ConfigError(f"Error: invalid TOML table header at line {lineno}: {no_c}")
            header_info = _parse_header_info(no_c)
            if header_info is None:
                raise ConfigError(f"Error: empty TOML table name at line {lineno}")
            table_name, is_array = header_info
            current_table = table_name
            if is_array:
                seen_keys[current_table] = set()
            else:
                seen_keys.setdefault(current_table, set())
            continue

        if "=" not in no_c:
            raise ConfigError(f"Error: invalid TOML syntax at line {lineno}: {no_c}")

        key_raw, val_raw = no_c.split("=", 1)
        key = key_raw.strip()
        val = val_raw.strip()
        if not key:
            raise ConfigError(f"Error: empty key in config.toml line {lineno}")
        if key in seen_keys[current_table]:
            raise ConfigError(
                f"Error: duplicate key '{key}' in table '[{current_table}]' at line {lineno}"
            )
        seen_keys[current_table].add(key)

        if not val:
            raise ConfigError(f"Error: missing value for '{key}' at line {lineno}")

        delta, unclosed, active_delim = _bracket_delta_outside_strings(val, None)
        if active_delim is None:
            if unclosed:
                raise ConfigError(f"Error: unterminated string at line {lineno}")
            bracket_depth += delta
            brace_depth += _count_braces(val)
            if bracket_depth < 0 or brace_depth < 0:
                raise ConfigError(f"Error: unmatched ']' at line {lineno}")

    if active_delim is not None or bracket_depth != 0 or brace_depth != 0:
        raise ConfigError("Error: unterminated multiline string or array in config.toml.")


def validate_toml(text: str) -> None:
    try:
        import tomllib
    except ImportError:
        validate_toml_basic(text)
        return
    try:
        tomllib.loads(text)
    except tomllib.TOMLDecodeError as exc:
        raise ConfigError(f"Error: refusing to write invalid config.toml: {exc}") from exc


def toml_string(value: str) -> str:
    out: list[str] = ['"']
    escapes = {
        "\b": r"\b",
        "\t": r"\t",
        "\n": r"\n",
        "\f": r"\f",
        "\r": r"\r",
        '"': r"\"",
        "\\": r"\\",
    }
    for ch in str(value):
        if ch in escapes:
            out.append(escapes[ch])
        else:
            code = ord(ch)
            if code < 0x20 or code == 0x7F:
                out.append(f"\\u{code:04X}")
            else:
                out.append(ch)
    out.append('"')
    return "".join(out)


# --- Tool configurators ------------------------------------------------------


def _require_home(tool_name: str, env_hint: str) -> Path:
    home = _home_path()
    if home is None:
        raise ConfigError(
            f"Error: HOME is unset and {env_hint} is not configured for {tool_name}."
        )
    return home


def _claude_paths() -> tuple[Path, Path, Path, Path, Path]:
    cfg_env = os.environ.get("CLAUDE_CONFIG_DIR", "").strip()
    if cfg_env:
        claude_dir = Path(cfg_env)
        claude_json = claude_dir / ".claude.json"
    else:
        home = _require_home("Claude", "CLAUDE_CONFIG_DIR")
        claude_dir = home / ".claude"
        claude_json = home / ".claude.json"
    settings_file = claude_dir / "settings.json"
    catalog_file = claude_dir / "cache" / "gateway-models.json"
    backup_dir = claude_dir / ".normahub-backups"
    return claude_dir, settings_file, catalog_file, claude_json, backup_dir


def _collect_claude_models(items: list[dict[str, Any]]) -> tuple[list[str], list[dict[str, Any]]]:
    models: list[str] = []
    model_items: list[dict[str, Any]] = []
    seen: set[str] = set()
    for item in items:
        model_id = item.get("id")
        if not isinstance(model_id, str) or not model_id.strip():
            continue
        model_id = model_id.strip()
        if model_id in seen:
            continue
        if not is_claude_model(model_id):
            continue
        if is_media_model(model_id, item):
            continue
        if not model_supports_messages(item):
            continue
        seen.add(model_id)
        models.append(model_id)
        model_items.append({"id": model_id, **item})
    return models, model_items


def configure_claude(
    action: str,
    api_key: str,
    items: list[dict[str, Any]],
    requested_model: str,
    allow_missing_backup: bool = False,
) -> bool:
    claude_dir, settings_file, catalog_file, claude_json, backup_dir = _claude_paths()
    roots = _allowed_roots(claude_dir)
    backup_map = {"settings.json": settings_file, "claude.json": claude_json}

    if action == "restore":
        restored = restore_latest_backup(backup_dir, backup_map, allowed_roots=roots)
        if not restored:
            if allow_missing_backup:
                return False
            raise ConfigError(f"Error: no Claude backups found in {backup_dir}")
        for entry in restored:
            print(f"Restored Claude config: {entry}")
        return True

    if action == "uninstall":
        if os.path.lexists(settings_file) and settings_file.exists():
            settings = load_json_object(settings_file, allowed_roots=roots)
            changed = False
            env = settings.get("env")
            is_normahub_claude = False
            if isinstance(env, dict):
                base_val = str(env.get("ANTHROPIC_BASE_URL", ""))
                tok_val = str(env.get("ANTHROPIC_AUTH_TOKEN", ""))
                is_normahub_claude = (
                    "normahub" in base_val.lower() or tok_val.startswith("nr_hub_")
                )
                if is_normahub_claude:
                    for key in CLAUDE_ENV_KEYS:
                        if key in env:
                            env.pop(key, None)
                            changed = True
                    if not env and "env" in settings:
                        settings.pop("env", None)
                        changed = True
            model_val = settings.get("model")
            if is_normahub_claude and isinstance(model_val, str) and model_val.startswith("claude-"):
                settings.pop("model", None)
                changed = True
            if changed:
                write_with_backup(
                    settings_file,
                    json.dumps(settings, ensure_ascii=False, indent=2) + "\n",
                    backup_dir,
                    "settings.json",
                    allowed_roots=roots,
                    is_uninstall=True,
                )
                print(f"Removed NormaHub Claude configuration from {settings_file}")
        if os.path.lexists(catalog_file):
            try:
                catalog_file.unlink()
            except OSError as exc:
                raise ConfigError(f"Error: cannot remove {catalog_file}: {exc}") from exc
            print(f"Removed {catalog_file}")
        return True

    models, model_items = _collect_claude_models(items)
    if not models:
        raise ConfigError("Error: NormaHub catalog contains no valid Claude /v1/messages models.")

    settings = load_json_object(settings_file, allowed_roots=roots)
    env = settings.get("env")
    if not isinstance(env, dict):
        env = {}
        settings["env"] = env

    if "ANTHROPIC_API_KEY" in env or os.environ.get("ANTHROPIC_API_KEY"):
        eprint(
            "[WARN] ANTHROPIC_API_KEY is set and may conflict with NormaHub ANTHROPIC_AUTH_TOKEN."
        )

    raw_auth = env.get("ANTHROPIC_AUTH_TOKEN")
    existing_auth = raw_auth.strip() if isinstance(raw_auth, str) else ""
    effective_key = api_key or existing_auth
    if not effective_key:
        raise ConfigError(
            "Error: no existing Claude ANTHROPIC_AUTH_TOKEN found; run install with an API key."
        )

    env.pop("ANTHROPIC_DEFAULT_FABLE_MODEL", None)
    env["ANTHROPIC_BASE_URL"] = ANTHROPIC_BASE_URL
    env["ANTHROPIC_AUTH_TOKEN"] = effective_key
    env["CLAUDE_CODE_ENABLE_GATEWAY_MODEL_DISCOVERY"] = "1"
    env["CLAUDE_CODE_DISABLE_1M_CONTEXT"] = "1"

    best_opus = pick_best_model(model_items, ("claude-opus-",))
    best_sonnet = pick_best_model(model_items, ("claude-sonnet-",))
    best_haiku = pick_best_model(model_items, ("claude-haiku-", "claude-fable-", "claude-sonnet-"))

    if best_opus:
        env["ANTHROPIC_DEFAULT_OPUS_MODEL"] = best_opus
    else:
        env.pop("ANTHROPIC_DEFAULT_OPUS_MODEL", None)
    if best_sonnet:
        env["ANTHROPIC_DEFAULT_SONNET_MODEL"] = best_sonnet
    else:
        env.pop("ANTHROPIC_DEFAULT_SONNET_MODEL", None)
    if best_haiku:
        env["ANTHROPIC_DEFAULT_HAIKU_MODEL"] = best_haiku
    else:
        env.pop("ANTHROPIC_DEFAULT_HAIKU_MODEL", None)

    if requested_model:
        if requested_model not in models:
            raise ConfigError(
                f"Error: requested Claude model '{requested_model}' is not available. "
                f"Available: {', '.join(models)}"
            )
        default_model = requested_model
    else:
        default_model = best_sonnet or best_opus or models[0]
    settings["model"] = default_model

    try:
        claude_dir.mkdir(parents=True, exist_ok=True)
        catalog_file.parent.mkdir(parents=True, exist_ok=True)
    except OSError as exc:
        raise ConfigError(f"Error: cannot create Claude directory {claude_dir}: {exc}") from exc

    write_with_backup(
        settings_file,
        json.dumps(settings, ensure_ascii=False, indent=2) + "\n",
        backup_dir,
        "settings.json",
        allowed_roots=roots,
    )
    write_atomic(
        catalog_file,
        json.dumps({"data": [{"id": model} for model in models]}, ensure_ascii=False, indent=2)
        + "\n",
        allowed_roots=roots,
    )

    onboarding = load_json_object(claude_json, allowed_roots=roots)
    if onboarding.get("hasCompletedOnboarding") is not True:
        onboarding["hasCompletedOnboarding"] = True
        write_with_backup(
            claude_json,
            json.dumps(onboarding, ensure_ascii=False, indent=2) + "\n",
            backup_dir,
            "claude.json",
            allowed_roots=roots,
        )

    print(f"Configured {len(models)} NormaHub Claude model(s) in {settings_file}")
    print(f"Default model: {default_model}")
    return True


def _codex_paths() -> tuple[Path, Path, Path, Path]:
    codex_env = os.environ.get("CODEX_HOME", "").strip()
    codex_dir = Path(codex_env) if codex_env else (_require_home("Codex", "CODEX_HOME") / ".codex")
    config_file = codex_dir / "config.toml"
    catalog_file = codex_dir / "normahub-models.json"
    backup_dir = codex_dir / ".normahub-backups"
    return codex_dir, config_file, catalog_file, backup_dir


def _unescape_toml_basic(raw: str) -> str:
    out: list[str] = []
    i = 0
    n = len(raw)
    escapes = {"b": "\b", "t": "\t", "n": "\n", "f": "\f", "r": "\r", '"': '"', "\\": "\\"}
    while i < n:
        ch = raw[i]
        if ch == "\\" and i + 1 < n:
            nxt = raw[i + 1]
            if nxt in escapes:
                out.append(escapes[nxt])
                i += 2
                continue
            if nxt == "u" and i + 5 < n:
                try:
                    out.append(chr(int(raw[i + 2 : i + 6], 16)))
                    i += 6
                    continue
                except ValueError:
                    pass
            if nxt == "U" and i + 9 < n:
                try:
                    out.append(chr(int(raw[i + 2 : i + 10], 16)))
                    i += 10
                    continue
                except ValueError:
                    pass
        out.append(ch)
        i += 1
    return "".join(out)


def _extract_existing_codex_bearer(text: str) -> str:
    try:
        import tomllib

        data = tomllib.loads(text)
        providers = data.get("model_providers")
        if isinstance(providers, dict):
            nh = providers.get("normahub")
            if isinstance(nh, dict):
                tok = nh.get("experimental_bearer_token")
                if isinstance(tok, str):
                    return tok
                return ""
    except Exception:
        pass

    # Fallback scoped section scanner for Python < 3.11 (tracks multiline strings & [tables]).
    active_delim: str | None = None
    in_normahub = False
    for line in text.splitlines():
        if active_delim is not None:
            _, active_delim = _strip_toml_comment(line, active_delim)
            continue
        no_c_raw, active_delim = _strip_toml_comment(line, None)
        no_c = no_c_raw.strip()
        if not no_c:
            continue
        header_info = _parse_header_info(no_c)
        if header_info is not None:
            in_normahub = header_info[0] == "model_providers.normahub"
            continue
        if in_normahub:
            m = re.match(r'^experimental_bearer_token\s*=\s*"([^"\\]*(?:\\.[^"\\]*)*)"', no_c)
            if m:
                return _unescape_toml_basic(m.group(1))
            m_lit = re.match(r"^experimental_bearer_token\s*=\s*'([^']*)'", no_c)
            if m_lit:
                return m_lit.group(1)
    return ""


def _collect_codex_models(
    items: list[dict[str, Any]],
) -> tuple[list[dict[str, Any]], list[dict[str, Any]]]:
    catalog: list[dict[str, Any]] = []
    valid_items: list[dict[str, Any]] = []
    seen: set[str] = set()
    priority = 0
    for item in items:
        model_id = item.get("id")
        if not isinstance(model_id, str) or not model_id.strip():
            continue
        model_id = model_id.strip()
        if model_id in seen:
            continue
        if is_claude_model(model_id) or is_media_model(model_id, item):
            continue
        if not model_supports_responses(item):
            continue
        seen.add(model_id)
        priority += 1
        context = item.get("context_window")
        context = context if isinstance(context, int) and not isinstance(context, bool) and context > 0 else None
        modalities = ["text", "image"] if model_supports_vision(item) else ["text"]
        catalog.append(
            {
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
                "base_instructions": (
                    "You are Codex, a coding agent. Work with the user in the current "
                    "workspace to complete software engineering tasks."
                ),
                "support_verbosity": bool(
                    isinstance(item.get("capabilities"), dict)
                    and item["capabilities"].get("verbosity", True)
                ),
                "default_verbosity": None,
                "apply_patch_tool_type": "freeform",
                "truncation_policy": {"mode": "tokens", "limit": 10000},
                "supports_parallel_tool_calls": True,
                "context_window": context,
                "max_context_window": context,
                "experimental_supported_tools": [],
                "input_modalities": modalities,
            }
        )
        valid_items.append({"id": model_id, **item})
    return catalog, valid_items


def configure_codex(
    action: str,
    api_key: str,
    items: list[dict[str, Any]],
    requested_model: str,
    inline_key: bool,
    allow_missing_backup: bool = False,
) -> bool:
    codex_dir, config_file, catalog_file, backup_dir = _codex_paths()
    roots = _allowed_roots(codex_dir)
    backup_map = {"config.toml": config_file}

    if action == "restore":
        restored = restore_latest_backup(backup_dir, backup_map, allowed_roots=roots)
        if not restored:
            if allow_missing_backup:
                return False
            raise ConfigError(f"Error: no Codex backups found in {backup_dir}")
        for entry in restored:
            print(f"Restored Codex config: {entry}")
        return True

    if action == "uninstall":
        if os.path.lexists(config_file) and config_file.exists():
            target = resolve_target(config_file, allowed_roots=roots)
            raw_text = read_text_safe(target, str(config_file))
            prov = _root_codex_provider(raw_text)
            strip_root = prov in ("", "normahub")
            cleaned = _strip_normahub_codex_toml(raw_text, strip_root_keys=strip_root).strip()
            final_text = (cleaned + "\n") if cleaned else ""
            if final_text != raw_text:
                validate_toml(final_text)
                write_with_backup(
                    config_file,
                    final_text,
                    backup_dir,
                    "config.toml",
                    allowed_roots=roots,
                    is_uninstall=True,
                )
                print(f"Removed NormaHub Codex configuration from {config_file}")
        if os.path.lexists(catalog_file):
            try:
                catalog_file.unlink()
            except OSError as exc:
                raise ConfigError(f"Error: cannot remove {catalog_file}: {exc}") from exc
            print(f"Removed {catalog_file}")
        return True

    catalog, valid_items = _collect_codex_models(items)
    if not catalog:
        raise ConfigError("Error: NormaHub catalog contains no valid Codex /v1/responses models.")

    available_ids = [entry["slug"] for entry in catalog]
    if requested_model:
        if requested_model not in available_ids:
            raise ConfigError(
                f"Error: requested Codex model '{requested_model}' is not available. "
                f"Available: {', '.join(available_ids)}"
            )
        default_model = requested_model
    else:
        default_model = pick_best_model(valid_items, ("gpt-",)) or available_ids[0]

    try:
        codex_dir.mkdir(parents=True, exist_ok=True)
    except OSError as exc:
        raise ConfigError(f"Error: cannot create Codex directory {codex_dir}: {exc}") from exc
    catalog_abs = resolve_target(catalog_file, allowed_roots=roots).resolve()
    write_atomic(
        catalog_file,
        json.dumps({"models": catalog}, ensure_ascii=False, indent=2) + "\n",
        allowed_roots=roots,
    )

    existing_text = ""
    cfg_target = resolve_target(config_file, allowed_roots=roots)
    if os.path.lexists(cfg_target) and cfg_target.exists():
        existing_text = read_text_safe(cfg_target, str(config_file))
        validate_toml(existing_text)

    preserved_bearer = _extract_existing_codex_bearer(existing_text)
    stripped = _strip_normahub_codex_toml(existing_text, strip_root_keys=True).strip()

    use_inline = inline_key or (action == "sync-models" and bool(preserved_bearer) and not api_key)
    auth_line = (
        f"experimental_bearer_token = {toml_string(api_key or preserved_bearer)}"
        if use_inline and (api_key or preserved_bearer)
        else 'env_key = "NORMAHUB_API_KEY"'
    )

    root_block = (
        f"{CODEX_ROOT_BEGIN}\n"
        f"model = {toml_string(default_model)}\n"
        'model_provider = "normahub"\n'
        f"model_catalog_json = {toml_string(str(catalog_abs))}\n"
        f"{CODEX_ROOT_END}\n"
    )
    provider_block = (
        f"{CODEX_PROVIDER_BEGIN}\n"
        "[model_providers.normahub]\n"
        'name = "NormaHub"\n'
        f"base_url = {toml_string(OPENAI_BASE_URL)}\n"
        'wire_api = "responses"\n'
        f"{auth_line}\n"
        f"{CODEX_PROVIDER_END}\n"
    )

    if stripped:
        result = f"{root_block}\n{stripped}\n\n{provider_block}"
    else:
        result = f"{root_block}\n{provider_block}"

    validate_toml(result)
    write_with_backup(config_file, result, backup_dir, "config.toml", allowed_roots=roots)
    print(f"Configured {len(catalog)} NormaHub Codex model(s) in {config_file}")
    print(f"Default model: {default_model}")
    if not use_inline:
        print('Codex auth uses env var: export NORMAHUB_API_KEY="<your-key>"')
    return True


def _opencode_paths() -> tuple[Path, Path, Path]:
    oc_env = os.environ.get("OPENCODE_CONFIG_DIR", "").strip()
    if oc_env:
        oc_dir = Path(oc_env)
    else:
        xdg = os.environ.get("XDG_CONFIG_HOME", "").strip()
        base = Path(xdg) if xdg else _require_home("OpenCode", "OPENCODE_CONFIG_DIR / XDG_CONFIG_HOME") / ".config"
        oc_dir = base / "opencode"

    json_path = oc_dir / "opencode.json"
    jsonc_path = oc_dir / "opencode.jsonc"
    config_file = jsonc_path if (jsonc_path.exists() and not json_path.exists()) else json_path
    backup_dir = oc_dir / ".normahub-backups"
    return oc_dir, config_file, backup_dir


def _collect_opencode_models(
    items: list[dict[str, Any]],
) -> tuple[dict[str, dict[str, Any]], dict[str, dict[str, Any]], list[dict[str, Any]], list[dict[str, Any]]]:
    openai_models: dict[str, dict[str, Any]] = {}
    anthropic_models: dict[str, dict[str, Any]] = {}
    openai_items: list[dict[str, Any]] = []
    anthropic_items: list[dict[str, Any]] = []
    seen: set[str] = set()

    for item in items:
        model_id = item.get("id")
        if not isinstance(model_id, str) or not model_id.strip():
            continue
        model_id = model_id.strip()
        if model_id in seen:
            continue
        if is_media_model(model_id, item) or not model_supports_text_chat(item):
            continue
        seen.add(model_id)

        context = item.get("context_window")
        context = context if isinstance(context, int) and not isinstance(context, bool) and context > 0 else 128000
        limits = item.get("limits") if isinstance(item.get("limits"), dict) else {}
        output = item.get("max_output_tokens")
        if not isinstance(output, int) or isinstance(output, bool) or output <= 0:
            output = item.get("output_tokens")
        if not isinstance(output, int) or isinstance(output, bool) or output <= 0:
            output = limits.get("output")
        if not isinstance(output, int) or isinstance(output, bool) or output <= 0:
            output = 65536

        modalities_in = ["text", "image"] if model_supports_vision(item) else ["text"]
        entry = {
            "name": model_id,
            "modalities": {"input": modalities_in, "output": ["text"]},
            "limit": {"context": context, "output": output},
        }
        if is_claude_model(model_id) and model_supports_messages(item):
            anthropic_models[model_id] = entry
            anthropic_items.append({"id": model_id, **item})
        else:
            openai_models[model_id] = entry
            openai_items.append({"id": model_id, **item})

    return openai_models, anthropic_models, openai_items, anthropic_items


def configure_opencode(
    action: str,
    api_key: str,
    items: list[dict[str, Any]],
    requested_model: str,
    inline_key: bool,
    allow_missing_backup: bool = False,
) -> bool:
    oc_dir, config_file, backup_dir = _opencode_paths()
    roots = _allowed_roots(oc_dir)
    backup_map = {"opencode.json": oc_dir / "opencode.json", "opencode.jsonc": oc_dir / "opencode.jsonc"}

    if action == "restore":
        # Prefer the active filename, else fallback to whichever backup exists.
        if _restore_candidates(backup_dir, config_file.name):
            chosen_map = {config_file.name: config_file}
        else:
            chosen_map = {k: v for k, v in backup_map.items() if _restore_candidates(backup_dir, k)}
        restored = restore_latest_backup(backup_dir, chosen_map, allowed_roots=roots) if chosen_map else []
        if not restored:
            if allow_missing_backup:
                return False
            raise ConfigError(f"Error: no OpenCode backups found in {backup_dir}")
        for entry in restored:
            print(f"Restored OpenCode config: {entry}")
        return True

    if action == "uninstall":
        target = resolve_target(config_file, allowed_roots=roots)
        if os.path.lexists(target) and target.exists():
            config = load_json_object(config_file, allow_jsonc=True, allowed_roots=roots)
            changed = False
            providers = config.get("provider")
            if isinstance(providers, dict):
                if "normahub" in providers:
                    providers.pop("normahub", None)
                    changed = True
                if "normahub-anthropic" in providers:
                    providers.pop("normahub-anthropic", None)
                    changed = True
                if not providers and "provider" in config:
                    config.pop("provider", None)
                    changed = True
            model_val = config.get("model")
            if isinstance(model_val, str) and (
                model_val.startswith("normahub/") or model_val.startswith("normahub-anthropic/")
            ):
                config.pop("model", None)
                changed = True
            if changed:
                write_with_backup(
                    config_file,
                    json.dumps(config, ensure_ascii=False, indent=2) + "\n",
                    backup_dir,
                    config_file.name,
                    allowed_roots=roots,
                    is_uninstall=True,
                )
                print(f"Removed NormaHub OpenCode configuration from {config_file}")
        return True

    openai_models, anthropic_models, openai_items, anthropic_items = _collect_opencode_models(items)
    if not openai_models and not anthropic_models:
        raise ConfigError("Error: NormaHub catalog contains no valid OpenCode models.")

    config = load_json_object(config_file, allow_jsonc=True, allowed_roots=roots)
    providers = config.get("provider")
    if not isinstance(providers, dict):
        providers = {}
        config["provider"] = providers

    existing_inline_key = ""
    for pname in ("normahub", "normahub-anthropic"):
        if isinstance(providers.get(pname), dict):
            opts = providers[pname].get("options")
            if isinstance(opts, dict) and isinstance(opts.get("apiKey"), str) and opts["apiKey"].strip():
                existing_inline_key = opts["apiKey"].strip()
                break

    env_placeholder = "{env:NORMAHUB_API_KEY}"
    use_inline = inline_key or (
        action == "sync-models"
        and bool(existing_inline_key)
        and existing_inline_key != env_placeholder
        and not api_key
    )
    key_value = (api_key or existing_inline_key) if use_inline else env_placeholder

    if openai_models:
        providers["normahub"] = {
            "npm": "@ai-sdk/openai-compatible",
            "name": "NormaHub (OpenAI)",
            "options": {
                "apiKey": key_value,
                "baseURL": OPENAI_BASE_URL,
            },
            "models": openai_models,
        }
    else:
        providers.pop("normahub", None)

    if anthropic_models:
        providers["normahub-anthropic"] = {
            "npm": "@ai-sdk/anthropic",
            "name": "NormaHub (Claude)",
            "options": {
                "apiKey": key_value,
                # @ai-sdk/anthropic appends /v1/messages itself, so omit /v1 here.
                "baseURL": ANTHROPIC_BASE_URL,
                "headers": {"Authorization": f"Bearer {key_value}"},
            },
            "models": anthropic_models,
        }
    else:
        providers.pop("normahub-anthropic", None)

    if "$schema" not in config:
        config["$schema"] = "https://opencode.ai/config.json"

    all_qualified: dict[str, str] = {}
    for mid in openai_models:
        all_qualified[mid] = f"normahub/{mid}"
    for mid in anthropic_models:
        all_qualified[mid] = f"normahub-anthropic/{mid}"

    current_model = config.get("model")
    if requested_model:
        if requested_model in all_qualified:
            config["model"] = all_qualified[requested_model]
        elif requested_model in set(all_qualified.values()):
            config["model"] = requested_model
        else:
            raise ConfigError(
                f"Error: requested OpenCode model '{requested_model}' is not available."
            )
    else:
        keep_existing = isinstance(current_model, str) and bool(current_model) and (
            (
                not current_model.startswith("normahub/")
                and not current_model.startswith("normahub-anthropic/")
            )
            or current_model in set(all_qualified.values())
        )
        if not keep_existing:
            best_oai = pick_best_model(openai_items, ("gpt-",))
            best_ant = pick_best_model(anthropic_items, ("claude-sonnet-", "claude-opus-"))
            if best_oai:
                config["model"] = f"normahub/{best_oai}"
            elif openai_models:
                config["model"] = f"normahub/{next(iter(openai_models))}"
            elif best_ant:
                config["model"] = f"normahub-anthropic/{best_ant}"
            else:
                config["model"] = f"normahub-anthropic/{next(iter(anthropic_models))}"

    try:
        oc_dir.mkdir(parents=True, exist_ok=True)
    except OSError as exc:
        raise ConfigError(f"Error: cannot create OpenCode directory {oc_dir}: {exc}") from exc
    write_with_backup(
        config_file,
        json.dumps(config, ensure_ascii=False, indent=2) + "\n",
        backup_dir,
        config_file.name,
        allowed_roots=roots,
    )
    print(
        f"Configured {len(openai_models) + len(anthropic_models)} NormaHub OpenCode model(s) "
        f"in {config_file}"
    )
    print(f"Default model: {config['model']}")
    if not use_inline:
        print('OpenCode auth uses env var: export NORMAHUB_API_KEY="<your-key>"')
    return True


CLI_TOOLS = ("claude", "codex", "opencode")
IDE_TOOLS = ("continue", "roo", "cline", "cursor")
ALL_KNOWN_TOOLS = CLI_TOOLS + IDE_TOOLS

CONTINUE_BEGIN = "# BEGIN NORMAHUB CONTINUE"
CONTINUE_END = "# END NORMAHUB CONTINUE"


def expand_tools(tool_arg: str) -> list[str]:
    if tool_arg == "all":
        return list(CLI_TOOLS)
    if tool_arg == "ide":
        return list(IDE_TOOLS)
    if tool_arg == "everything":
        return list(ALL_KNOWN_TOOLS)
    return [tool_arg]


def _cli_ansi_enabled() -> bool:
    if os.environ.get("NO_COLOR") or os.environ.get("NH_NO_COLOR") == "1":
        return False
    if os.environ.get("TERM", "") == "dumb":
        return False
    try:
        return sys.stdout.isatty()
    except Exception:
        return False


def _fmt(code: str, text: str) -> str:
    if not _cli_ansi_enabled():
        return text
    return f"\033[{code}m{text}\033[0m"


def _emit_step(
    summary_rows: list[tuple[str, str, str, str]] | None,
    tool: str,
    status: str,
    detail: str,
    target: str,
    fallback_line: str,
) -> None:
    if summary_rows is not None:
        summary_rows.append((tool, status, detail, target))
    else:
        print(fallback_line)


def _render_setup_summary(
    action: str,
    rows: list[tuple[str, str, str, str]],
    tools: list[str],
    api_url: str,
) -> None:
    if not rows:
        return
    print(f"{_fmt('1', 'normahub / setup')}  {_fmt('2', f'gateway={api_url}  action={action}')}")
    print(_fmt("2", "-" * 72))
    for tool, status, detail, target in rows:
        status_pad = f"{status:<11}"
        if status == "configured":
            status_col = _fmt("32", status_pad)
        elif status in ("removed", "restored"):
            status_col = _fmt("33", status_pad)
        else:
            status_col = status_pad
        print(f"  {tool:<9}  {status_col}  {detail:<28}  {target}")
    print(_fmt("2", "-" * 72))
    if action in ("install", "sync-models") and any(t in IDE_TOOLS for t in tools):
        print(
            "  vscode     native BYOK extension -> "
            "https://github.com/normahubcc/normahub-vscode-extension"
        )


def _collect_openai_chat_items(items: list[dict[str, Any]]) -> list[dict[str, Any]]:
    collected: list[dict[str, Any]] = []
    seen: set[str] = set()
    for item in items:
        model_id = item.get("id")
        if not isinstance(model_id, str) or not model_id.strip():
            continue
        mid = model_id.strip()
        if mid in seen:
            continue
        if is_media_model(mid, item) or not model_supports_openai_chat(item):
            continue
        seen.add(mid)
        collected.append({"id": mid, **item})
    return collected


def _pick_openai_primary_and_fast(
    chat_items: list[dict[str, Any]],
    requested_model: str,
    tool_label: str,
) -> tuple[dict[str, Any], dict[str, Any]]:
    by_id = {str(it["id"]): it for it in chat_items}
    if requested_model:
        if requested_model not in by_id:
            raise ConfigError(
                f"Error: requested {tool_label} model '{requested_model}' is not available."
            )
        primary_id = requested_model
    else:
        primary_id = (
            pick_best_model(chat_items, ("gpt-", "claude-sonnet-", "deepseek-", "gemini-"))
            or chat_items[0]["id"]
        )
    fast_pool = [it for it in chat_items if it["id"] != primary_id]
    fast_id = (
        pick_best_model(
            fast_pool,
            ("deepseek-", "gemini-", "qwen", "glm-", "claude-fable-", "claude-haiku-"),
        )
        or (fast_pool[0]["id"] if fast_pool else primary_id)
    )
    return by_id[primary_id], by_id[fast_id]


def _continue_paths() -> tuple[Path, Path, Path]:
    c_env = os.environ.get("CONTINUE_GLOBAL_DIR", "").strip()
    c_dir = Path(c_env) if c_env else (_require_home("Continue", "CONTINUE_GLOBAL_DIR") / ".continue")
    return c_dir, c_dir / "config.yaml", c_dir / ".normahub-backups"


def _profiles_paths() -> tuple[Path, Path]:
    p_env = os.environ.get("NORMAHUB_PROFILES_DIR", "").strip()
    p_dir = (
        Path(p_env)
        if p_env
        else (_require_home("IDE profiles", "NORMAHUB_PROFILES_DIR") / ".normahub" / "profiles")
    )
    return p_dir, p_dir / ".normahub-backups"


def _cline_global_state_path() -> Path | None:
    c_env = os.environ.get("CLINE_DIR", "").strip()
    if c_env:
        return Path(c_env) / "data" / "globalState.json"
    home = _home_path()
    return (home / ".cline" / "data" / "globalState.json") if home is not None else None


def _yaml_dq(value: str) -> str:
    escaped = (
        value.replace("\\", "\\\\")
        .replace('"', '\\"')
        .replace("\n", "\\n")
        .replace("\r", "\\r")
        .replace("\t", "\\t")
    )
    return f'"{escaped}"'


def _unescape_yaml_dq(raw: str) -> str:
    out: list[str] = []
    i = 0
    escapes = {"n": "\n", "r": "\r", "t": "\t", '"': '"', "\\": "\\"}
    while i < len(raw):
        ch = raw[i]
        if ch == "\\" and i + 1 < len(raw) and raw[i + 1] in escapes:
            out.append(escapes[raw[i + 1]])
            i += 2
            continue
        out.append(ch)
        i += 1
    return "".join(out)


def _extract_continue_inline_key(text: str) -> str:
    in_block = False
    for line in text.splitlines():
        s = line.strip()
        if s == CONTINUE_BEGIN:
            in_block = True
            continue
        if s == CONTINUE_END:
            in_block = False
            continue
        if in_block:
            m = re.match(r"^\s*apiKey\s*:\s*(.+?)\s*$", line)
            if not m:
                continue
            val = m.group(1).strip()
            if val.startswith('"') and val.endswith('"') and len(val) >= 2:
                val = _unescape_yaml_dq(val[1:-1])
            elif val.startswith("'") and val.endswith("'") and len(val) >= 2:
                val = val[1:-1].replace("''", "'")
            if val and "secrets.NORMAHUB_API_KEY" not in val:
                return val
    return ""


def _strip_continue_block(text: str, uninstall: bool = False) -> str:
    lines = text.splitlines()
    out: list[str] = []
    in_block = False
    for line in lines:
        s = line.strip()
        if s == CONTINUE_BEGIN:
            in_block = True
            continue
        if s == CONTINUE_END and in_block:
            in_block = False
            continue
        if not in_block:
            out.append(line)

    if uninstall:
        normalized: list[str] = []
        idx = 0
        while idx < len(out):
            line = out[idx]
            if re.match(r"^models\s*:\s*(?:#.*)?$", line):
                j = idx + 1
                while j < len(out) and not out[j].strip():
                    j += 1
                has_entries = j < len(out) and (out[j].startswith(" ") or out[j].startswith("\t"))
                normalized.append(line if has_entries else "models: []")
            else:
                normalized.append(line)
            idx += 1
        out = normalized

    joined = "\n".join(out).strip("\n")
    return (joined + "\n") if joined else ""


def _build_continue_block(
    primary_id: str,
    fast_id: str,
    key_expr: str,
    indent: str = "  ",
) -> list[str]:
    p_key = indent + "  "
    r_item = indent + "    "
    lines = [
        f"{indent}{CONTINUE_BEGIN}",
        f"{indent}- name: NormaHub ({primary_id})",
        f"{p_key}provider: openai",
        f"{p_key}model: {primary_id}",
        f"{p_key}apiBase: {OPENAI_BASE_URL}",
        f"{p_key}apiKey: {key_expr}",
        f"{p_key}roles:",
        f"{r_item}- chat",
        f"{r_item}- edit",
        f"{r_item}- apply",
    ]
    if fast_id != primary_id:
        lines.extend(
            [
                f"{indent}- name: NormaHub Fast ({fast_id})",
                f"{p_key}provider: openai",
                f"{p_key}model: {fast_id}",
                f"{p_key}apiBase: {OPENAI_BASE_URL}",
                f"{p_key}apiKey: {key_expr}",
                f"{p_key}roles:",
                f"{r_item}- autocomplete",
                f"{r_item}- summarize",
            ]
        )
    lines.append(f"{indent}{CONTINUE_END}")
    return lines


def _render_continue_yaml(
    existing: str,
    primary_id: str,
    fast_id: str,
    key_expr: str,
) -> str:
    cleaned = _strip_continue_block(existing, uninstall=False)
    if not cleaned.strip():
        header = ["name: NormaHub Local Config", "version: 1.0.0", "schema: v1", "models:"]
        return "\n".join([*header, *_build_continue_block(primary_id, fast_id, key_expr, "  ")]) + "\n"

    lines = cleaned.splitlines()
    out: list[str] = []
    inserted = False
    for idx, line in enumerate(lines):
        m_empty = re.match(r"^(models\s*:)\s*\[\s*\]\s*(?:#.*)?$", line)
        m_key = re.match(r"^models\s*:\s*(?:#.*)?$", line)
        if not inserted and (m_empty or m_key):
            out.append("models:" if m_empty else line)
            indent = "  "
            for nxt in lines[idx + 1 :]:
                if not nxt.strip() or nxt.strip().startswith("#"):
                    continue
                m_ind = re.match(r"^([ \t]+)-\s", nxt)
                if m_ind:
                    indent = m_ind.group(1)
                break
            out.extend(_build_continue_block(primary_id, fast_id, key_expr, indent))
            inserted = True
        else:
            out.append(line)

    if not inserted:
        if out and out[-1].strip():
            out.append("")
        out.append("models:")
        out.extend(_build_continue_block(primary_id, fast_id, key_expr, "  "))

    return "\n".join(out).rstrip("\n") + "\n"


def configure_continue(
    action: str,
    api_key: str,
    items: list[dict[str, Any]],
    requested_model: str,
    inline_key: bool,
    allow_missing_backup: bool = False,
    summary_rows: list[tuple[str, str, str, str]] | None = None,
) -> bool:
    c_dir, config_file, backup_dir = _continue_paths()
    roots = _allowed_roots(c_dir)
    if action == "restore":
        restored = restore_latest_backup(backup_dir, {"config.yaml": config_file}, allowed_roots=roots)
        if not restored:
            if allow_missing_backup:
                return False
            raise ConfigError(f"Error: no Continue backups found in {backup_dir}")
        _emit_step(
            summary_rows,
            "continue",
            "restored",
            Path(restored[0].split(" <- ")[1]).name,
            str(config_file),
            f"Restored Continue config: {restored[0]}",
        )
        return True

    if action == "uninstall":
        target = resolve_target(config_file, allowed_roots=roots)
        if os.path.lexists(target) and target.exists():
            raw = read_text_safe(target, str(config_file))
            if CONTINUE_BEGIN in raw:
                cleaned = _strip_continue_block(raw, uninstall=True)
                write_with_backup(
                    config_file,
                    cleaned,
                    backup_dir,
                    "config.yaml",
                    allowed_roots=roots,
                    is_uninstall=True,
                )
                _emit_step(
                    summary_rows,
                    "continue",
                    "removed",
                    "section stripped",
                    str(config_file),
                    f"Removed NormaHub Continue block from {config_file}",
                )
        return True

    chat_items = _collect_openai_chat_items(items)
    if not chat_items:
        raise ConfigError("Error: NormaHub catalog contains no valid OpenAI-compatible models.")
    primary, fast = _pick_openai_primary_and_fast(chat_items, requested_model, "Continue")

    existing = ""
    target = resolve_target(config_file, allowed_roots=roots)
    if os.path.lexists(target) and target.exists():
        existing = read_text_safe(target, str(config_file))

    preserved_key = _extract_continue_inline_key(existing)
    use_inline = inline_key or (action == "sync-models" and bool(preserved_key) and not api_key)
    eff_key = api_key or preserved_key
    key_expr = _yaml_dq(eff_key) if (use_inline and eff_key) else "${{ secrets.NORMAHUB_API_KEY }}"

    rendered = _render_continue_yaml(existing, str(primary["id"]), str(fast["id"]), key_expr)
    try:
        c_dir.mkdir(parents=True, exist_ok=True)
    except OSError as exc:
        raise ConfigError(f"Error: cannot create Continue directory {c_dir}: {exc}") from exc
    write_with_backup(config_file, rendered, backup_dir, "config.yaml", allowed_roots=roots)
    _emit_step(
        summary_rows,
        "continue",
        "configured",
        f"model={primary['id']}",
        str(config_file),
        f"Configured Continue ({primary['id']}, {fast['id']}) in {config_file}",
    )
    return True


def _backup_then_remove(
    path: Path,
    backup_dir: Path,
    backup_tag: str,
    allowed_roots: tuple[Path, ...],
) -> bool:
    target = resolve_target(path, allowed_roots=allowed_roots)
    if not os.path.lexists(target):
        return False
    if target.exists():
        existing = read_text_safe(target, str(path))
        if backup_dir.is_symlink():
            raise ConfigError(f"Error: refusing symlink backup directory {backup_dir}")
        backup_dir.mkdir(parents=True, exist_ok=True)
        os.chmod(backup_dir, 0o700)
        bak_path = _next_backup_path(backup_dir, backup_tag, ".pre-uninstall.bak")
        write_atomic(
            bak_path,
            existing,
            mode=0o600,
            allowed_roots=(Path(os.path.realpath(backup_dir)),),
        )
    try:
        path.unlink()
    except OSError as exc:
        raise ConfigError(f"Error: cannot remove {path}: {exc}") from exc
    return True


def configure_roo(
    action: str,
    api_key: str,
    items: list[dict[str, Any]],
    requested_model: str,
    inline_key: bool,
    allow_missing_backup: bool = False,
    summary_rows: list[tuple[str, str, str, str]] | None = None,
) -> bool:
    p_dir, backup_dir = _profiles_paths()
    profile_file = p_dir / "roo-code-settings.json"
    roots = _allowed_roots(p_dir)

    if action == "restore":
        restored = restore_latest_backup(
            backup_dir, {"roo-code-settings.json": profile_file}, allowed_roots=roots
        )
        if not restored:
            if allow_missing_backup:
                return False
            raise ConfigError(f"Error: no Roo Code backups found in {backup_dir}")
        _emit_step(
            summary_rows,
            "roo",
            "restored",
            Path(restored[0].split(" <- ")[1]).name,
            str(profile_file),
            f"Restored Roo Code profile: {restored[0]}",
        )
        return True

    if action == "uninstall":
        target = resolve_target(profile_file, allowed_roots=roots)
        if os.path.lexists(target) and target.exists():
            data = load_json_object(profile_file, allowed_roots=roots)
            pp = data.get("providerProfiles")
            changed = False
            if isinstance(pp, dict):
                cfgs = pp.get("apiConfigs")
                if isinstance(cfgs, dict) and "NormaHub" in cfgs:
                    cfgs.pop("NormaHub", None)
                    changed = True
                if pp.get("currentApiConfigName") == "NormaHub":
                    pp["currentApiConfigName"] = next(iter(cfgs), "") if isinstance(cfgs, dict) else ""
                    changed = True
                if isinstance(cfgs, dict) and not cfgs:
                    if _backup_then_remove(profile_file, backup_dir, "roo-code-settings.json", roots):
                        _emit_step(
                            summary_rows,
                            "roo",
                            "removed",
                            "profile deleted",
                            str(profile_file),
                            f"Removed Roo Code profile {profile_file}",
                        )
                    return True
            if changed:
                write_with_backup(
                    profile_file,
                    json.dumps(data, ensure_ascii=False, indent=2) + "\n",
                    backup_dir,
                    "roo-code-settings.json",
                    allowed_roots=roots,
                    is_uninstall=True,
                )
                _emit_step(
                    summary_rows,
                    "roo",
                    "removed",
                    "NormaHub entry",
                    str(profile_file),
                    f"Removed NormaHub profile from {profile_file}",
                )
        return True

    chat_items = _collect_openai_chat_items(items)
    if not chat_items:
        raise ConfigError("Error: NormaHub catalog contains no valid OpenAI-compatible models.")
    primary, _ = _pick_openai_primary_and_fast(chat_items, requested_model, "Roo Code")

    data = load_json_object(profile_file, allowed_roots=roots)
    pp = data.get("providerProfiles")
    if not isinstance(pp, dict):
        pp = {}
        data["providerProfiles"] = pp
    cfgs = pp.get("apiConfigs")
    if not isinstance(cfgs, dict):
        cfgs = {}
        pp["apiConfigs"] = cfgs

    existing_key = ""
    if isinstance(cfgs.get("NormaHub"), dict):
        raw_k = cfgs["NormaHub"].get("openAiApiKey")
        if isinstance(raw_k, str):
            existing_key = raw_k.strip()
    placeholder = "${NORMAHUB_API_KEY}"
    use_inline = inline_key or (
        action == "sync-models" and bool(existing_key) and existing_key != placeholder and not api_key
    )
    key_val = (api_key or existing_key) if use_inline else placeholder

    ctx_val = primary.get("context_window")
    ctx_int = ctx_val if isinstance(ctx_val, int) and not isinstance(ctx_val, bool) and ctx_val > 0 else 128000
    out_int = _extract_output_tokens(primary)
    pricing = primary.get("pricing") if isinstance(primary.get("pricing"), dict) else {}
    supports_cache = _positive_price(pricing.get("input_price_per_million_cached")) or str(
        pricing.get("cache_percent", "0")
    ) not in ("0", "0.0", "0.00", "")

    cfgs["NormaHub"] = {
        "id": "normahub",
        "apiProvider": "openai",
        "openAiBaseUrl": OPENAI_BASE_URL,
        "openAiApiKey": key_val,
        "openAiModelId": str(primary["id"]),
        "diffEnabled": True,
        "todoListEnabled": True,
        "openAiCustomModelInfo": {
            "maxTokens": out_int,
            "contextWindow": ctx_int,
            "supportsImages": model_supports_vision(primary),
            "supportsPromptCache": supports_cache,
        },
    }
    if not pp.get("currentApiConfigName"):
        pp["currentApiConfigName"] = "NormaHub"

    p_dir.mkdir(parents=True, exist_ok=True)
    write_with_backup(
        profile_file,
        json.dumps(data, ensure_ascii=False, indent=2) + "\n",
        backup_dir,
        "roo-code-settings.json",
        allowed_roots=roots,
    )
    _emit_step(
        summary_rows,
        "roo",
        "configured",
        f"model={primary['id']}",
        str(profile_file),
        f"Wrote Roo Code import profile ({primary['id']}) to {profile_file}",
    )
    return True


def configure_cline(
    action: str,
    api_key: str,
    items: list[dict[str, Any]],
    requested_model: str,
    inline_key: bool,
    allow_missing_backup: bool = False,
    summary_rows: list[tuple[str, str, str, str]] | None = None,
) -> bool:
    p_dir, backup_dir = _profiles_paths()
    profile_file = p_dir / "cline-openai-compatible.json"
    gs_path = _cline_global_state_path()
    extra_roots = [p_dir]
    if gs_path is not None:
        extra_roots.append(gs_path.parent)
    roots = _allowed_roots(p_dir) + tuple(
        Path(os.path.realpath(r)) for r in extra_roots if os.path.exists(r) or r == p_dir
    )
    if gs_path is not None:
        roots = roots + (Path(os.path.realpath(gs_path.parent.parent)),)

    if action == "restore":
        restore_map: dict[str, Path] = {"cline-openai-compatible.json": profile_file}
        if gs_path is not None and _restore_candidates(backup_dir, "cline-globalState.json"):
            restore_map["cline-globalState.json"] = gs_path
        restored = restore_latest_backup(backup_dir, restore_map, allowed_roots=roots)
        if not restored:
            if allow_missing_backup:
                return False
            raise ConfigError(f"Error: no Cline backups found in {backup_dir}")
        _emit_step(
            summary_rows,
            "cline",
            "restored",
            Path(restored[0].split(" <- ")[1]).name,
            str(profile_file),
            f"Restored Cline configuration: {restored[0]}",
        )
        return True

    if action == "uninstall":
        removed_any = False
        if os.path.lexists(profile_file):
            removed_any = (
                _backup_then_remove(profile_file, backup_dir, "cline-openai-compatible.json", roots)
                or removed_any
            )
        if gs_path is not None and os.path.lexists(resolve_target(gs_path, allowed_roots=roots)) and gs_path.exists():
            gs = load_json_object(gs_path, allowed_roots=roots)
            if "normahub" in str(gs.get("openAiBaseUrl", "")).lower():
                for k in ("openAiBaseUrl", "openAiApiKey", "openAiModelId"):
                    gs.pop(k, None)
                for k in ("apiProvider", "planModeApiProvider", "actModeApiProvider"):
                    if gs.get(k) == "openai-compatible":
                        gs.pop(k, None)
                write_with_backup(
                    gs_path,
                    json.dumps(gs, ensure_ascii=False, indent=2) + "\n",
                    backup_dir,
                    "cline-globalState.json",
                    allowed_roots=roots,
                    is_uninstall=True,
                )
                removed_any = True
        if removed_any:
            _emit_step(
                summary_rows,
                "cline",
                "removed",
                "profile cleared",
                str(profile_file),
                f"Removed NormaHub Cline configuration ({profile_file})",
            )
        return True

    chat_items = _collect_openai_chat_items(items)
    if not chat_items:
        raise ConfigError("Error: NormaHub catalog contains no valid OpenAI-compatible models.")
    primary, fast = _pick_openai_primary_and_fast(chat_items, requested_model, "Cline")

    existing_profile = load_json_object(profile_file, allowed_roots=roots)
    raw_k = existing_profile.get("openAiApiKey")
    existing_key = raw_k.strip() if isinstance(raw_k, str) else ""
    placeholder = "${NORMAHUB_API_KEY}"
    use_inline = inline_key or (
        action == "sync-models" and bool(existing_key) and existing_key != placeholder and not api_key
    )
    key_val = (api_key or existing_key) if use_inline else placeholder

    profile_payload: dict[str, Any] = {
        "apiProvider": "openai-compatible",
        "openAiBaseUrl": OPENAI_BASE_URL,
        "openAiApiKey": key_val,
        "openAiModelId": str(primary["id"]),
        "planModeApiProvider": "openai-compatible",
        "actModeApiProvider": "openai-compatible",
        "recommendedModels": [str(it["id"]) for it in chat_items[:12]],
        "fastModel": str(fast["id"]),
        "docs": "https://normahub.cc/guides/cline",
    }

    p_dir.mkdir(parents=True, exist_ok=True)
    write_with_backup(
        profile_file,
        json.dumps(profile_payload, ensure_ascii=False, indent=2) + "\n",
        backup_dir,
        "cline-openai-compatible.json",
        allowed_roots=roots,
    )

    target_shown = str(profile_file)
    if gs_path is not None and os.path.lexists(resolve_target(gs_path, allowed_roots=roots)) and gs_path.exists():
        gs = load_json_object(gs_path, allowed_roots=roots)
        gs["apiProvider"] = "openai-compatible"
        gs["openAiBaseUrl"] = OPENAI_BASE_URL
        gs["openAiModelId"] = str(primary["id"])
        gs["planModeApiProvider"] = "openai-compatible"
        gs["actModeApiProvider"] = "openai-compatible"
        if use_inline and key_val != placeholder:
            gs["openAiApiKey"] = key_val
        write_with_backup(
            gs_path,
            json.dumps(gs, ensure_ascii=False, indent=2) + "\n",
            backup_dir,
            "cline-globalState.json",
            allowed_roots=roots,
        )
        target_shown = f"{profile_file} (+globalState.json)"

    _emit_step(
        summary_rows,
        "cline",
        "configured",
        f"model={primary['id']}",
        target_shown,
        f"Configured Cline ({primary['id']}) -> {target_shown}",
    )
    return True


def configure_cursor(
    action: str,
    items: list[dict[str, Any]],
    requested_model: str,
    allow_missing_backup: bool = False,
    summary_rows: list[tuple[str, str, str, str]] | None = None,
) -> bool:
    p_dir, backup_dir = _profiles_paths()
    manifest_file = p_dir / "cursor-normahub.json"
    roots = _allowed_roots(p_dir)

    if action == "restore":
        restored = restore_latest_backup(
            backup_dir, {"cursor-normahub.json": manifest_file}, allowed_roots=roots
        )
        if not restored:
            if allow_missing_backup:
                return False
            raise ConfigError(f"Error: no Cursor manifest backups found in {backup_dir}")
        _emit_step(
            summary_rows,
            "cursor",
            "restored",
            Path(restored[0].split(" <- ")[1]).name,
            str(manifest_file),
            f"Restored Cursor manifest: {restored[0]}",
        )
        return True

    if action == "uninstall":
        if os.path.lexists(manifest_file) and _backup_then_remove(
            manifest_file, backup_dir, "cursor-normahub.json", roots
        ):
            _emit_step(
                summary_rows,
                "cursor",
                "removed",
                "manifest deleted",
                str(manifest_file),
                f"Removed Cursor reference manifest {manifest_file}",
            )
        return True

    chat_items = _collect_openai_chat_items(items)
    if not chat_items:
        raise ConfigError("Error: NormaHub catalog contains no valid OpenAI-compatible models.")
    primary, fast = _pick_openai_primary_and_fast(chat_items, requested_model, "Cursor")

    manifest = {
        "provider": "normahub",
        "overrideOpenAIBaseUrl": OPENAI_BASE_URL,
        "defaultModel": str(primary["id"]),
        "fastModel": str(fast["id"]),
        "recommendedModels": [str(it["id"]) for it in chat_items[:12]],
        "steps": [
            "Open Cursor Settings -> Models -> Enable OpenAI API Key and paste your key from https://normahub.cc/dashboard",
            f"Enable Override OpenAI Base URL and set {OPENAI_BASE_URL}",
            f"Add Model ID {primary['id']} (and {fast['id']} for fast tasks), then click Verify",
        ],
        "docs": "https://normahub.cc/guides/cursor",
    }
    p_dir.mkdir(parents=True, exist_ok=True)
    write_with_backup(
        manifest_file,
        json.dumps(manifest, ensure_ascii=False, indent=2) + "\n",
        backup_dir,
        "cursor-normahub.json",
        allowed_roots=roots,
    )
    _emit_step(
        summary_rows,
        "cursor",
        "configured",
        f"model={primary['id']}",
        str(manifest_file),
        f"Wrote Cursor reference manifest ({primary['id']}) to {manifest_file}",
    )
    return True


def _preflight_tools(
    tools: list[str],
    action: str,
    api_key: str,
    items: list[dict[str, Any]],
    requested_model: str,
) -> None:
    """Validate all targeted tools/configs/catalog slices BEFORE writing any file."""
    for tool in tools:
        if tool == "claude":
            c_dir, s_file, _, c_json, b_dir = _claude_paths()
            roots = _allowed_roots(c_dir)
            if b_dir.is_symlink():
                raise ConfigError(f"Error: refusing symlink backup directory {b_dir}")
            if action in ("install", "sync-models"):
                models, _ = _collect_claude_models(items)
                if not models:
                    raise ConfigError(
                        "Error: NormaHub catalog contains no valid Claude /v1/messages models."
                    )
                if requested_model and requested_model not in models:
                    raise ConfigError(
                        f"Error: requested Claude model '{requested_model}' is not available."
                    )
                settings = load_json_object(s_file, allowed_roots=roots)
                load_json_object(c_json, allowed_roots=roots)
                env = settings.get("env")
                raw_auth = env.get("ANTHROPIC_AUTH_TOKEN") if isinstance(env, dict) else None
                existing_auth = raw_auth.strip() if isinstance(raw_auth, str) else ""
                if not (api_key or existing_auth):
                    raise ConfigError(
                        "Error: no existing Claude ANTHROPIC_AUTH_TOKEN found; run install with an API key."
                    )
            elif action == "uninstall":
                if os.path.lexists(s_file) and s_file.exists():
                    load_json_object(s_file, allowed_roots=roots)
        elif tool == "codex":
            x_dir, x_cfg, _, b_dir = _codex_paths()
            roots = _allowed_roots(x_dir)
            if b_dir.is_symlink():
                raise ConfigError(f"Error: refusing symlink backup directory {b_dir}")
            if action in ("install", "sync-models"):
                catalog, _ = _collect_codex_models(items)
                if not catalog:
                    raise ConfigError(
                        "Error: NormaHub catalog contains no valid Codex /v1/responses models."
                    )
                avail = [e["slug"] for e in catalog]
                if requested_model and requested_model not in avail:
                    raise ConfigError(
                        f"Error: requested Codex model '{requested_model}' is not available."
                    )
            target = resolve_target(x_cfg, allowed_roots=roots)
            if action != "restore" and os.path.lexists(target) and target.exists():
                validate_toml(read_text_safe(target, str(x_cfg)))
        elif tool == "opencode":
            o_dir, o_cfg, b_dir = _opencode_paths()
            roots = _allowed_roots(o_dir)
            if b_dir.is_symlink():
                raise ConfigError(f"Error: refusing symlink backup directory {b_dir}")
            if action in ("install", "sync-models"):
                oai, ant, _, _ = _collect_opencode_models(items)
                if not oai and not ant:
                    raise ConfigError("Error: NormaHub catalog contains no valid OpenCode models.")
                if requested_model and (
                    requested_model not in oai
                    and requested_model not in ant
                    and requested_model not in {f"normahub/{m}" for m in oai}
                    and requested_model not in {f"normahub-anthropic/{m}" for m in ant}
                ):
                    raise ConfigError(
                        f"Error: requested OpenCode model '{requested_model}' is not available."
                    )
            if action != "restore":
                load_json_object(o_cfg, allow_jsonc=True, allowed_roots=roots)
        elif tool == "continue":
            c_dir, c_cfg, b_dir = _continue_paths()
            roots = _allowed_roots(c_dir)
            if b_dir.is_symlink():
                raise ConfigError(f"Error: refusing symlink backup directory {b_dir}")
            if action in ("install", "sync-models"):
                chat_items = _collect_openai_chat_items(items)
                if not chat_items:
                    raise ConfigError("Error: NormaHub catalog contains no valid Continue models.")
                _pick_openai_primary_and_fast(chat_items, requested_model, "Continue")
            target = resolve_target(c_cfg, allowed_roots=roots)
            if action != "restore" and os.path.lexists(target) and target.exists():
                read_text_safe(target, str(c_cfg))
        elif tool in ("roo", "cline", "cursor"):
            p_dir, b_dir = _profiles_paths()
            roots = _allowed_roots(p_dir)
            if b_dir.is_symlink():
                raise ConfigError(f"Error: refusing symlink backup directory {b_dir}")
            if action in ("install", "sync-models"):
                chat_items = _collect_openai_chat_items(items)
                if not chat_items:
                    raise ConfigError(f"Error: NormaHub catalog contains no valid {tool} models.")
                _pick_openai_primary_and_fast(chat_items, requested_model, tool)
            filename = {
                "roo": "roo-code-settings.json",
                "cline": "cline-openai-compatible.json",
                "cursor": "cursor-normahub.json",
            }[tool]
            if action != "restore":
                load_json_object(p_dir / filename, allowed_roots=roots)
            if tool == "cline" and action != "restore":
                gs_path = _cline_global_state_path()
                if gs_path is not None:
                    gs_roots = roots + (Path(os.path.realpath(gs_path.parent.parent)),)
                    if os.path.lexists(gs_path):
                        load_json_object(gs_path, allowed_roots=gs_roots)
        else:
            raise ConfigError(f"Error: unknown tool '{tool}'")

    if action == "restore":
        has_any = False
        for tool in tools:
            if tool == "claude":
                c_dir, s_file, _, c_json, b_dir = _claude_paths()
                roots = _allowed_roots(c_dir)
                resolve_target(s_file, allowed_roots=roots)
                resolve_target(c_json, allowed_roots=roots)
                if _restore_candidates(b_dir, "settings.json") or _restore_candidates(b_dir, "claude.json"):
                    has_any = True
            elif tool == "codex":
                x_dir, x_cfg, _, b_dir = _codex_paths()
                resolve_target(x_cfg, allowed_roots=_allowed_roots(x_dir))
                if _restore_candidates(b_dir, "config.toml"):
                    has_any = True
            elif tool == "opencode":
                o_dir, o_cfg, b_dir = _opencode_paths()
                resolve_target(o_cfg, allowed_roots=_allowed_roots(o_dir))
                if _restore_candidates(b_dir, "opencode.json") or _restore_candidates(b_dir, "opencode.jsonc"):
                    has_any = True
            elif tool == "continue":
                c_dir, c_cfg, b_dir = _continue_paths()
                resolve_target(c_cfg, allowed_roots=_allowed_roots(c_dir))
                if _restore_candidates(b_dir, "config.yaml"):
                    has_any = True
            elif tool == "roo":
                p_dir, b_dir = _profiles_paths()
                resolve_target(p_dir / "roo-code-settings.json", allowed_roots=_allowed_roots(p_dir))
                if _restore_candidates(b_dir, "roo-code-settings.json"):
                    has_any = True
            elif tool == "cline":
                p_dir, b_dir = _profiles_paths()
                resolve_target(p_dir / "cline-openai-compatible.json", allowed_roots=_allowed_roots(p_dir))
                if _restore_candidates(b_dir, "cline-openai-compatible.json") or _restore_candidates(
                    b_dir, "cline-globalState.json"
                ):
                    has_any = True
            elif tool == "cursor":
                p_dir, b_dir = _profiles_paths()
                resolve_target(p_dir / "cursor-normahub.json", allowed_roots=_allowed_roots(p_dir))
                if _restore_candidates(b_dir, "cursor-normahub.json"):
                    has_any = True
        if len(tools) > 1 and not has_any:
            raise ConfigError("Error: no pre-install backups found for selected tools.")


def main() -> int:
    action = os.environ.get("NH_ACTION", "install").strip()
    tool_arg = os.environ.get("NH_TOOL", "all").strip()
    requested_model = os.environ.get("NH_MODEL", "").strip()
    inline_key = os.environ.get("NH_INLINE_KEY", "0").strip() == "1"
    catalog_path = os.environ.get("NH_CATALOG_FILE", "").strip()

    api_key = read_key_from_env()
    items: list[dict[str, Any]] = []
    if action in ("install", "sync-models"):
        items = load_catalog_items(catalog_path)

    tools = expand_tools(tool_arg)
    multi = len(tools) > 1
    _preflight_tools(tools, action, api_key, items, requested_model)
    summary_rows: list[tuple[str, str, str, str]] = []
    restored_any = False

    def _run_one(t: str) -> bool:
        if t == "claude":
            c_dir, s_file, _, _, _ = _claude_paths()
            res = configure_claude(action, api_key, items, requested_model, allow_missing_backup=multi)
            if action in ("install", "sync-models"):
                summary_rows.append(("claude", "configured", "messages API", str(s_file)))
            elif action == "uninstall":
                summary_rows.append(("claude", "removed", "NormaHub keys", str(s_file)))
            elif res:
                summary_rows.append(("claude", "restored", "backup", str(s_file)))
            return res
        if t == "codex":
            _, x_cfg, _, _ = _codex_paths()
            res = configure_codex(
                action, api_key, items, requested_model, inline_key, allow_missing_backup=multi
            )
            if action in ("install", "sync-models"):
                summary_rows.append(("codex", "configured", "responses API", str(x_cfg)))
            elif action == "uninstall":
                summary_rows.append(("codex", "removed", "NormaHub block", str(x_cfg)))
            elif res:
                summary_rows.append(("codex", "restored", "backup", str(x_cfg)))
            return res
        if t == "opencode":
            _, o_cfg, _ = _opencode_paths()
            res = configure_opencode(
                action, api_key, items, requested_model, inline_key, allow_missing_backup=multi
            )
            if action in ("install", "sync-models"):
                summary_rows.append(("opencode", "configured", "dual provider", str(o_cfg)))
            elif action == "uninstall":
                summary_rows.append(("opencode", "removed", "NormaHub providers", str(o_cfg)))
            elif res:
                summary_rows.append(("opencode", "restored", "backup", str(o_cfg)))
            return res
        if t == "continue":
            return configure_continue(
                action,
                api_key,
                items,
                requested_model,
                inline_key,
                allow_missing_backup=multi,
                summary_rows=summary_rows,
            )
        if t == "roo":
            return configure_roo(
                action,
                api_key,
                items,
                requested_model,
                inline_key,
                allow_missing_backup=multi,
                summary_rows=summary_rows,
            )
        if t == "cline":
            return configure_cline(
                action,
                api_key,
                items,
                requested_model,
                inline_key,
                allow_missing_backup=multi,
                summary_rows=summary_rows,
            )
        if t == "cursor":
            return configure_cursor(
                action,
                items,
                requested_model,
                allow_missing_backup=multi,
                summary_rows=summary_rows,
            )
        raise ConfigError(f"Error: unknown tool '{t}'")

    for tool in tools:
        did = _run_one(tool)
        restored_any = restored_any or did
    if action == "restore" and not restored_any:
        raise ConfigError("Error: no backups found to restore.")
    _render_setup_summary(action, summary_rows, tools, ANTHROPIC_BASE_URL)
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except ConfigError as err:
        eprint(str(err))
        raise SystemExit(1)
__NORMAHUB_CONFIGURE_PY_EOF__

  if [ "$ACTION" = "install" ] || [ "$ACTION" = "sync-models" ]; then
    printf 'Docs: %s | Restart your AI tool(s) to apply changes.\n' "$DOCS_URL"
  fi
}

main "$@"
