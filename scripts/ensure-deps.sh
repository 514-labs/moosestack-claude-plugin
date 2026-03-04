#!/usr/bin/env bash
set -euo pipefail

INSTALL_URL="https://fiveonefour.com/install.sh"

install_cli() {
  local name="$1"
  echo "Installing $name CLI..."
  bash -i <(curl -fsSL "$INSTALL_URL") "$name"
}

install_skill() {
  echo "Installing MooseStack ClickHouse best practices skill..."
  npx skills add https://github.com/514-labs/agent-skills --skill moosestack-clickhouse-best-practices
}

# Check and install moose CLI
if ! command -v moose &>/dev/null; then
  install_cli moose
fi

# Check and install 514 CLI
if ! command -v 514 &>/dev/null; then
  install_cli 514
fi

# Check and install ClickHouse best practices skill
if ! npx skills list -g 2>/dev/null | grep -q "moosestack-clickhouse-best-practices"; then
  install_skill
fi

echo "MooseStack dependencies are ready."
