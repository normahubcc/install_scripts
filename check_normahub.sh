#!/usr/bin/env sh
# ==============================================================================
# NormaHub Network Connectivity & Gateway Health Diagnostic Script
# Usage: ./check_normahub.sh [OPTIONAL_API_KEY]
#
# The key is read from NORMAHUB_API_KEY by default. Passing it as an argument
# still works but exposes it to the process list and the shell history.
# It is never placed on the curl command line (sent through curl --config -).
# This script is read-only: it changes no files and needs no root.
# ==============================================================================
set -eu
umask 077

GATEWAY_HOST="api.normahub.cc"
BASE_URL="https://api.normahub.cc/v1"
API_KEY="${NORMAHUB_API_KEY:-}"
KEY_FROM_ARG=0

GREEN="\033[1;32m"
RED="\033[1;31m"
YELLOW="\033[1;33m"
CYAN="\033[1;36m"
BOLD="\033[1m"
RESET="\033[0m"

usage() {
  printf '%s\n' \
    "Usage: check_normahub.sh [--help] [API_KEY]" \
    "" \
    "Checks DNS, TCP/TLS latency and API gateway health for NormaHub." \
    "Read-only: writes no files and needs no root." \
    "" \
    "  API_KEY     optional key to verify authentication and balance." \
    "              Prefer the NORMAHUB_API_KEY environment variable: a key" \
    "              passed on the command line is visible in 'ps' output and" \
    "              in the shell history." \
    "  --help      print this help."
}

while [ $# -gt 0 ]; do
  case $1 in
    --help|-h) usage; exit 0 ;;
    -*)
      printf 'Error: unknown option: %s\n' "$1" >&2
      usage >&2
      exit 2
      ;;
    *)
      if [ -n "$API_KEY" ]; then
        printf '%s\n' "Error: the API key was already provided." >&2
        exit 2
      fi
      API_KEY=$1
      KEY_FROM_ARG=1
      ;;
  esac
  shift
done

# Check required commands
if ! command -v curl >/dev/null 2>&1; then
  printf '%b\n' "${RED}[✘] Error: 'curl' is required to run diagnostics.${RESET}" >&2
  exit 1
fi

if [ -n "$API_KEY" ]; then
  # A newline or other control character inside a header value could inject
  # additional request headers, so such keys are rejected.
  if [ -n "$(printf '%s' "$API_KEY" | tr -d '[:print:]')" ]; then
    printf '%b\n' "${RED}[✘] Error: API key contains non-printable characters.${RESET}" >&2
    exit 2
  fi
  if [ "$KEY_FROM_ARG" -eq 1 ]; then
    printf '%b\n' "${YELLOW}[WARN] The key was passed as an argument, so it is visible in the process list and shell history. Prefer NORMAHUB_API_KEY.${RESET}" >&2
  fi
fi

escape_config() {
  printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'
}

# The Authorization header is fed to curl on stdin so the secret never appears
# in its argument vector.
auth_request() {
  curl -s -w '\n%{http_code}' --max-time 10 --proto '=https' --config - \
    "${BASE_URL}/models" <<EOF
header = "Authorization: Bearer $(escape_config "$API_KEY")"
EOF
}

printf '%b\n' "${CYAN}====================================================================${RESET}"
printf '%b\n' "${BOLD}NormaHub Network & API Gateway Diagnostic Tool${RESET}"
printf '%b\n' "Host: ${GATEWAY_HOST} | Gateway: ${BASE_URL}"
printf '%b\n' "${CYAN}====================================================================${RESET}\n"

ERRORS=0

# Step 1: DNS Resolution
printf '%b' "${BOLD}[1/4] DNS Resolution (${GATEWAY_HOST})... ${RESET}"
if command -v getent >/dev/null 2>&1; then
  RESOLVED_IP=$(getent hosts "$GATEWAY_HOST" 2>/dev/null | awk '{print $1}' | head -n 1 || true)
elif command -v nslookup >/dev/null 2>&1; then
  RESOLVED_IP=$(nslookup "$GATEWAY_HOST" 2>/dev/null | awk '/^Address: / { print $2 }' | head -n 1 || true)
else
  RESOLVED_IP=""
fi

if [ -n "$RESOLVED_IP" ]; then
  printf '%b\n' "${GREEN}[OK] Resolved to ${RESOLVED_IP}${RESET}"
else
  printf '%b\n' "${YELLOW}[WARN] Could not inspect IP via getent/nslookup, testing via curl...${RESET}"
fi

# Step 2: TCP Connection & TLS Handshake Latency
printf '%b' "${BOLD}[2/4] TLS Handshake & Latency... ${RESET}"
CURL_RC=0
TIMING=$(curl -s -o /dev/null -w "%{time_namelookup}|%{time_connect}|%{time_appconnect}|%{time_total}|%{http_code}" --max-time 10 --proto '=https' "${BASE_URL}/models") || CURL_RC=$?

if [ "$CURL_RC" -ne 0 ] || [ -z "$TIMING" ]; then
  printf '%b\n' "${RED}[FAIL] Could not connect to ${BASE_URL} (curl exit ${CURL_RC})${RESET}"
  ERRORS=$((ERRORS + 1))
else
  DNS_T=$(printf '%s' "$TIMING" | cut -d'|' -f1)
  TCP_T=$(printf '%s' "$TIMING" | cut -d'|' -f2)
  TLS_T=$(printf '%s' "$TIMING" | cut -d'|' -f3)
  TOTAL_T=$(printf '%s' "$TIMING" | cut -d'|' -f4)
  HTTP_C=$(printf '%s' "$TIMING" | cut -d'|' -f5)

  # curl writes the timing template even when the transfer failed (HTTP 000).
  if [ "$HTTP_C" = "000" ]; then
    printf '%b\n' "${RED}[FAIL] No HTTP response from ${BASE_URL} (DNS: ${DNS_T}s | TCP: ${TCP_T}s | TLS: ${TLS_T}s)${RESET}"
    ERRORS=$((ERRORS + 1))
  else
    printf '%b\n' "${GREEN}[OK]${RESET} DNS: ${DNS_T}s | TCP: ${TCP_T}s | TLS: ${TLS_T}s | Total: ${TOTAL_T}s (HTTP ${HTTP_C})"
  fi
fi

# Step 3: API Gateway HTTP Responsiveness
printf '%b' "${BOLD}[3/4] API Gateway HTTP Responsiveness... ${RESET}"
GATEWAY_STATUS=$(curl -s -o /dev/null -w "%{http_code}" --max-time 10 --proto '=https' "${BASE_URL}/models") || GATEWAY_STATUS=000

if [ "$GATEWAY_STATUS" = "200" ] || [ "$GATEWAY_STATUS" = "401" ]; then
  printf '%b\n' "${GREEN}[OK] API Gateway online and serving requests (HTTP ${GATEWAY_STATUS})${RESET}"
else
  printf '%b\n' "${RED}[FAIL] Gateway returned unexpected status HTTP ${GATEWAY_STATUS}${RESET}"
  ERRORS=$((ERRORS + 1))
fi

# Step 4: API Key & Account Check (if provided)
printf '%b' "${BOLD}[4/4] Account & Authorization Authentication... ${RESET}"
if [ -n "$API_KEY" ]; then
  AUTH_RESP=$(auth_request || printf '\n000')
  AUTH_HTTP=$(printf '%s' "$AUTH_RESP" | tail -n 1)

  if [ "$AUTH_HTTP" = "200" ]; then
    printf '%b\n' "${GREEN}[OK] API Key is valid and authorized (HTTP 200)${RESET}"
  elif [ "$AUTH_HTTP" = "401" ]; then
    printf '%b\n' "${RED}[FAIL] Invalid API Key (HTTP 401 Unauthorized)${RESET}"
    ERRORS=$((ERRORS + 1))
  elif [ "$AUTH_HTTP" = "402" ]; then
    printf '%b\n' "${YELLOW}[WARN] Balance depleted (HTTP 402 Payment Required). Please top up on https://normahub.cc${RESET}"
  elif [ "$AUTH_HTTP" = "000" ]; then
    printf '%b\n' "${RED}[FAIL] No response from ${BASE_URL} while checking the API key${RESET}"
    ERRORS=$((ERRORS + 1))
  else
    printf '%b\n' "${YELLOW}[INFO] Gateway response HTTP ${AUTH_HTTP}${RESET}"
  fi
else
  printf '%b\n' "${CYAN}[SKIP] No API key provided. Set NORMAHUB_API_KEY to verify balance.${RESET}"
fi

# Final Summary
printf '\n%b\n' "${CYAN}--------------------------------------------------------------------${RESET}"
if [ "$ERRORS" -eq 0 ]; then
  printf '%b\n' "${GREEN}✔ All network diagnostics PASSED! Connection to NormaHub is optimal.${RESET}"
  printf '%b\n' "${BOLD}Platform dashboard:${RESET} https://normahub.cc/dashboard"
  exit 0
else
  printf '%b\n' "${RED}✘ Diagnostic finished with ${ERRORS} issue(s). Check network settings or VPN interference.${RESET}"
  exit 1
fi
