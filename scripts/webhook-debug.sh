#!/bin/bash
# =============================================================================
# webhook-debug.sh — Simulate and debug Gitea webhook delivery to PR Agent
#
# This script sends a real Gitea-formatted webhook payload to PR Agent
# so you can test the full chain without opening an actual PR.
#
# Usage:
#   chmod +x webhook-debug.sh
#   ./webhook-debug.sh
# =============================================================================

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

ok()     { echo -e "${GREEN}[✓]${NC} $1"; }
fail()   { echo -e "${RED}[✗]${NC} $1"; }
warn()   { echo -e "${YELLOW}[!]${NC} $1"; }
header() { echo -e "\n${BLUE}══ $1 ══${NC}"; }
prompt() { echo -e "${YELLOW}[?]${NC} $1"; }

header "Webhook Debug Tool"

prompt "PR Agent URL (default: http://localhost:3001/api/v1/gitea_webhooks):"
read -r PR_AGENT_URL
PR_AGENT_URL="${PR_AGENT_URL:-http://localhost:3001/api/v1/gitea_webhooks}"

prompt "Webhook secret (must match GITEA__WEBHOOK_SECRET in PR Agent):"
read -rs WEBHOOK_SECRET
echo ""

prompt "Gitea repo owner (e.g. myorg):"
read -r REPO_OWNER

prompt "Gitea repo name (e.g. myrepo):"
read -r REPO_NAME

prompt "Gitea base URL (e.g. http://192.168.1.10:3000):"
read -r GITEA_URL

# ── Build the payload ──────────────────────────────────────────────────────

PAYLOAD=$(cat <<EOF
{
  "action": "opened",
  "number": 1,
  "pull_request": {
    "id": 1,
    "number": 1,
    "title": "[Debug Test] PR Agent Webhook Test",
    "body": "This is a test PR created by webhook-debug.sh",
    "state": "open",
    "head": {
      "label": "feature/test-branch",
      "sha": "abc123def456",
      "ref": "feature/test-branch"
    },
    "base": {
      "label": "main",
      "sha": "000000000000",
      "ref": "main"
    },
    "user": {
      "login": "testuser",
      "id": 2
    },
    "html_url": "${GITEA_URL}/${REPO_OWNER}/${REPO_NAME}/pulls/1",
    "diff_url": "${GITEA_URL}/${REPO_OWNER}/${REPO_NAME}/pulls/1.diff",
    "patch_url": "${GITEA_URL}/${REPO_OWNER}/${REPO_NAME}/pulls/1.patch"
  },
  "repository": {
    "id": 1,
    "name": "${REPO_NAME}",
    "full_name": "${REPO_OWNER}/${REPO_NAME}",
    "html_url": "${GITEA_URL}/${REPO_OWNER}/${REPO_NAME}",
    "clone_url": "${GITEA_URL}/${REPO_OWNER}/${REPO_NAME}.git",
    "owner": {
      "login": "${REPO_OWNER}",
      "id": 1
    }
  },
  "sender": {
    "login": "testuser",
    "id": 2
  }
}
EOF
)

# ── Compute HMAC signature ─────────────────────────────────────────────────

SIGNATURE=$(echo -n "$PAYLOAD" | openssl dgst -sha256 -hmac "$WEBHOOK_SECRET" | awk '{print $2}')

header "Sending Webhook"
echo ""
echo "  URL:       $PR_AGENT_URL"
echo "  Signature: sha256=$SIGNATURE"
echo ""

# ── Send the request ───────────────────────────────────────────────────────

RESPONSE=$(curl -s -w "\n---HTTP_CODE:%{http_code}" \
    -X POST \
    -H "Content-Type: application/json" \
    -H "X-Gitea-Event: pull_request" \
    -H "X-Gitea-Delivery: $(python3 -c 'import uuid; print(uuid.uuid4())')" \
    -H "X-Hub-Signature-256: sha256=$SIGNATURE" \
    -H "X-Gitea-Signature: $SIGNATURE" \
    --max-time 30 \
    -d "$PAYLOAD" \
    "$PR_AGENT_URL" 2>&1)

HTTP_CODE=$(echo "$RESPONSE" | grep "HTTP_CODE:" | cut -d: -f2)
BODY=$(echo "$RESPONSE" | grep -v "HTTP_CODE:")

header "Result"
echo ""
echo "  HTTP Code: $HTTP_CODE"
echo "  Response:  $BODY"
echo ""

case "$HTTP_CODE" in
    200)
        ok "PR Agent accepted the webhook!"
        echo "  Now check PR Agent logs to see if it processes the request:"
        echo "  docker logs pr-agent -f"
        ;;
    401|403)
        fail "Authentication failed (HTTP $HTTP_CODE)"
        echo ""
        echo "  Most likely cause: webhook secret mismatch"
        echo ""
        echo "  Debug steps:"
        echo "  1. Check what PR Agent has:"
        echo "     docker inspect pr-agent | grep WEBHOOK_SECRET"
        echo ""
        echo "  2. Generate a fresh secret and update both sides:"
        echo "     python3 -c \"import secrets; print(secrets.token_hex(20))\""
        echo ""
        echo "  3. Update PR Agent docker-compose.yml and restart:"
        echo "     docker compose down && docker compose up -d"
        ;;
    404)
        fail "Endpoint not found (HTTP 404)"
        echo "  Check URL path — must be exactly: /api/v1/gitea_webhooks"
        ;;
    000)
        fail "Connection refused — PR Agent not reachable"
        echo "  Check: docker ps | grep pr-agent"
        echo "  Check: ss -tlnp | grep 3001"
        ;;
    500)
        fail "PR Agent internal error (HTTP 500)"
        echo "  Check logs: docker logs pr-agent --tail 30"
        ;;
    *)
        warn "Unexpected HTTP code: $HTTP_CODE"
        echo "  Body: $BODY"
        ;;
esac

echo ""
