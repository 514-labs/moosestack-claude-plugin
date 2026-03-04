#!/usr/bin/env bash
set -euo pipefail

PLUGIN_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PASS=0
FAIL=0
SKIP=0

green() { printf "\033[32m%s\033[0m\n" "$1"; }
red()   { printf "\033[31m%s\033[0m\n" "$1"; }
yellow(){ printf "\033[33m%s\033[0m\n" "$1"; }

pass() { ((PASS++)); green "  PASS: $1"; }
fail() { ((FAIL++)); red   "  FAIL: $1"; }
skip() { ((SKIP++)); yellow "  SKIP: $1"; }

section() { echo ""; echo "=== $1 ==="; }

# ---------------------------------------------------------------------------
section "1. File structure"
# ---------------------------------------------------------------------------

expected_files=(
  ".claude-plugin/plugin.json"
  ".mcp.json"
  ".lsp.json"
  "hooks/hooks.json"
  "scripts/ensure-deps.sh"
  "commands/setup.md"
  "README.md"
)

for f in "${expected_files[@]}"; do
  if [[ -f "$PLUGIN_DIR/$f" ]]; then
    pass "$f exists"
  else
    fail "$f missing"
  fi
done

if [[ -x "$PLUGIN_DIR/scripts/ensure-deps.sh" ]]; then
  pass "ensure-deps.sh is executable"
else
  fail "ensure-deps.sh is not executable"
fi

# ---------------------------------------------------------------------------
section "2. JSON validity"
# ---------------------------------------------------------------------------

json_files=(
  ".claude-plugin/plugin.json"
  ".mcp.json"
  ".lsp.json"
  "hooks/hooks.json"
)

for f in "${json_files[@]}"; do
  if python3 -m json.tool "$PLUGIN_DIR/$f" > /dev/null 2>&1; then
    pass "$f is valid JSON"
  else
    fail "$f is invalid JSON"
  fi
done

# ---------------------------------------------------------------------------
section "3. plugin.json schema"
# ---------------------------------------------------------------------------

plugin_check() {
  python3 -c "
import json, sys
with open('$PLUGIN_DIR/.claude-plugin/plugin.json') as f:
    p = json.load(f)
errors = []
if 'name' not in p: errors.append('missing name')
if 'version' not in p: errors.append('missing version')
if 'description' not in p: errors.append('missing description')
if not isinstance(p.get('author'), dict): errors.append('author should be an object')
elif 'name' not in p['author']: errors.append('author.name missing')
if not isinstance(p.get('keywords'), list): errors.append('keywords should be a list')
if 'repository' not in p: errors.append('missing repository')
if errors:
    print('ERRORS: ' + ', '.join(errors))
    sys.exit(1)
else:
    print('OK')
"
}

if result=$(plugin_check 2>&1); then
  pass "plugin.json has all required fields"
else
  fail "plugin.json: $result"
fi

# ---------------------------------------------------------------------------
section "4. .mcp.json schema"
# ---------------------------------------------------------------------------

mcp_check() {
  python3 -c "
import json, sys
with open('$PLUGIN_DIR/.mcp.json') as f:
    m = json.load(f)
errors = []
if 'mcpServers' not in m:
    errors.append('missing mcpServers key')
else:
    for name, cfg in m['mcpServers'].items():
        t = cfg.get('type')
        if t not in ('http', 'sse', 'stdio'):
            errors.append(f'{name}: type={t!r} is not http/sse/stdio')
        if t in ('http', 'sse') and 'url' not in cfg:
            errors.append(f'{name}: missing url')
        if t == 'stdio' and 'command' not in cfg:
            errors.append(f'{name}: missing command')
if errors:
    print('ERRORS: ' + ', '.join(errors))
    sys.exit(1)
else:
    print('OK')
"
}

if result=$(mcp_check 2>&1); then
  pass ".mcp.json schema is correct"
else
  fail ".mcp.json: $result"
fi

# ---------------------------------------------------------------------------
section "5. .lsp.json schema"
# ---------------------------------------------------------------------------

lsp_check() {
  python3 -c "
import json, sys
with open('$PLUGIN_DIR/.lsp.json') as f:
    l = json.load(f)
errors = []
for name, cfg in l.items():
    if 'command' not in cfg: errors.append(f'{name}: missing command')
    if 'extensionToLanguage' not in cfg: errors.append(f'{name}: missing extensionToLanguage')
    elif not isinstance(cfg['extensionToLanguage'], dict): errors.append(f'{name}: extensionToLanguage should be object')
if errors:
    print('ERRORS: ' + ', '.join(errors))
    sys.exit(1)
else:
    print('OK')
"
}

if result=$(lsp_check 2>&1); then
  pass ".lsp.json schema is correct"
else
  fail ".lsp.json: $result"
fi

# ---------------------------------------------------------------------------
section "6. hooks.json schema"
# ---------------------------------------------------------------------------

hooks_check() {
  python3 -c "
import json, sys
with open('$PLUGIN_DIR/hooks/hooks.json') as f:
    h = json.load(f)
errors = []
if 'hooks' not in h:
    errors.append('missing top-level hooks key')
else:
    for event, entries in h['hooks'].items():
        if event not in ('SessionStart', 'PreToolUse', 'PostToolUse', 'Notification', 'Stop'):
            errors.append(f'unknown hook event: {event}')
        for i, entry in enumerate(entries):
            if 'hooks' not in entry:
                errors.append(f'{event}[{i}]: missing nested hooks array')
            else:
                for j, hook in enumerate(entry['hooks']):
                    if 'type' not in hook:
                        errors.append(f'{event}[{i}].hooks[{j}]: missing type')
                    if hook.get('type') == 'command' and 'command' not in hook:
                        errors.append(f'{event}[{i}].hooks[{j}]: missing command')
if errors:
    print('ERRORS: ' + ', '.join(errors))
    sys.exit(1)
else:
    print('OK')
"
}

if result=$(hooks_check 2>&1); then
  pass "hooks.json schema is correct"
else
  fail "hooks.json: $result"
fi

if grep -q 'CLAUDE_PLUGIN_ROOT' "$PLUGIN_DIR/hooks/hooks.json"; then
  pass "hook uses \${CLAUDE_PLUGIN_ROOT}"
else
  fail "hook should reference \${CLAUDE_PLUGIN_ROOT}, not \${CLAUDE_PLUGIN_DIR}"
fi

# ---------------------------------------------------------------------------
section "7. Shell script syntax"
# ---------------------------------------------------------------------------

if bash -n "$PLUGIN_DIR/scripts/ensure-deps.sh" 2>&1; then
  pass "ensure-deps.sh has valid bash syntax"
else
  fail "ensure-deps.sh has syntax errors"
fi

if command -v shellcheck &>/dev/null; then
  if shellcheck "$PLUGIN_DIR/scripts/ensure-deps.sh" 2>&1; then
    pass "ensure-deps.sh passes shellcheck"
  else
    fail "ensure-deps.sh has shellcheck warnings"
  fi
else
  skip "shellcheck not installed"
fi

# ---------------------------------------------------------------------------
section "8. URL reachability"
# ---------------------------------------------------------------------------

check_url() {
  local label="$1" url="$2"
  local status
  status=$(curl -sI --max-time 10 -o /dev/null -w "%{http_code}" "$url" 2>/dev/null || echo "000")
  if [[ "$status" =~ ^(200|301|302|308|405)$ ]]; then
    pass "$label reachable (HTTP $status)"
  elif [[ "$status" == "000" ]]; then
    skip "$label unreachable (network issue?)"
  else
    fail "$label returned HTTP $status"
  fi
}

check_url "Install script (fiveonefour.com/install.sh)" "https://fiveonefour.com/install.sh"
check_url "Context7 MCP (mcp.context7.com/mcp)"         "https://mcp.context7.com/mcp"
check_url "Boreal sign-up"                               "https://fiveonefour.boreal.cloud/sign-up"
check_url "Agent skills repo"                            "https://github.com/514-labs/agent-skills"

# ---------------------------------------------------------------------------
section "9. npm packages"
# ---------------------------------------------------------------------------

if npm view @514labs/moose-lsp version &>/dev/null; then
  ver=$(npm view @514labs/moose-lsp version 2>/dev/null)
  pass "@514labs/moose-lsp exists on npm (v$ver)"
else
  fail "@514labs/moose-lsp not found on npm"
fi

# ---------------------------------------------------------------------------
section "10. ensure-deps.sh: clean environment simulation"
# ---------------------------------------------------------------------------
# Runs ensure-deps.sh in an isolated env where moose, 514, and the skill
# are absent. Uses a wrapper script that stubs out the install functions
# and strips real CLI locations from PATH.

SANDBOX=$(mktemp -d)
trap 'rm -rf "$SANDBOX"' EXIT

STUB_LOG="$SANDBOX/stub.log"
touch "$STUB_LOG"

# Stub npx: returns empty skill list, records add calls
cat > "$SANDBOX/npx" <<'STUBEOF'
#!/usr/bin/env bash
if [[ "$1" == "skills" && "$2" == "list" ]]; then
  echo ""
  exit 0
elif [[ "$1" == "skills" && "$2" == "add" ]]; then
  echo "STUB_NPX_SKILLS_ADD: $*" >> "${STUB_LOG}"
  exit 0
fi
STUBEOF
chmod +x "$SANDBOX/npx"

# Wrapper: patches ensure-deps.sh so install_cli and install_skill just log
# instead of actually downloading anything. Runs with a PATH that has no
# real moose/514 CLIs.
cat > "$SANDBOX/test-wrapper.sh" <<WRAPEOF
#!/usr/bin/env bash
set -euo pipefail

export PATH="${SANDBOX}:/usr/bin:/usr/local/bin:/bin"

# Read the real script, replace install function bodies with stubs
eval "\$(sed \\
  -e 's|bash -i <(curl -fsSL "\$INSTALL_URL") "\$name"|echo "STUB_INSTALL_CLI: \$name" >> "\${STUB_LOG}"|' \\
  -e 's|npx skills add https://github.com/514-labs/agent-skills --skill moosestack-clickhouse-best-practices|echo "STUB_INSTALL_SKILL" >> "\${STUB_LOG}"|' \\
  "$PLUGIN_DIR/scripts/ensure-deps.sh"
)"
WRAPEOF
chmod +x "$SANDBOX/test-wrapper.sh"

echo "  Running ensure-deps.sh with clean PATH (no moose, no 514, no skills)..."
STUB_LOG="$STUB_LOG" bash "$SANDBOX/test-wrapper.sh" > "$SANDBOX/output.log" 2>&1 || true

echo "  --- Script output ---"
sed 's/^/    /' "$SANDBOX/output.log"
echo "  ---"

if grep -q "STUB_INSTALL_CLI: moose" "$STUB_LOG" 2>/dev/null; then
  pass "Detected missing moose CLI and attempted install"
else
  fail "Did not attempt to install moose CLI"
  echo "    stub.log contents:"
  sed 's/^/      /' "$STUB_LOG" 2>/dev/null || echo "      (empty)"
fi

if grep -q "STUB_INSTALL_CLI: 514" "$STUB_LOG" 2>/dev/null; then
  pass "Detected missing 514 CLI and attempted install"
else
  fail "Did not attempt to install 514 CLI"
fi

if grep -q "STUB_INSTALL_SKILL\|STUB_NPX_SKILLS_ADD.*moosestack-clickhouse-best-practices" "$STUB_LOG" 2>/dev/null; then
  pass "Detected missing skill and attempted install"
else
  fail "Did not attempt to install skill"
fi

# ---------------------------------------------------------------------------
section "11. ensure-deps.sh: already-installed simulation"
# ---------------------------------------------------------------------------
# Everything is already installed. Script should NOT attempt any installs.

SANDBOX2=$(mktemp -d)
STUB_LOG2="$SANDBOX2/stub.log"
touch "$STUB_LOG2"

# Stub CLIs that just exist
cat > "$SANDBOX2/moose" <<'STUBEOF'
#!/usr/bin/env bash
echo "moose v0.0.0-stub"
STUBEOF
chmod +x "$SANDBOX2/moose"

cat > "$SANDBOX2/514" <<'STUBEOF'
#!/usr/bin/env bash
echo "514 v0.0.0-stub"
STUBEOF
chmod +x "$SANDBOX2/514"

# Stub npx: reports skill already installed
cat > "$SANDBOX2/npx" <<'STUBEOF'
#!/usr/bin/env bash
if [[ "$1" == "skills" && "$2" == "list" ]]; then
  echo "moosestack-clickhouse-best-practices  ~/.agents/skills/moosestack-clickhouse-best-practices"
  exit 0
elif [[ "$1" == "skills" && "$2" == "add" ]]; then
  echo "STUB_NPX_SKILLS_ADD: $*" >> "${STUB_LOG}"
  exit 0
fi
STUBEOF
chmod +x "$SANDBOX2/npx"

# Wrapper: patches install commands to log, uses PATH with stub CLIs
cat > "$SANDBOX2/test-wrapper.sh" <<WRAPEOF
#!/usr/bin/env bash
set -euo pipefail

export PATH="${SANDBOX2}:/usr/bin:/usr/local/bin:/bin"

eval "\$(sed \\
  -e 's|bash -i <(curl -fsSL "\$INSTALL_URL") "\$name"|echo "STUB_UNWANTED_INSTALL_CLI: \$name" >> "\${STUB_LOG}"|' \\
  -e 's|npx skills add https://github.com/514-labs/agent-skills --skill moosestack-clickhouse-best-practices|echo "STUB_UNWANTED_INSTALL_SKILL" >> "\${STUB_LOG}"|' \\
  "$PLUGIN_DIR/scripts/ensure-deps.sh"
)"
WRAPEOF
chmod +x "$SANDBOX2/test-wrapper.sh"

echo "  Running ensure-deps.sh with all deps pre-installed..."
STUB_LOG="$STUB_LOG2" bash "$SANDBOX2/test-wrapper.sh" > "$SANDBOX2/output.log" 2>&1 || true

echo "  --- Script output ---"
sed 's/^/    /' "$SANDBOX2/output.log"
echo "  ---"

if grep -q "STUB_UNWANTED_INSTALL_CLI\|STUB_UNWANTED_INSTALL_SKILL\|STUB_NPX_SKILLS_ADD" "$STUB_LOG2" 2>/dev/null; then
  fail "Tried to install something even though all deps were present"
  echo "    stub.log contents:"
  sed 's/^/      /' "$STUB_LOG2"
else
  pass "Skipped moose install (already on PATH)"
  pass "Skipped 514 install (already on PATH)"
  pass "Skipped skill install (already present)"
fi

rm -rf "$SANDBOX2"

# ---------------------------------------------------------------------------
section "12. Claude Code integration tests (requires separate terminal)"
# ---------------------------------------------------------------------------

if [[ -n "${CLAUDECODE:-}" ]]; then
  skip "Inside Claude Code session. Run this script in a separate terminal."
elif ! command -v claude &>/dev/null; then
  skip "claude CLI not found on PATH"
else
  CLAUDE_TIMEOUT=120  # seconds per query

  # macOS doesn't have timeout; use gtimeout or perl fallback
  run_with_timeout() {
    local secs="$1"; shift
    if command -v timeout &>/dev/null; then
      timeout "$secs" "$@"
    elif command -v gtimeout &>/dev/null; then
      gtimeout "$secs" "$@"
    else
      perl -e "alarm $secs; exec @ARGV" -- "$@"
    fi
  }

  claude_query() {
    local label="$1" prompt="$2" expect_pattern="$3"
    echo "  Testing: $label"
    local output
    output=$(run_with_timeout "$CLAUDE_TIMEOUT" claude --plugin-dir "$PLUGIN_DIR" -p "$prompt" 2>&1) || true
    if echo "$output" | grep -qiE "$expect_pattern"; then
      pass "$label"
    else
      fail "$label"
      echo "    Expected pattern: $expect_pattern"
      echo "    --- Output (first 15 lines) ---"
      echo "$output" | head -15 | sed 's/^/      /'
      echo "    ---"
    fi
  }

  # 12a. /moosestack:setup command file is loaded
  claude_query \
    "/moosestack:setup command is loaded" \
    "Can you read or access a command or skill called setup from the moosestack plugin? What does it tell the user to do first? Be brief." \
    "boreal|sign.up|account|moose init"

  # 12b. MCP servers are configured
  claude_query \
    "moose-dev MCP server is configured" \
    "List every MCP server configured for this session. Output the server name and URL for each, one per line. If none, say NONE." \
    "moose-dev"

  claude_query \
    "context7 MCP server is configured" \
    "List every MCP server configured for this session. Output the server name and URL for each, one per line. If none, say NONE." \
    "context7"

  # 12c. LSP is configured
  claude_query \
    "moosestack LSP is configured" \
    "List every language server (LSP) configured for this session. Output the server name, command, and file extensions for each. If none, say NONE." \
    "moosestack|moose-lsp"

  # 12d. LSP covers .ts, .py files
  claude_query \
    "LSP maps .ts and .py extensions" \
    "For the moosestack language server, what file extensions does it handle? List each extension with no markdown formatting, no backticks, just the raw extensions separated by spaces." \
    "\.ts.+\.py|\.py.+\.ts"

  # 12e. SessionStart hook is registered
  claude_query \
    "SessionStart hook is registered" \
    "List every hook configured for this session. For each hook, output the event name and the command it runs. If none, say NONE." \
    "SessionStart|ensure-deps"

  # 12f. Skill is available (moosestack-clickhouse-best-practices)
  claude_query \
    "ClickHouse best practices skill is available" \
    "List every skill available to you that contains 'moosestack' or 'clickhouse'. Output the skill name for each. If none, say NONE." \
    "moosestack-clickhouse-best-practices|clickhouse"

  # 12g. /moosestack:setup content is sensible (mentions key steps)
  claude_query \
    "/moosestack:setup mentions Boreal sign-up" \
    "Read the /moosestack:setup command definition. Does it mention creating an account at boreal? Answer YES or NO and quote the relevant line." \
    "[Yy][Ee][Ss]|boreal"

  claude_query \
    "/moosestack:setup mentions moose init" \
    "Read the /moosestack:setup command definition. Does it mention running moose init? Answer YES or NO." \
    "[Yy][Ee][Ss]|moose init"

  claude_query \
    "/moosestack:setup mentions moose dev" \
    "Read the /moosestack:setup command definition. Does it mention running moose dev? Answer YES or NO." \
    "[Yy][Ee][Ss]|moose dev"

  # 12h. MCP URLs are correct
  claude_query \
    "moose-dev MCP points to localhost:4000" \
    "What is the exact URL configured for the moose-dev MCP server? Output only the URL." \
    "localhost:4000/mcp"

  claude_query \
    "context7 MCP points to mcp.context7.com" \
    "What is the exact URL configured for the context7 MCP server? Output only the URL." \
    "mcp\\.context7\\.com/mcp"
fi

# ---------------------------------------------------------------------------
section "Summary"
# ---------------------------------------------------------------------------

echo ""
echo "  Passed: $PASS"
echo "  Failed: $FAIL"
echo "  Skipped: $SKIP"
echo ""

if [[ $FAIL -gt 0 ]]; then
  red "Some tests failed."
  exit 1
else
  green "All tests passed."
  exit 0
fi
