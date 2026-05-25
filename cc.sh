#!/usr/bin/env bash
# yyc.lat / Claude Code one-line installer
#
# What this does (read it before running — `curl | bash` is a trust handoff):
#   1. Detects your OS / shell (macOS, Linux, Windows Git Bash / WSL).
#   2. Installs Claude Code via the official Anthropic native installer,
#      falling back to npm if the native path is unavailable.
#   3. Writes ANTHROPIC_BASE_URL=https://yyc.lat and your YYC API key into
#      ~/.claude/settings.json — your shell rc files are NOT touched
#      unless you pass --export-rc.
#   4. Sets `hasCompletedOnboarding: true` in ~/.claude.json so Claude
#      Code skips the Anthropic OAuth flow (which would fail anyway when
#      pointed at a third-party endpoint).
#
# Usage:
#   curl -fsSL https://yyc.lat/sh/cc.sh | bash
#   curl -fsSL https://yyc.lat/sh/cc.sh | bash -s -- --api-key=sk-yyc-...
#   bash cc.sh --uninstall
#
# Source: https://github.com/danhiu/yyc-cc-installer (mirrored at yyc.lat/sh/cc.sh)
# Verify: sha256sum cc.sh and compare with yyc.lat/sh/cc.sh.sha256
#
set -euo pipefail

SCRIPT_VERSION="0.1.0"
DEFAULT_BASE_URL="https://yyc.lat"
SETTINGS_DIR="${HOME}/.claude"
SETTINGS_FILE="${SETTINGS_DIR}/settings.json"
ONBOARDING_FILE="${HOME}/.claude.json"

# ───────────────────────────── tty + colour ─────────────────────────────
if [[ -t 1 ]]; then
  C_RESET=$'\033[0m'; C_DIM=$'\033[2m'; C_BOLD=$'\033[1m'
  C_BLUE=$'\033[34m'; C_GREEN=$'\033[32m'; C_YELLOW=$'\033[33m'; C_RED=$'\033[31m'
else
  C_RESET=""; C_DIM=""; C_BOLD=""; C_BLUE=""; C_GREEN=""; C_YELLOW=""; C_RED=""
fi
log()  { printf '%s\n' "$*"; }
info() { printf '%s%s%s\n' "$C_BLUE" "→ $*" "$C_RESET"; }
ok()   { printf '%s%s%s\n' "$C_GREEN" "✓ $*" "$C_RESET"; }
warn() { printf '%s%s%s\n' "$C_YELLOW" "! $*" "$C_RESET" >&2; }
die()  { printf '%s%s%s\n' "$C_RED" "✗ $*" "$C_RESET" >&2; exit 1; }

# ───────────────────────────── arg parsing ──────────────────────────────
NONINTERACTIVE=0
EXPORT_RC=0
UNINSTALL=0
INSTALL_ONLY=0
CONFIGURE_ONLY=0
ARG_API_KEY=""
ARG_BASE_URL=""

for arg in "$@"; do
  case "$arg" in
    -y|--yes)            NONINTERACTIVE=1 ;;
    --export-rc)         EXPORT_RC=1 ;;
    --uninstall)         UNINSTALL=1 ;;
    --install-only)      INSTALL_ONLY=1 ;;
    --configure-only)    CONFIGURE_ONLY=1 ;;
    --api-key=*)         ARG_API_KEY="${arg#*=}" ;;
    --base-url=*)        ARG_BASE_URL="${arg#*=}" ;;
    --version|-v)        echo "yyc-cc-installer ${SCRIPT_VERSION}"; exit 0 ;;
    --help|-h)
      cat <<EOF
yyc.lat Claude Code installer ${SCRIPT_VERSION}

Usage: bash cc.sh [options]

  --api-key=KEY        Use this YYC API key (skip the prompt). Heads up:
                       this lands in your shell history — prefer the
                       interactive prompt for sensitive keys.
  --base-url=URL       Override base URL (default ${DEFAULT_BASE_URL}).
  --export-rc          Also export ANTHROPIC_BASE_URL/AUTH_TOKEN to
                       .bashrc / .zshrc. Off by default — settings.json
                       is enough for Claude Code.
  --install-only       Install Claude Code without configuring.
  --configure-only     Configure ~/.claude/settings.json without
                       installing or upgrading the CLI.
  --uninstall          Remove yyc.lat config from ~/.claude/. Does NOT
                       uninstall Claude Code itself.
  -y, --yes            Non-interactive: never prompt; fail if a value
                       can't be inferred.
  -v, --version        Print version.
  -h, --help           This help.
EOF
      exit 0 ;;
    *) warn "unknown option: $arg" ;;
  esac
done

if [[ "${ARG_BASE_URL}" == "" ]]; then
  BASE_URL="${DEFAULT_BASE_URL}"
else
  BASE_URL="${ARG_BASE_URL}"
fi

# ──────────────────────── OS / shell detection ─────────────────────────
OS_NAME=""
OS_FLAVOR=""
case "$(uname -s 2>/dev/null || true)" in
  Darwin*)   OS_NAME="macos" ;;
  Linux*)    OS_NAME="linux"
             if [[ -r /proc/version ]] && grep -qiE "(microsoft|wsl)" /proc/version; then
               OS_FLAVOR="wsl"
             elif [[ -r /etc/os-release ]]; then
               # shellcheck disable=SC1091
               OS_FLAVOR=$(. /etc/os-release && echo "${ID:-other}")
             fi ;;
  MINGW*|MSYS*|CYGWIN*) OS_NAME="windows" ;;
  *) die "Unsupported OS. Supported: macOS, Linux (incl. WSL), Windows Git Bash." ;;
esac

# JSON tooling — prefer jq, fall back to node, then python. We need a
# real parser to merge into existing settings.json without clobbering
# the user's other Claude Code preferences.
JSON_TOOL=""
if   command -v jq      >/dev/null 2>&1; then JSON_TOOL="jq"
elif command -v node    >/dev/null 2>&1; then JSON_TOOL="node"
elif command -v python3 >/dev/null 2>&1; then JSON_TOOL="python3"
elif command -v python  >/dev/null 2>&1; then JSON_TOOL="python"
else
  warn "No JSON tool found (jq/node/python). Settings merge will use a"
  warn "naive overwrite — your other Claude Code settings, if any, will"
  warn "be preserved only if you re-run after installing one of those."
  JSON_TOOL="naive"
fi

# ──────────────────────────── uninstall ─────────────────────────────────
if [[ "${UNINSTALL}" == "1" ]]; then
  info "Removing yyc.lat config from ${SETTINGS_FILE}"
  if [[ -f "${SETTINGS_FILE}" ]]; then
    cp "${SETTINGS_FILE}" "${SETTINGS_FILE}.bak"
    case "${JSON_TOOL}" in
      jq)
        jq 'del(.env.ANTHROPIC_BASE_URL) | del(.env.ANTHROPIC_AUTH_TOKEN) | del(.env.ANTHROPIC_API_KEY)' \
          "${SETTINGS_FILE}.bak" > "${SETTINGS_FILE}" ;;
      node)
        node -e "
          const fs=require('fs');
          const f=process.argv[1];
          const j=JSON.parse(fs.readFileSync(f,'utf8'));
          if(j.env){delete j.env.ANTHROPIC_BASE_URL;delete j.env.ANTHROPIC_AUTH_TOKEN;delete j.env.ANTHROPIC_API_KEY;}
          fs.writeFileSync(f,JSON.stringify(j,null,2));
        " "${SETTINGS_FILE}" ;;
      python*)
        "${JSON_TOOL}" - "${SETTINGS_FILE}" <<'PY'
import json,sys
p=sys.argv[1]
with open(p) as f: j=json.load(f)
env=j.get("env",{})
for k in ("ANTHROPIC_BASE_URL","ANTHROPIC_AUTH_TOKEN","ANTHROPIC_API_KEY"):
    env.pop(k,None)
with open(p,"w") as f: json.dump(j,f,indent=2)
PY
        ;;
      *) warn "naive JSON tool — settings.json left as is" ;;
    esac
    ok "Cleaned ${SETTINGS_FILE} (backup at ${SETTINGS_FILE}.bak)"
  fi
  if [[ "${EXPORT_RC}" == "1" ]] || grep -q "yyc.lat cc.sh" "${HOME}/.bashrc" 2>/dev/null; then
    for rc in "${HOME}/.bashrc" "${HOME}/.zshrc" "${HOME}/.profile" "${HOME}/.bash_profile"; do
      [[ -f "$rc" ]] || continue
      if grep -q "# yyc.lat cc.sh" "$rc"; then
        cp "$rc" "$rc.bak"
        sed -i.tmp '/# yyc.lat cc.sh/,/# yyc.lat cc.sh end/d' "$rc"
        rm -f "$rc.tmp"
        ok "Cleaned ${rc} (backup at ${rc}.bak)"
      fi
    done
  fi
  log ""
  log "Claude Code itself was not removed. To uninstall it:"
  log "  npm uninstall -g @anthropic-ai/claude-code   # if installed via npm"
  log "  brew uninstall claude-code                    # if installed via brew (macOS)"
  exit 0
fi

# ──────────────────────────── install ───────────────────────────────────
install_claude_code() {
  if command -v claude >/dev/null 2>&1; then
    local ver
    ver="$(claude --version 2>/dev/null | head -n1 || echo unknown)"
    ok "Claude Code already installed (${ver})"
    return 0
  fi

  info "Installing Claude Code…"

  case "${OS_NAME}" in
    macos)
      if command -v brew >/dev/null 2>&1; then
        if brew install --cask claude-code 2>/dev/null; then
          ok "Installed via Homebrew"
          return 0
        fi
      fi
      ;;
  esac

  # Native installer (works on macOS + Linux). Anthropic publishes an
  # install script that drops a single binary into ~/.local/share/claude/
  # and symlinks ~/.local/bin/claude. No sudo, no global npm.
  if [[ "${OS_NAME}" != "windows" ]] && command -v curl >/dev/null 2>&1; then
    if curl -fsSL https://claude.ai/install.sh | bash; then
      # Pick up the new binary in this shell.
      export PATH="${HOME}/.local/bin:${PATH}"
      if command -v claude >/dev/null 2>&1; then
        ok "Installed via Anthropic native installer"
        return 0
      fi
    fi
  fi

  # Windows Git Bash: shell out to PowerShell for the official installer.
  if [[ "${OS_NAME}" == "windows" ]] && command -v powershell.exe >/dev/null 2>&1; then
    if powershell.exe -NoProfile -Command "irm https://claude.ai/install.ps1 | iex"; then
      ok "Installed via Anthropic Windows installer"
      return 0
    fi
  fi

  # Last resort: npm. Requires an existing Node.js install.
  if command -v npm >/dev/null 2>&1; then
    if npm install -g @anthropic-ai/claude-code; then
      ok "Installed via npm"
      return 0
    fi
  fi

  die "Failed to install Claude Code automatically. Install Node.js + npm and re-run, or install manually from https://claude.com/product/claude-code"
}

# ──────────────────────────── prompt for key ────────────────────────────
prompt_api_key() {
  if [[ "${ARG_API_KEY}" != "" ]]; then
    API_KEY="${ARG_API_KEY}"
    return 0
  fi
  if [[ "${NONINTERACTIVE}" == "1" ]]; then
    die "No API key provided. Pass --api-key=sk-... or run interactively."
  fi
  log ""
  log "${C_BOLD}Paste your YYC API key${C_RESET} ${C_DIM}(get one at ${BASE_URL}/keys)${C_RESET}"
  log "${C_DIM}It will be stored in ${SETTINGS_FILE}, not echoed back.${C_RESET}"
  log ""
  # Read silently so the key never lands in the terminal scrollback.
  read -rsp "API key: " API_KEY
  echo
  if [[ -z "${API_KEY}" ]]; then
    die "Empty API key — aborting."
  fi
}

# ──────────────────────────── settings.json ────────────────────────────
# Merges {env: {ANTHROPIC_BASE_URL, ANTHROPIC_AUTH_TOKEN}} into the user's
# existing ~/.claude/settings.json without clobbering anything else they
# may have configured (statusLine, permissions, hooks, etc.).
write_settings_json() {
  mkdir -p "${SETTINGS_DIR}"
  if [[ ! -f "${SETTINGS_FILE}" ]]; then
    echo "{}" > "${SETTINGS_FILE}"
  else
    cp "${SETTINGS_FILE}" "${SETTINGS_FILE}.bak"
  fi
  case "${JSON_TOOL}" in
    jq)
      local tmp
      tmp="$(mktemp)"
      jq --arg base "${BASE_URL}" --arg key "${API_KEY}" \
         '.env = (.env // {}) | .env.ANTHROPIC_BASE_URL = $base | .env.ANTHROPIC_AUTH_TOKEN = $key' \
         "${SETTINGS_FILE}" > "${tmp}"
      mv "${tmp}" "${SETTINGS_FILE}"
      ;;
    node)
      node -e "
        const fs=require('fs');
        const f=process.argv[1];
        const base=process.argv[2];
        const key=process.argv[3];
        const j=JSON.parse(fs.readFileSync(f,'utf8'));
        j.env=j.env||{};
        j.env.ANTHROPIC_BASE_URL=base;
        j.env.ANTHROPIC_AUTH_TOKEN=key;
        fs.writeFileSync(f,JSON.stringify(j,null,2));
      " "${SETTINGS_FILE}" "${BASE_URL}" "${API_KEY}"
      ;;
    python*)
      BASE_URL="${BASE_URL}" API_KEY="${API_KEY}" "${JSON_TOOL}" - "${SETTINGS_FILE}" <<'PY'
import json, os, sys
p = sys.argv[1]
with open(p) as f:
    try:
        j = json.load(f)
    except Exception:
        j = {}
env = j.get("env") or {}
env["ANTHROPIC_BASE_URL"] = os.environ["BASE_URL"]
env["ANTHROPIC_AUTH_TOKEN"] = os.environ["API_KEY"]
j["env"] = env
with open(p, "w") as f:
    json.dump(j, f, indent=2)
PY
      ;;
    naive)
      cat > "${SETTINGS_FILE}" <<JSON
{
  "env": {
    "ANTHROPIC_BASE_URL": "${BASE_URL}",
    "ANTHROPIC_AUTH_TOKEN": "${API_KEY}"
  }
}
JSON
      ;;
  esac
  chmod 600 "${SETTINGS_FILE}" 2>/dev/null || true
  ok "Wrote ${SETTINGS_FILE}"
}

# Skips the Anthropic OAuth onboarding flow that fires on first `claude`
# invocation. Without this flag, pointing Claude Code at a third-party
# endpoint just shows a loop ending in "Please log in with Claude".
write_onboarding_flag() {
  if [[ ! -f "${ONBOARDING_FILE}" ]]; then
    echo '{"hasCompletedOnboarding": true}' > "${ONBOARDING_FILE}"
    chmod 600 "${ONBOARDING_FILE}" 2>/dev/null || true
    ok "Wrote ${ONBOARDING_FILE} (skipping Anthropic OAuth)"
    return
  fi
  cp "${ONBOARDING_FILE}" "${ONBOARDING_FILE}.bak"
  case "${JSON_TOOL}" in
    jq)
      local tmp; tmp="$(mktemp)"
      jq '. + {hasCompletedOnboarding: true}' "${ONBOARDING_FILE}" > "${tmp}"
      mv "${tmp}" "${ONBOARDING_FILE}" ;;
    node)
      node -e "
        const fs=require('fs');
        const f=process.argv[1];
        const j=JSON.parse(fs.readFileSync(f,'utf8'));
        j.hasCompletedOnboarding=true;
        fs.writeFileSync(f,JSON.stringify(j,null,2));
      " "${ONBOARDING_FILE}" ;;
    python*)
      "${JSON_TOOL}" - "${ONBOARDING_FILE}" <<'PY'
import json,sys
p=sys.argv[1]
with open(p) as f:
    try: j=json.load(f)
    except: j={}
j["hasCompletedOnboarding"]=True
with open(p,"w") as f: json.dump(j,f,indent=2)
PY
      ;;
    naive)
      echo '{"hasCompletedOnboarding": true}' > "${ONBOARDING_FILE}" ;;
  esac
  ok "Updated ${ONBOARDING_FILE}"
}

# Optional: drop two `export` lines into shell rc files, sandwiched
# between sentinel markers so --uninstall can clean them out cleanly.
write_rc_exports() {
  local marker_start="# yyc.lat cc.sh — start"
  local marker_end="# yyc.lat cc.sh end"
  local block
  block=$(cat <<EOF
${marker_start}
export ANTHROPIC_BASE_URL="${BASE_URL}"
export ANTHROPIC_AUTH_TOKEN="${API_KEY}"
${marker_end}
EOF
)
  for rc in "${HOME}/.bashrc" "${HOME}/.zshrc" "${HOME}/.profile"; do
    [[ -f "$rc" ]] || continue
    if grep -q "${marker_start}" "$rc"; then
      # Replace existing block.
      cp "$rc" "$rc.bak"
      awk -v s="${marker_start}" -v e="${marker_end}" '
        $0 ~ s {skip=1; next}
        skip && $0 ~ e {skip=0; next}
        !skip {print}
      ' "$rc" > "$rc.tmp"
      mv "$rc.tmp" "$rc"
    fi
    printf '\n%s\n' "${block}" >> "$rc"
    ok "Updated ${rc}"
  done
}

# ────────────────────────────── main ────────────────────────────────────
log ""
log "${C_BOLD}yyc.lat Claude Code installer${C_RESET} v${SCRIPT_VERSION}"
log "${C_DIM}OS: ${OS_NAME}${OS_FLAVOR:+/${OS_FLAVOR}} · JSON: ${JSON_TOOL} · base: ${BASE_URL}${C_RESET}"
log ""

if [[ "${CONFIGURE_ONLY}" != "1" ]]; then
  install_claude_code
fi

if [[ "${INSTALL_ONLY}" != "1" ]]; then
  prompt_api_key
  write_settings_json
  write_onboarding_flag
  if [[ "${EXPORT_RC}" == "1" ]]; then
    write_rc_exports
  fi
fi

log ""
ok "Done."
log ""
log "Next steps:"
log "  ${C_BOLD}claude${C_RESET}                    # start Claude Code"
log "  ${C_BOLD}claude --version${C_RESET}          # check the install"
log ""
log "${C_DIM}Heads up: Claude Code is now pointed at a third-party endpoint${C_RESET}"
log "${C_DIM}(${BASE_URL}). You are NOT logged into the official Anthropic account.${C_RESET}"
log "${C_DIM}Manage / rotate your YYC API key at ${BASE_URL}/keys.${C_RESET}"
