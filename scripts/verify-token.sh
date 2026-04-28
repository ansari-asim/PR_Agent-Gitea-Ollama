#!/bin/bash
# =============================================================================
# verify-token.sh — Verify Gitea bot token has correct permissions
#
# Run from any machine that can reach Gitea
# Usage:
#   chmod +x verify-token.sh
#   ./verify-token.sh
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

header "Gitea Token Verification"

prompt "Gitea URL (e.g. http://192.168.1.10:3000):"
read -r GITEA_URL

prompt "Bot token to verify (from pr-agent-bot user):"
read -rs TOKEN
echo ""

prompt "Repository owner (e.g. myorg):"
read -r REPO_OWNER

prompt "Repository name (e.g. myrepo):"
read -r REPO_NAME

# ── Test 1: Token validity ─────────────────────────────────────────────────

header "Test 1: Token Validity"

USER_RESPONSE=$(curl -s -w "\n%{http_code}" \
    -H "Authorization: token $TOKEN" \
    "$GITEA_URL/api/v1/user")

HTTP_CODE=$(echo "$USER_RESPONSE" | tail -1)
BODY=$(echo "$USER_RESPONSE" | head -1)

if [[ "$HTTP_CODE" == "200" ]]; then
    USERNAME=$(echo "$BODY" | python3 -c "import sys,json; print(json.load(sys.stdin).get('login','unknown'))" 2>/dev/null)
    IS_ADMIN=$(echo "$BODY" | python3 -c "import sys,json; print(json.load(sys.stdin).get('is_admin',False))" 2>/dev/null)
    ok "Token is valid — belongs to user: $USERNAME"
    if [[ "$IS_ADMIN" == "True" ]]; then
        warn "This token belongs to an ADMIN user"
        warn "Recommended: use a dedicated non-admin bot user (pr-agent-bot)"
    fi
else
    fail "Token is INVALID (HTTP $HTTP_CODE)"
    echo "  Generate a new token: Gitea → pr-agent-bot → Settings → Applications"
    exit 1
fi

# ── Test 2: Repo access ────────────────────────────────────────────────────

header "Test 2: Repository Access"

REPO_RESPONSE=$(curl -s -w "\n%{http_code}" \
    -H "Authorization: token $TOKEN" \
    "$GITEA_URL/api/v1/repos/$REPO_OWNER/$REPO_NAME")

HTTP_CODE=$(echo "$REPO_RESPONSE" | tail -1)
BODY=$(echo "$REPO_RESPONSE" | head -1)

if [[ "$HTTP_CODE" == "200" ]]; then
    PERMISSIONS=$(echo "$BODY" | python3 -c "
import sys, json
d = json.load(sys.stdin)
p = d.get('permissions', {})
print(f'admin={p.get(\"admin\",False)} push={p.get(\"push\",False)} pull={p.get(\"pull\",False)}')
" 2>/dev/null)
    ok "Can access repo $REPO_OWNER/$REPO_NAME"
    echo "  Permissions: $PERMISSIONS"

    HAS_PUSH=$(echo "$BODY" | python3 -c "
import sys, json
d = json.load(sys.stdin)
print(d.get('permissions', {}).get('push', False))
" 2>/dev/null)
    if [[ "$HAS_PUSH" == "True" ]]; then
        ok "Has write (push) access — can post comments"
    else
        fail "Does NOT have write access — cannot post PR comments"
        echo "  Fix: repo → Settings → Collaborators → add pr-agent-bot with Write role"
    fi
else
    fail "Cannot access repo $REPO_OWNER/$REPO_NAME (HTTP $HTTP_CODE)"
    echo "  Fix: add pr-agent-bot as collaborator with Write access"
fi

# ── Test 3: Can create issue comment ──────────────────────────────────────

header "Test 3: Comment Posting Permission"

# Get first open PR number
PR_RESPONSE=$(curl -s \
    -H "Authorization: token $TOKEN" \
    "$GITEA_URL/api/v1/repos/$REPO_OWNER/$REPO_NAME/pulls?state=open&limit=1")

PR_NUMBER=$(echo "$PR_RESPONSE" | python3 -c "
import sys, json
try:
    prs = json.load(sys.stdin)
    if prs:
        print(prs[0]['number'])
    else:
        print('none')
except:
    print('none')
" 2>/dev/null)

if [[ "$PR_NUMBER" == "none" || -z "$PR_NUMBER" ]]; then
    warn "No open PRs found — skipping comment test"
    echo "  Open a PR manually to test comment posting"
else
    ok "Found open PR #$PR_NUMBER — testing comment..."

    COMMENT_RESPONSE=$(curl -s -w "\n%{http_code}" \
        -X POST \
        -H "Authorization: token $TOKEN" \
        -H "Content-Type: application/json" \
        "$GITEA_URL/api/v1/repos/$REPO_OWNER/$REPO_NAME/issues/$PR_NUMBER/comments" \
        -d '{"body":"🤖 PR Agent token verification test — ignore this comment"}')

    HTTP_CODE=$(echo "$COMMENT_RESPONSE" | tail -1)

    if [[ "$HTTP_CODE" == "201" ]]; then
        ok "Successfully posted a comment on PR #$PR_NUMBER"
        warn "A test comment was posted — delete it manually in Gitea"
    else
        fail "Failed to post comment (HTTP $HTTP_CODE)"
        echo "  Token has repo access but cannot post comments"
        echo "  Fix: ensure token has 'issue' permission enabled"
    fi
fi

# ── Summary ────────────────────────────────────────────────────────────────

header "Summary"
echo ""
echo "  If all tests passed: update PR Agent config with this token"
echo "  docker compose down && docker compose up -d"
echo ""
echo "  If any tests failed: regenerate token with correct permissions"
echo "  Log in as pr-agent-bot → Settings → Applications → New Token"
echo "  Required permissions: repository (read/write) + issue (read/write)"
echo ""
