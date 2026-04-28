#!/bin/bash
# =============================================================================
# gitea-upgrade.sh — Safely upgrade Gitea to latest stable version
# Run on Server A (Gitea server)
#
# Usage:
#   chmod +x gitea-upgrade.sh
#   ./gitea-upgrade.sh              # auto-detects latest version
#   ./gitea-upgrade.sh 1.22.0       # pin to specific version
# =============================================================================

set -e

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

ok()     { echo -e "${GREEN}[✓]${NC} $1"; }
fail()   { echo -e "${RED}[✗]${NC} $1"; exit 1; }
warn()   { echo -e "${YELLOW}[!]${NC} $1"; }
header() { echo -e "\n${BLUE}══ $1 ══${NC}"; }
prompt() { echo -e "${YELLOW}[?]${NC} $1"; }

# ── Detect architecture ────────────────────────────────────────────────────
ARCH=$(uname -m)
case $ARCH in
    x86_64)  GITEA_ARCH="amd64" ;;
    aarch64) GITEA_ARCH="arm64" ;;
    armv7l)  GITEA_ARCH="arm-6" ;;
    *)       fail "Unsupported architecture: $ARCH" ;;
esac

# ── Current version ────────────────────────────────────────────────────────
header "Current Gitea Version"

GITEA_BIN=$(which gitea 2>/dev/null || echo "/usr/local/bin/gitea")
CURRENT_VERSION=$($GITEA_BIN --version 2>/dev/null | grep -oP '\d+\.\d+\.\d+' | head -1 || echo "unknown")
echo "  Current: $CURRENT_VERSION"
echo "  Binary:  $GITEA_BIN"

# Check if version is problematic
MAJOR=$(echo "$CURRENT_VERSION" | cut -d. -f1)
MINOR=$(echo "$CURRENT_VERSION" | cut -d. -f2)
PATCH=$(echo "$CURRENT_VERSION" | cut -d. -f3)

if [[ "$MINOR" -lt 15 ]]; then
    warn "Version $CURRENT_VERSION is very old — ALLOWED_HOST_LIST not supported"
    warn "Webhooks to local IPs will NOT work. Upgrade required."
elif [[ "$MINOR" -eq 15 || ( "$MINOR" -eq 16 && "$PATCH" -lt 5 ) ]]; then
    warn "Version $CURRENT_VERSION has webhook delivery history bug"
    warn "History shows blank even when webhooks fire. Upgrade recommended."
else
    ok "Version $CURRENT_VERSION supports all required webhook features"
fi

# ── Target version ─────────────────────────────────────────────────────────
header "Target Version"

if [[ -n "$1" ]]; then
    TARGET_VERSION="$1"
    echo "  Using specified version: $TARGET_VERSION"
else
    echo "  Fetching latest stable release..."
    TARGET_VERSION=$(curl -s https://api.github.com/repos/go-gitea/gitea/releases/latest \
        | grep '"tag_name"' \
        | grep -oP '\d+\.\d+\.\d+' | head -1)
    if [[ -z "$TARGET_VERSION" ]]; then
        warn "Could not auto-detect latest version. Using 1.22.0"
        TARGET_VERSION="1.22.0"
    fi
    echo "  Latest stable: $TARGET_VERSION"
fi

if [[ "$CURRENT_VERSION" == "$TARGET_VERSION" ]]; then
    ok "Already on target version $TARGET_VERSION — nothing to do"
    exit 0
fi

echo ""
prompt "Upgrade Gitea from $CURRENT_VERSION → $TARGET_VERSION? (y/n)"
read -r CONFIRM
[[ "$CONFIRM" != "y" ]] && echo "Aborted." && exit 0

# ── Download new binary ────────────────────────────────────────────────────
header "Downloading Gitea $TARGET_VERSION"

DOWNLOAD_URL="https://dl.gitea.com/gitea/${TARGET_VERSION}/gitea-${TARGET_VERSION}-linux-${GITEA_ARCH}"
echo "  URL: $DOWNLOAD_URL"

wget -q --show-progress -O /tmp/gitea-new "$DOWNLOAD_URL"
chmod +x /tmp/gitea-new

# Verify download
NEW_VERSION=$(/tmp/gitea-new --version 2>/dev/null | grep -oP '\d+\.\d+\.\d+' | head -1)
if [[ "$NEW_VERSION" == "$TARGET_VERSION" ]]; then
    ok "Downloaded and verified: $NEW_VERSION"
else
    fail "Downloaded binary version mismatch. Got: $NEW_VERSION, expected: $TARGET_VERSION"
fi

# ── Backup current binary ──────────────────────────────────────────────────
header "Backing Up"

BACKUP_PATH="/usr/local/bin/gitea.bak.${CURRENT_VERSION}"
sudo cp "$GITEA_BIN" "$BACKUP_PATH"
ok "Backed up current binary to $BACKUP_PATH"

# ── Run Gitea backup ───────────────────────────────────────────────────────
header "Database Backup"

BACKUP_DIR="/var/lib/gitea/backups"
sudo mkdir -p "$BACKUP_DIR"

echo "  Running Gitea dump (database + repos + config)..."
sudo -u git $GITEA_BIN dump -c /etc/gitea/app.ini \
    --file "$BACKUP_DIR/gitea-dump-pre-upgrade-$(date +%Y%m%d-%H%M%S).zip" \
    2>/dev/null && ok "Backup created in $BACKUP_DIR" || \
    warn "Backup failed — continuing anyway (check manually)"

# ── Stop, replace, start ───────────────────────────────────────────────────
header "Upgrading"

echo "  Stopping Gitea..."
sudo systemctl stop gitea
sleep 2

echo "  Replacing binary..."
sudo cp /tmp/gitea-new "$GITEA_BIN"

echo "  Starting Gitea..."
sudo systemctl start gitea
sleep 5

# ── Verify ────────────────────────────────────────────────────────────────
header "Verification"

if sudo systemctl is-active --quiet gitea; then
    INSTALLED_VERSION=$($GITEA_BIN --version | grep -oP '\d+\.\d+\.\d+' | head -1)
    ok "Gitea running: version $INSTALLED_VERSION"
else
    fail "Gitea failed to start after upgrade!"
    echo ""
    echo "  Rolling back to $CURRENT_VERSION..."
    sudo systemctl stop gitea
    sudo cp "$BACKUP_PATH" "$GITEA_BIN"
    sudo systemctl start gitea
    echo "  Rollback complete. Check logs: sudo journalctl -u gitea -n 50"
fi

echo ""
echo "  Post-upgrade checklist:"
echo "  ☐ Visit Gitea web UI and verify login works"
echo "  ☐ Check webhook delivery in a test repo"
echo "  ☐ Verify app.ini settings preserved"
echo ""
