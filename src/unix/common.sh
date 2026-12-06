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
# __CONFIGURE_PY_PLACEHOLDER__
__NORMAHUB_CONFIGURE_PY_EOF__

  if [ "$ACTION" = "install" ] || [ "$ACTION" = "sync-models" ]; then
    printf 'Docs: %s | Restart your AI tool(s) to apply changes.\n' "$DOCS_URL"
  fi
}

main "$@"
