#!/bin/bash
# =============================================================================
# Health Check Script
# Verifies all services are running and reachable
#
# Usage:
#   chmod +x health-check.sh
#   ./health-check.sh
# =============================================================================

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

ok()   { echo -e "  ${GREEN}[✓ OK]${NC}  $1"; }
fail() { echo -e "  ${RED}[✗ FAIL]${NC} $1"; FAILED=1; }
info() { echo -e "  ${BLUE}[i]${NC}    $1"; }
header() { echo -e "\n${BLUE}══ $1 ══${NC}"; }

FAILED=0

# ── Config ─────────────────────────────────────────────────────────────────
GITEA_IP="${GITEA_IP:-192.168.1.10}"
GITEA_PORT="${GITEA_PORT:-3000}"
OLLAMA_PORT="${OLLAMA_PORT:-11434}"
PR_AGENT_PORT="${PR_AGENT_PORT:-3001}"
WEBUI_PORT="${WEBUI_PORT:-8080}"

echo ""
echo -e "${BLUE}╔══════════════════════════════════════╗${NC}"
echo -e "${BLUE}║     Service Health Check             ║${NC}"
echo -e "${BLUE}╚══════════════════════════════════════╝${NC}"

# ── Server B local services ─────────────────────────────────────────────────

header "Ollama (systemd)"

if systemctl is-active --quiet ollama 2>/dev/null; then
    ok "Ollama systemd service is active"
else
    fail "Ollama systemd service is NOT running"
    info "Fix: sudo systemctl restart ollama"
fi

if curl -sf "http://localhost:${OLLAMA_PORT}/api/tags" > /dev/null 2>&1; then
    ok "Ollama API responding on port $OLLAMA_PORT"
    MODEL_COUNT=$(curl -s "http://localhost:${OLLAMA_PORT}/api/tags" | python3 -c "import sys,json; print(len(json.load(sys.stdin).get('models', [])))" 2>/dev/null)
    info "Models loaded: $MODEL_COUNT"
    ollama list 2>/dev/null | tail -n +2 | while read -r line; do
        info "  → $line"
    done
else
    fail "Ollama API not responding on port $OLLAMA_PORT"
fi

header "PR Agent (Docker)"

if docker ps --filter "name=pr-agent" --filter "status=running" | grep -q pr-agent 2>/dev/null; then
    ok "PR Agent container is running"
else
    fail "PR Agent container is NOT running"
    info "Fix: docker compose -f pr-agent/docker-compose.yml up -d"
fi

if curl -sf "http://localhost:${PR_AGENT_PORT}/" > /dev/null 2>&1; then
    ok "PR Agent responding on port $PR_AGENT_PORT"
else
    # PR Agent may return non-200 on root but still be up
    HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" "http://localhost:${PR_AGENT_PORT}/" 2>/dev/null)
    if [[ "$HTTP_CODE" != "000" ]]; then
        ok "PR Agent responding on port $PR_AGENT_PORT (HTTP $HTTP_CODE)"
    else
        fail "PR Agent not responding on port $PR_AGENT_PORT"
        info "Logs: docker logs pr-agent --tail 20"
    fi
fi

header "Open WebUI (Docker)"

if docker ps --filter "name=open-webui" --filter "status=running" | grep -q open-webui 2>/dev/null; then
    ok "Open WebUI container is running"
else
    fail "Open WebUI container is NOT running"
    info "Fix: docker compose -f openwebui/docker-compose.yml up -d"
fi

if curl -sf "http://localhost:${WEBUI_PORT}/health" > /dev/null 2>&1; then
    ok "Open WebUI responding on port $WEBUI_PORT"
else
    fail "Open WebUI not responding on port $WEBUI_PORT"
    info "Logs: docker logs open-webui --tail 20"
fi

# ── Cross-server connectivity ───────────────────────────────────────────────

header "Cross-Server Connectivity"

if curl -sf "http://${GITEA_IP}:${GITEA_PORT}" > /dev/null 2>&1; then
    ok "Can reach Gitea at ${GITEA_IP}:${GITEA_PORT}"
else
    fail "Cannot reach Gitea at ${GITEA_IP}:${GITEA_PORT}"
    info "Check: firewall on Server A, correct IP, Gitea running"
fi

# ── Summary ─────────────────────────────────────────────────────────────────

echo ""
if [[ "$FAILED" -eq 0 ]]; then
    echo -e "${GREEN}All services are healthy!${NC}"
else
    echo -e "${RED}Some services have issues. Check the output above.${NC}"
fi
echo ""
