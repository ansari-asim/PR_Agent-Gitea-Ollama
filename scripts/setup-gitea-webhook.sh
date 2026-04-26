#!/bin/bash
# =============================================================================
# Gitea Webhook Setup Script
# Automatically creates org-level webhook via Gitea API
#
# Run this on any machine that can reach Server A (Gitea)
#
# Usage:
#   chmod +x setup-gitea-webhook.sh
#   ./setup-gitea-webhook.sh
# =============================================================================

set -e

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log()    { echo -e "${GREEN}[✓]${NC} $1"; }
warn()   { echo -e "${YELLOW}[!]${NC} $1"; }
error()  { echo -e "${RED}[✗]${NC} $1"; exit 1; }
prompt() { echo -e "${YELLOW}[?]${NC} $1"; }
header() { echo -e "\n${BLUE}════════════════════════════════${NC}"; echo -e "${BLUE} $1${NC}"; echo -e "${BLUE}════════════════════════════════${NC}"; }

header "Gitea Webhook Setup"

prompt "Gitea URL (e.g. http://192.168.1.10:3000):"
read -r GITEA_URL

prompt "Gitea admin username:"
read -r GITEA_ADMIN

prompt "Gitea admin password:"
read -rs GITEA_PASS
echo ""

prompt "Organization name (the org that contains all your repos):"
read -r ORG_NAME

prompt "Server B IP (where PR Agent is running):"
read -r SERVER_B_IP

prompt "Webhook secret (same one you used in PR Agent config):"
read -r WEBHOOK_SECRET

PR_AGENT_WEBHOOK_URL="http://${SERVER_B_IP}:3001/api/v1/gitea_webhooks"

echo ""
echo "  Gitea URL:      $GITEA_URL"
echo "  Organization:   $ORG_NAME"
echo "  Webhook target: $PR_AGENT_WEBHOOK_URL"
echo ""
prompt "Create webhook? (y/n)"
read -r CONFIRM
[[ "$CONFIRM" != "y" ]] && echo "Aborted." && exit 0

# Create webhook via Gitea API
log "Creating org-level webhook..."

RESPONSE=$(curl -s -w "\n%{http_code}" \
    -X POST \
    -H "Content-Type: application/json" \
    -u "${GITEA_ADMIN}:${GITEA_PASS}" \
    "${GITEA_URL}/api/v1/orgs/${ORG_NAME}/hooks" \
    -d "{
        \"type\": \"gitea\",
        \"active\": true,
        \"config\": {
            \"url\": \"${PR_AGENT_WEBHOOK_URL}\",
            \"content_type\": \"json\",
            \"secret\": \"${WEBHOOK_SECRET}\"
        },
        \"events\": [
            \"pull_request\",
            \"issue_comment\",
            \"pull_request_comment\"
        ]
    }")

HTTP_CODE=$(echo "$RESPONSE" | tail -1)
BODY=$(echo "$RESPONSE" | head -1)

if [[ "$HTTP_CODE" == "201" ]]; then
    HOOK_ID=$(echo "$BODY" | python3 -c "import sys,json; print(json.load(sys.stdin)['id'])" 2>/dev/null || echo "unknown")
    log "Webhook created successfully! (ID: $HOOK_ID)"
    echo ""
    echo "  The webhook covers ALL repos in the '$ORG_NAME' organization."
    echo "  New repos added to the org are automatically covered."
    echo ""
    echo "  To verify, go to:"
    echo "  $GITEA_URL/org/$ORG_NAME/settings/hooks"
else
    warn "API returned HTTP $HTTP_CODE"
    echo "Response: $BODY"
    echo ""
    echo "  If the API call failed, create the webhook manually:"
    echo "  1. Go to $GITEA_URL/org/$ORG_NAME/settings/hooks"
    echo "  2. Add Webhook → Gitea"
    echo "  3. URL:     $PR_AGENT_WEBHOOK_URL"
    echo "  4. Secret:  $WEBHOOK_SECRET"
    echo "  5. Events:  Pull Request + Pull Request Comment"
fi
