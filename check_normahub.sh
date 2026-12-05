#!/usr/bin/env sh
# GENERATED FILE — edit src/unix/doctor.sh, then run python3 scripts/build.py.
# NormaHub Network Connectivity, Gateway Health & Local Config Diagnostic Tool.
# Read-only: modifies no files and never exposes secrets in argv or logs.

TMP_BODY=""

trap '[ -z "$TMP_BODY" ] || rm -f "$TMP_BODY"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

main() {
  set -eu
  umask 077

  GATEWAY_HOST="api.normahub.cc"
  BASE_URL="https://api.normahub.cc/v1"
  HEALTH_URL="https://api.normahub.cc/health"
  PUBLIC_CATALOG_URL="https://api.normahub.cc/api/v1/public/models"
  DOCS_URL="https://normahub.cc/docs"
  DASHBOARD_URL="https://normahub.cc/dashboard"

  API_KEY="${NORMAHUB_API_KEY:-}"
  KEY_FROM_ARG=0
  KEY_FROM_STDIN=0
  JSON_OUT=0
  NO_COLOR_OPT=0

  usage() {
    printf '%s\n' \
      "Usage: doctor.sh [--help] [--json] [--no-color] [--api-key-stdin] [API_KEY]" \
      "" \
      "Checks DNS, proxy/TLS, gateway /health, public catalog, optional key auth," \
      "and local AI tool configs (Claude Code, Codex CLI, OpenCode). Read-only." \
      "" \
      "  --api-key-stdin  read API key safely from stdin instead of NORMAHUB_API_KEY." \
      "  --json           emit redacted JSON summary to stdout." \
      "  --no-color       disable ANSI colors." \
      "  --help, -h       print this help and exit." \
      "" \
      "Docs: ${DOCS_URL}"
  }

  while [ $# -gt 0 ]; do
    case $1 in
      --help|-h)
        usage
        exit 0
        ;;
      --json)
        JSON_OUT=1
        NO_COLOR_OPT=1
        ;;
      --no-color)
        NO_COLOR_OPT=1
        ;;
      --api-key-stdin)
        KEY_FROM_STDIN=1
        ;;
      -*)
        printf 'Error: unknown option: %s\n' "$1" >&2
        usage >&2
        exit 2
        ;;
      *)
        if [ "$KEY_FROM_ARG" -eq 1 ] || [ "$KEY_FROM_STDIN" -eq 1 ]; then
          printf '%s\n' "Error: the API key was already provided on CLI/stdin." >&2
          exit 2
        fi
        API_KEY=$1
        KEY_FROM_ARG=1
        ;;
    esac
    shift
  done

  if [ "$KEY_FROM_STDIN" -eq 1 ]; then
    if ! IFS= read -r API_KEY; then
      printf '%s\n' "Error: could not read API key from stdin." >&2
      exit 2
    fi
    API_KEY=$(printf '%s' "$API_KEY" | tr -d '\r')
  fi

  USE_COLOR=1
  if [ "$NO_COLOR_OPT" -eq 1 ] || [ -n "${NO_COLOR:-}" ] || [ "${TERM:-}" = "dumb" ] || [ ! -t 1 ]; then
    USE_COLOR=0
  fi

  if [ "$USE_COLOR" -eq 1 ]; then
    C_GREEN=$(printf '\033[1;32m')
    C_RED=$(printf '\033[1;31m')
    C_YELLOW=$(printf '\033[1;33m')
    C_CYAN=$(printf '\033[1;36m')
    C_BOLD=$(printf '\033[1m')
    C_RESET=$(printf '\033[0m')
  else
    C_GREEN=""
    C_RED=""
    C_YELLOW=""
    C_CYAN=""
    C_BOLD=""
    C_RESET=""
  fi

  log_line() {
    if [ "$JSON_OUT" -eq 0 ]; then
      printf '%s\n' "$1"
    fi
  }

  log_inline() {
    if [ "$JSON_OUT" -eq 0 ]; then
      printf '%s' "$1"
    fi
  }

  if ! command -v curl >/dev/null 2>&1; then
    printf '%s[FAIL] Error: curl is required to run diagnostics.%s\n' "$C_RED" "$C_RESET" >&2
    exit 1
  fi

  if [ -n "$API_KEY" ]; then
    _nh_bad_bytes=$(printf '%s' "$API_KEY" | LC_ALL=C tr -d '\041-\176' | wc -c)
    if [ "$_nh_bad_bytes" -ne 0 ]; then
      printf '%s[FAIL] Error: API key contains whitespace or non-printable control characters.%s\n' \
        "$C_RED" "$C_RESET" >&2
      exit 2
    fi
    if [ "$KEY_FROM_ARG" -eq 1 ]; then
      printf '%s[WARN] The key was passed as an argument, so it is visible in ps and shell history. Prefer NORMAHUB_API_KEY or --api-key-stdin.%s\n' \
        "$C_YELLOW" "$C_RESET" >&2
    fi
  fi

  escape_curl_config() {
    printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'
  }

  _nh_tmp_dir=${TMPDIR:-/tmp}
  _nh_tmp_dir=${_nh_tmp_dir%/}
  TMP_BODY=$(mktemp "$_nh_tmp_dir/normahub-doc.XXXXXX")

  log_line "${C_CYAN}====================================================================${C_RESET}"
  log_line "${C_BOLD}NormaHub Network, API Gateway & Local Config Diagnostics${C_RESET}"
  log_line "Host: ${GATEWAY_HOST} | Gateway: ${BASE_URL} | Docs: ${DOCS_URL}"
  log_line "${C_CYAN}====================================================================${C_RESET}"

  ERRORS=0
  WARNINGS=0

  # Step 1: Proxy inspection & DNS Resolution
  PROXY_INFO=""
  [ -n "${HTTPS_PROXY:-}" ] && PROXY_INFO="${PROXY_INFO}${PROXY_INFO:+, }HTTPS_PROXY"
  [ -n "${https_proxy:-}" ] && PROXY_INFO="${PROXY_INFO}${PROXY_INFO:+, }https_proxy"
  [ -n "${HTTP_PROXY:-}" ] && PROXY_INFO="${PROXY_INFO}${PROXY_INFO:+, }HTTP_PROXY"
  [ -n "${http_proxy:-}" ] && PROXY_INFO="${PROXY_INFO}${PROXY_INFO:+, }http_proxy"
  [ -n "${ALL_PROXY:-}" ] && PROXY_INFO="${PROXY_INFO}${PROXY_INFO:+, }ALL_PROXY"
  [ -n "${all_proxy:-}" ] && PROXY_INFO="${PROXY_INFO}${PROXY_INFO:+, }all_proxy"

  log_inline "${C_BOLD}[1/5] DNS & Proxy (${GATEWAY_HOST})... ${C_RESET}"
  RESOLVED_IP=""
  if command -v getent >/dev/null 2>&1; then
    RESOLVED_IP=$(getent ahostsv4 "$GATEWAY_HOST" 2>/dev/null | awk 'NR==1 {print $1}' || true)
    if [ -z "$RESOLVED_IP" ]; then
      RESOLVED_IP=$(getent hosts "$GATEWAY_HOST" 2>/dev/null | awk 'NR==1 {print $1}' || true)
    fi
  fi
  if [ -z "$RESOLVED_IP" ] && command -v dig >/dev/null 2>&1; then
    RESOLVED_IP=$(dig +short "$GATEWAY_HOST" A 2>/dev/null | awk 'NR==1 {print $1}' || true)
  fi
  if [ -z "$RESOLVED_IP" ] && command -v dscacheutil >/dev/null 2>&1; then
    RESOLVED_IP=$(dscacheutil -q host -a name "$GATEWAY_HOST" 2>/dev/null | awk '/ip_address:/ {print $2; exit}' || true)
  fi

  if [ -n "$RESOLVED_IP" ]; then
    if [ -n "$PROXY_INFO" ]; then
      log_line "${C_GREEN}[OK]${C_RESET} Resolved to ${RESOLVED_IP} (proxy env set: ${PROXY_INFO})"
    else
      log_line "${C_GREEN}[OK]${C_RESET} Resolved to ${RESOLVED_IP}"
    fi
  else
    log_line "${C_YELLOW}[WARN]${C_RESET} OS DNS helpers unavailable; checking via curl"
  fi

  # Step 2: TCP / TLS / Health probe
  log_inline "${C_BOLD}[2/5] TLS Handshake & /health... ${C_RESET}"
  CURL_RC=0
  TIMING=$(curl -s -o "$TMP_BODY" \
    -w '%{remote_ip}|%{time_namelookup}|%{time_connect}|%{time_appconnect}|%{time_total}|%{ssl_verify_result}|%{http_code}' \
    --connect-timeout 8 --max-time 12 --proto '=https' --proto-redir '=https' \
    "$HEALTH_URL") || CURL_RC=$?

  HEALTH_HTTP="000"
  HEALTH_IP=""
  SSL_VERIFY="-1"
  TIMING_SUMMARY=""
  if [ "$CURL_RC" -ne 0 ] || [ -z "$TIMING" ]; then
    _nh_reason="curl exit ${CURL_RC}"
    case $CURL_RC in
      6) _nh_reason="DNS resolution failed (curl exit 6)" ;;
      7) _nh_reason="TCP connection refused/unreachable (curl exit 7)" ;;
      28) _nh_reason="connection or TLS timeout (curl exit 28)" ;;
      35) _nh_reason="TLS/SSL handshake failure or DPI interference (curl exit 35)" ;;
      60) _nh_reason="TLS certificate verification failed (curl exit 60)" ;;
    esac
    log_line "${C_RED}[FAIL]${C_RESET} ${_nh_reason}"
    ERRORS=$((ERRORS + 1))
  else
    HEALTH_IP=$(printf '%s' "$TIMING" | cut -d'|' -f1)
    DNS_T=$(printf '%s' "$TIMING" | cut -d'|' -f2)
    TCP_T=$(printf '%s' "$TIMING" | cut -d'|' -f3)
    TLS_T=$(printf '%s' "$TIMING" | cut -d'|' -f4)
    TOTAL_T=$(printf '%s' "$TIMING" | cut -d'|' -f5)
    SSL_VERIFY=$(printf '%s' "$TIMING" | cut -d'|' -f6)
    HEALTH_HTTP=$(printf '%s' "$TIMING" | cut -d'|' -f7)
    TIMING_SUMMARY="DNS=${DNS_T}s TCP=${TCP_T}s TLS=${TLS_T}s Total=${TOTAL_T}s"

    if [ "$HEALTH_HTTP" = "200" ] && [ "$SSL_VERIFY" = "0" ]; then
      log_line "${C_GREEN}[OK]${C_RESET} HTTP 200 (${TIMING_SUMMARY})"
    elif [ "$HEALTH_HTTP" = "200" ]; then
      log_line "${C_RED}[FAIL]${C_RESET} TLS verify failed (ssl_verify_result=${SSL_VERIFY}, ${TIMING_SUMMARY})"
      ERRORS=$((ERRORS + 1))
    else
      log_line "${C_RED}[FAIL]${C_RESET} /health returned HTTP ${HEALTH_HTTP} (${TIMING_SUMMARY})"
      ERRORS=$((ERRORS + 1))
    fi
  fi

  # Step 3: Public Catalog Reachability & JSON check
  log_inline "${C_BOLD}[3/5] Public Model Catalog... ${C_RESET}"
  CAT_HTTP=$(curl -s -o "$TMP_BODY" -w '%{http_code}' \
    --connect-timeout 8 --max-time 12 --proto '=https' --proto-redir '=https' \
    "$PUBLIC_CATALOG_URL") || CAT_HTTP="000"

  if [ "$CAT_HTTP" = "200" ]; then
    if command -v python3 >/dev/null 2>&1; then
      CAT_COUNT=$(python3 - "$TMP_BODY" <<'PY' 2>/dev/null || echo "INVALID"
import json, sys
try:
    with open(sys.argv[1], encoding="utf-8") as handle:
        data = json.load(handle)
    models = data.get("models") if isinstance(data, dict) else None
    if isinstance(models, list) and models:
        print(len(models))
    else:
        print("EMPTY")
except Exception:
    print("INVALID")
PY
)
      case $CAT_COUNT in
        INVALID|EMPTY)
          log_line "${C_RED}[FAIL]${C_RESET} /api/v1/public/models returned HTTP 200 but ${CAT_COUNT} payload (captive portal/proxy?)"
          ERRORS=$((ERRORS + 1))
          ;;
        *)
          log_line "${C_GREEN}[OK]${C_RESET} HTTP 200 (${CAT_COUNT} models in live catalog)"
          ;;
      esac
    else
      log_line "${C_GREEN}[OK]${C_RESET} HTTP 200"
    fi
  else
    log_line "${C_RED}[FAIL]${C_RESET} Catalog unreachable (HTTP ${CAT_HTTP})"
    ERRORS=$((ERRORS + 1))
  fi

  # Step 4: API Key Authentication
  log_inline "${C_BOLD}[4/5] API Key Authentication... ${C_RESET}"
  AUTH_STATUS="skipped"
  AUTH_HTTP="000"
  if [ -n "$API_KEY" ]; then
    AUTH_CURL_RC=0
    AUTH_HTTP=$(
      curl -s -o "$TMP_BODY" -w '%{http_code}' --connect-timeout 8 --max-time 12 \
        --proto '=https' --proto-redir '=https' --config - \
        "${BASE_URL}/models" <<EOF
header = "Authorization: Bearer $(escape_curl_config "$API_KEY")"
EOF
    ) || AUTH_CURL_RC=$?
    if [ "$AUTH_CURL_RC" -ne 0 ] || [ -z "$AUTH_HTTP" ]; then
      AUTH_HTTP="000"
    fi
    case $AUTH_HTTP in
      200)
        AUTH_STATUS="valid"
        log_line "${C_GREEN}[OK]${C_RESET} API Key is valid and authorized (HTTP 200)"
        ;;
      401)
        AUTH_STATUS="invalid_api_key"
        log_line "${C_RED}[FAIL]${C_RESET} Invalid API Key (HTTP 401 Unauthorized)"
        ERRORS=$((ERRORS + 1))
        ;;
      402)
        AUTH_STATUS="insufficient_balance"
        log_line "${C_RED}[FAIL]${C_RESET} Balance or key spend limit depleted (HTTP 402). Top up: ${DASHBOARD_URL}"
        ERRORS=$((ERRORS + 1))
        ;;
      403)
        AUTH_STATUS="forbidden"
        log_line "${C_RED}[FAIL]${C_RESET} Forbidden for this API key (HTTP 403)"
        ERRORS=$((ERRORS + 1))
        ;;
      429)
        AUTH_STATUS="rate_or_budget_limit"
        log_line "${C_RED}[FAIL]${C_RESET} Rate limit or budget_exceeded (HTTP 429). Check ${DASHBOARD_URL}"
        ERRORS=$((ERRORS + 1))
        ;;
      000)
        AUTH_STATUS="network_error"
        log_line "${C_RED}[FAIL]${C_RESET} No response from ${BASE_URL}/models while verifying key"
        ERRORS=$((ERRORS + 1))
        ;;
      *)
        AUTH_STATUS="http_${AUTH_HTTP}"
        log_line "${C_RED}[FAIL]${C_RESET} Unexpected gateway response HTTP ${AUTH_HTTP}"
        ERRORS=$((ERRORS + 1))
        ;;
    esac
  else
    log_line "${C_CYAN}[SKIP]${C_RESET} No API key provided (set NORMAHUB_API_KEY to verify)"
  fi

  # Step 5: Local tool configuration audit (read-only)
  log_line "${C_BOLD}[5/5] Local Tool Configuration Audit... ${C_RESET}"
  AUDIT_REPORT=""
  if command -v python3 >/dev/null 2>&1; then
    AUDIT_REPORT=$(python3 - <<'PY' 2>/dev/null || printf 'WARN\tPython local audit failed\n'
import json
import os
import re
import stat
from pathlib import Path

issues = []

claude_dir = Path(os.environ.get("CLAUDE_CONFIG_DIR") or (Path.home() / ".claude"))
claude_settings = claude_dir / "settings.json"
claude_json = (
    Path(os.environ["CLAUDE_CONFIG_DIR"]) / ".claude.json"
    if os.environ.get("CLAUDE_CONFIG_DIR")
    else Path.home() / ".claude.json"
)
if os.environ.get("ANTHROPIC_API_KEY"):
    issues.append(("WARN", "Environment variable ANTHROPIC_API_KEY is set and may conflict with Claude ANTHROPIC_AUTH_TOKEN"))

if claude_settings.exists():
    try:
        mode = stat.S_IMODE(claude_settings.stat().st_mode)
        if mode & 0o077:
            issues.append(("WARN", f"{claude_settings} permissions are {oct(mode)}; recommend 0o600"))
        cfg = json.loads(claude_settings.read_text(encoding="utf-8"))
        env = cfg.get("env") if isinstance(cfg, dict) else {}
        if isinstance(env, dict):
            base = str(env.get("ANTHROPIC_BASE_URL", ""))
            if base.rstrip("/").endswith("/v1") and "normahub" in base:
                issues.append(("FAIL", f"{claude_settings}: ANTHROPIC_BASE_URL must NOT include /v1 (found {base})"))
            if "ANTHROPIC_DEFAULT_FABLE_MODEL" in env:
                issues.append(("WARN", f"{claude_settings}: deprecated ANTHROPIC_DEFAULT_FABLE_MODEL found; use ANTHROPIC_DEFAULT_HAIKU_MODEL"))
            if "ANTHROPIC_API_KEY" in env:
                issues.append(("WARN", f"{claude_settings}: env.ANTHROPIC_API_KEY may conflict with ANTHROPIC_AUTH_TOKEN"))
    except Exception as exc:
        issues.append(("FAIL", f"{claude_settings}: invalid JSON ({exc})"))
    if not claude_json.exists():
        issues.append(("WARN", f"{claude_json} missing (Claude Code may prompt for Console login without hasCompletedOnboarding: true)"))
    else:
        try:
            cj = json.loads(claude_json.read_text(encoding="utf-8"))
            if not isinstance(cj, dict) or cj.get("hasCompletedOnboarding") is not True:
                issues.append(("WARN", f"{claude_json}: missing hasCompletedOnboarding: true"))
        except Exception as exc:
            issues.append(("WARN", f"{claude_json}: invalid JSON ({exc})"))

codex_dir = Path(os.environ.get("CODEX_HOME") or (Path.home() / ".codex"))
codex_cfg = codex_dir / "config.toml"
if codex_cfg.exists():
    mode = stat.S_IMODE(codex_cfg.stat().st_mode)
    text = codex_cfg.read_text(encoding="utf-8")
    if "experimental_bearer_token" in text and (mode & 0o077):
        issues.append(("WARN", f"{codex_cfg} contains inline token with mode {oct(mode)}; recommend 0o600"))
    if "model_providers.normahub" in text and "env_key" in text and not os.environ.get("NORMAHUB_API_KEY"):
        issues.append(("WARN", "Codex uses env_key='NORMAHUB_API_KEY' but NORMAHUB_API_KEY is not exported in current shell"))

oc_dir_env = os.environ.get("OPENCODE_CONFIG_DIR", "").strip()
if oc_dir_env:
    oc_dir = Path(oc_dir_env)
else:
    xdg = os.environ.get("XDG_CONFIG_HOME", "").strip()
    oc_dir = (Path(xdg) if xdg else Path.home() / ".config") / "opencode"
for name in ("opencode.json", "opencode.jsonc"):
    oc_cfg = oc_dir / name
    if oc_cfg.exists():
        raw = oc_cfg.read_text(encoding="utf-8")
        if re.search(r'"normahub-anthropic"[^}]*"baseURL"\s*:\s*"https://api\.normahub\.cc/v1"', raw, re.S):
            issues.append(("FAIL", f"{oc_cfg}: normahub-anthropic baseURL must NOT include /v1"))
        mode = stat.S_IMODE(oc_cfg.stat().st_mode)
        if '"apiKey"' in raw and "{env:" not in raw and (mode & 0o077):
            issues.append(("WARN", f"{oc_cfg} contains inline apiKey with mode {oct(mode)}; recommend 0o600"))

if not issues:
    print("OK\tNo local configuration issues detected")
else:
    for level, msg in issues:
        print(f"{level}\t{msg}")
PY
)
    set -f
    _nh_audit_ifs=$IFS
    IFS='
'
    for _nh_line in $AUDIT_REPORT; do
      _nh_lvl=$(printf '%s' "$_nh_line" | cut -f1)
      _nh_msg=$(printf '%s' "$_nh_line" | cut -f2-)
      case $_nh_lvl in
        FAIL)
          log_line "  ${C_RED}[FAIL]${C_RESET} ${_nh_msg}"
          ERRORS=$((ERRORS + 1))
          ;;
        WARN)
          log_line "  ${C_YELLOW}[WARN]${C_RESET} ${_nh_msg}"
          WARNINGS=$((WARNINGS + 1))
          ;;
        *)
          log_line "  ${C_GREEN}[OK]${C_RESET} ${_nh_msg}"
          ;;
      esac
    done
    IFS=$_nh_audit_ifs
    set +f
  else
    log_line "  ${C_YELLOW}[SKIP]${C_RESET} python3 unavailable; skipped local config audit"
  fi

  if [ "$JSON_OUT" -eq 1 ]; then
    python3 - \
      "$GATEWAY_HOST" "${RESOLVED_IP:-$HEALTH_IP}" "$PROXY_INFO" \
      "$HEALTH_HTTP" "$SSL_VERIFY" "$CAT_HTTP" "$AUTH_STATUS" "$AUTH_HTTP" \
      "$ERRORS" "$WARNINGS" "$AUDIT_REPORT" <<'PY'
import json, sys

audit = []
for row in sys.argv[11].splitlines():
    if "\t" in row:
        lvl, msg = row.split("\t", 1)
        audit.append({"level": lvl, "message": msg})

payload = {
    "host": sys.argv[1],
    "resolved_ip": sys.argv[2] or None,
    "proxy_vars": [p.strip() for p in sys.argv[3].split(",") if p.strip()],
    "health_http": int(sys.argv[4]) if sys.argv[4].isdigit() else 0,
    "ssl_verify_result": int(sys.argv[5]) if sys.argv[5].lstrip("-").isdigit() else -1,
    "catalog_http": int(sys.argv[6]) if sys.argv[6].isdigit() else 0,
    "auth_status": sys.argv[7],
    "auth_http": int(sys.argv[8]) if sys.argv[8].isdigit() else 0,
    "errors": int(sys.argv[9]),
    "warnings": int(sys.argv[10]),
    "local_audit": audit,
}
print(json.dumps(payload, indent=2))
PY
  else
    log_line ""
    log_line "${C_CYAN}--------------------------------------------------------------------${C_RESET}"
    if [ "$ERRORS" -eq 0 ]; then
      log_line "${C_GREEN}Diagnostics PASSED (${WARNINGS} warning(s)). Connection to NormaHub is healthy.${C_RESET}"
      log_line "Docs: ${DOCS_URL} | Dashboard: ${DASHBOARD_URL}"
    else
      log_line "${C_RED}Diagnostics FAILED with ${ERRORS} error(s) and ${WARNINGS} warning(s).${C_RESET}"
    fi
  fi

  if [ "$ERRORS" -eq 0 ]; then
    exit 0
  fi
  exit 1
}

main "$@"
