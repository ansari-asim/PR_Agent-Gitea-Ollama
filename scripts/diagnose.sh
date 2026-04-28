#!/bin/bash
# =============================================================================
# diagnose.sh — Full diagnostic script for PR Agent + Gitea + Ollama stack
# Run this on Server B when something isn't working
#
# Usage:
#   chmod +x diagnose.sh
#   ./diagnose.sh                        # uses default Gitea IP 192.168.1.10
#   ./diagnose.sh 192.168.1.50           # pass your actual Gitea IP
# =============================================================================

GITEA_IP="${1:-192.168.1.10}"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

ok()     { echo -e "  ${GREEN}[✓]${NC} $1"; }
fail()   { echo -e "  ${RED}[✗]${NC} $1"; }
warn()   { echo -e "  ${YELLOW}[!]${NC} $1"; }
header() { echo -e "\n${BLUE}══════════════════════════════════════${NC}"; echo -e "${BLUE}  $1${NC}"; echo -e "${BLUE}══════════════════════════════════════${NC}"; }

echo ""
echo -e "${BLUE}╔══════════════════════════════════════════╗${NC}"
echo -e "${BLUE}║   PR Agent Stack — Full Diagnostics      ║${NC}"
echo -e "${BLUE}║   $(date)       ║${NC}"
echo -e "${BLUE}╚══════════════════════════════════════════╝${NC}"

# =============================================================================
header "SYSTEM INFO"
# =============================================================================

echo "  OS:      $(uname -a)"
echo "  RAM:     $(free -h | awk '/^Mem/{print $2}') total, $(free -h | awk '/^Mem/{print $7}') available"
echo "  Disk:    $(df -h / | awk 'NR==2{print $4}') free of $(df -h / | awk 'NR==2{print $2}')"
echo "  Uptime:  $(uptime -p)"

# =============================================================================
header "DOCKER"
# =============================================================================

if command -v docker &>/dev/null; then
    ok "Docker installed: $(docker --version)"
else
    fail "Docker NOT installed"
    echo "  Fix: curl -fsSL https://get.docker.com | sh"
fi

if docker compose version &>/dev/null 2>&1; then
    ok "Docker Compose: $(docker compose version)"
elif command -v docker-compose &>/dev/null; then
    warn "docker-compose (legacy) found — consider upgrading to compose v2"
else
    fail "Docker Compose NOT found"
fi

if groups | grep -q docker; then
    ok "Current user is in docker group"
else
    warn "Current user NOT in docker group — may need sudo for docker commands"
    echo "  Fix: sudo usermod -aG docker \$USER && newgrp docker"
fi

echo ""
echo "  Running containers:"
docker ps --format "  → {{.Names}} ({{.Status}}) image={{.Image}}" 2>/dev/null || echo "  Cannot list containers"

# =============================================================================
header "OLLAMA"
# =============================================================================

if systemctl is-active --quiet ollama 2>/dev/null; then
    ok "Ollama systemd service: running"
else
    fail "Ollama systemd service: STOPPED"
    echo "  Fix: sudo systemctl restart ollama"
    echo "  Logs: sudo journalctl -u ollama -n 30"
fi

echo ""
echo "  Ollama environment config:"
systemctl show ollama 2>/dev/null | grep "^Environment=" | tr ';' '\n' | \
    grep -E "NUM_PARALLEL|MAX_QUEUE|KEEP_ALIVE|FLASH|HOST" | \
    sed 's/Environment=//;s/"//g' | while read -r line; do
        echo "  → $line"
    done

echo ""
if curl -sf --max-time 5 http://localhost:11434/api/tags > /dev/null 2>&1; then
    ok "Ollama API responding on port 11434"
    echo "  Loaded models:"
    ollama list 2>/dev/null | tail -n +2 | awk '{print "  → "$1" ("$3" "$4")"}' || echo "  (none)"
else
    fail "Ollama API NOT responding on port 11434"
    echo "  Fix: check OLLAMA_HOST=0.0.0.0:11434 in service file"
fi

echo ""
echo "  Ollama listening interface:"
OLLAMA_LISTEN=$(ss -tlnp 2>/dev/null | grep 11434 | awk '{print $4}')
if echo "$OLLAMA_LISTEN" | grep -q "0.0.0.0"; then
    ok "Ollama listening on 0.0.0.0:11434 (accessible from Docker)"
elif echo "$OLLAMA_LISTEN" | grep -q "127.0.0.1"; then
    fail "Ollama listening on 127.0.0.1 only — Docker containers cannot reach it"
    echo "  Fix: add Environment=\"OLLAMA_HOST=0.0.0.0:11434\" to service file"
else
    warn "Ollama listener: $OLLAMA_LISTEN"
fi

# GPU check
echo ""
if command -v nvidia-smi &>/dev/null; then
    echo "  GPU info:"
    nvidia-smi --query-gpu=name,memory.used,memory.free,utilization.gpu \
        --format=csv,noheader 2>/dev/null | while read -r line; do
        echo "  → $line"
    done
    if nvidia-smi &>/dev/null; then
        ok "NVIDIA GPU detected — Ollama should use GPU"
    fi
else
    warn "nvidia-smi not found — Ollama may be running on CPU only (slow)"
fi

# =============================================================================
header "PR AGENT"
# =============================================================================

if docker inspect pr-agent &>/dev/null; then
    ok "PR Agent container exists"
else
    fail "PR Agent container NOT found"
    echo "  Fix: cd pr-agent && docker compose up -d"
fi

if docker ps | grep -q pr-agent; then
    ok "PR Agent container: running"
else
    fail "PR Agent container: NOT running"
    echo "  Logs: docker logs pr-agent --tail 30"
fi

echo ""
echo "  PR Agent environment (secrets hidden):"
docker inspect pr-agent 2>/dev/null | \
    python3 -c "
import sys, json
try:
    data = json.load(sys.stdin)
    envs = data[0]['Config']['Env']
    hide = ['TOKEN','SECRET','KEY','PASSWORD']
    for e in envs:
        if any(h in e for h in hide):
            k = e.split('=')[0]
            print(f'  → {k}=***HIDDEN***')
        elif '=' in e and any(x in e for x in ['GITEA','CONFIG','OPENAI','MODEL']):
            print(f'  → {e}')
except Exception as ex:
    print(f'  Could not parse: {ex}')
" 2>/dev/null || echo "  Could not read container config"

echo ""
HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" --max-time 5 http://localhost:3001/ 2>/dev/null)
if [[ "$HTTP_CODE" != "000" ]]; then
    ok "PR Agent port 3001 reachable (HTTP $HTTP_CODE)"
else
    fail "PR Agent port 3001 NOT reachable"
    echo "  Fix: check container is running and port mapping in docker-compose.yml"
fi

# Test PR Agent → Ollama
echo ""
echo -n "  PR Agent → Ollama: "
if docker exec pr-agent curl -sf --max-time 5 \
    http://host.docker.internal:11434/api/tags > /dev/null 2>&1; then
    ok "reachable"
else
    fail "NOT reachable"
    echo "  Fix: ensure extra_hosts: host.docker.internal:host-gateway is in docker-compose.yml"
    echo "  Fix: ensure OLLAMA_HOST=0.0.0.0:11434 in Ollama service file"
fi

# Test PR Agent → Gitea
echo -n "  PR Agent → Gitea ($GITEA_IP): "
if docker exec pr-agent curl -sf --max-time 5 \
    http://$GITEA_IP:3000 > /dev/null 2>&1; then
    ok "reachable"
else
    fail "NOT reachable"
    echo "  Fix: check GITEA__URL in docker-compose.yml uses Server A's real IP"
    echo "  Fix: check firewall on Server A allows port 3000 from Server B"
fi

# =============================================================================
header "OPEN WEBUI"
# =============================================================================

if docker ps | grep -q open-webui; then
    ok "Open WebUI container: running"
else
    fail "Open WebUI container: NOT running"
    echo "  Fix: cd openwebui && docker compose up -d"
fi

HTTP_WEBUI=$(curl -s -o /dev/null -w "%{http_code}" --max-time 5 http://localhost:8080/health 2>/dev/null)
if [[ "$HTTP_WEBUI" == "200" ]]; then
    ok "Open WebUI port 8080 responding (HTTP 200)"
else
    fail "Open WebUI port 8080 not responding (HTTP $HTTP_WEBUI)"
fi

echo -n "  Open WebUI → Ollama: "
if docker exec open-webui curl -sf --max-time 5 \
    http://host.docker.internal:11434/api/tags > /dev/null 2>&1; then
    ok "reachable"
else
    fail "NOT reachable"
    echo "  Fix: check OLLAMA_BASE_URL=http://host.docker.internal:11434 in docker-compose.yml"
fi

# =============================================================================
header "NETWORK & FIREWALL"
# =============================================================================

echo "  Listening ports relevant to this stack:"
ss -tlnp 2>/dev/null | grep -E "3000|3001|8080|11434" | \
    awk '{print "  → "$4" "$1}' | sort -u || echo "  (none found)"

echo ""
echo "  UFW firewall rules:"
if sudo ufw status 2>/dev/null | grep -q "active"; then
    sudo ufw status 2>/dev/null | grep -E "3001|8080|11434|ALLOW" | \
        awk '{print "  → "$0}' | head -15
    echo ""
    MISSING_3001=$(sudo ufw status | grep -c "3001" || true)
    if [[ "$MISSING_3001" -eq 0 ]]; then
        warn "Port 3001 not explicitly allowed in UFW"
        echo "  Fix: sudo ufw allow 3001/tcp"
    fi
else
    warn "UFW not active or not installed — ports may be open or blocked by iptables"
fi

echo ""
echo "  Gitea server ($GITEA_IP) reachability from Server B:"
if curl -sf --max-time 5 http://$GITEA_IP:3000 > /dev/null 2>&1; then
    ok "Can reach Gitea at $GITEA_IP:3000"
else
    fail "Cannot reach Gitea at $GITEA_IP:3000"
    echo "  Fix: check firewall on Server A, correct IP, Gitea service running"
fi

# =============================================================================
header "GITEA CONFIG CHECK (if running locally)"
# =============================================================================

GITEA_INI=""
for path in /etc/gitea/app.ini /var/lib/gitea/custom/conf/app.ini \
            /home/git/gitea/custom/conf/app.ini /opt/gitea/custom/conf/app.ini; do
    if [[ -f "$path" ]]; then
        GITEA_INI="$path"
        break
    fi
done

if [[ -n "$GITEA_INI" ]]; then
    ok "Found Gitea app.ini at: $GITEA_INI"
    echo ""
    echo "  Webhook section:"
    grep -A5 "\[webhook\]" "$GITEA_INI" 2>/dev/null | awk '{print "  "$0}' || \
        warn "[webhook] section not found — webhooks to local IPs will be blocked"
    echo ""
    ALLOWED=$(grep -i "ALLOWED_HOST_LIST" "$GITEA_INI" 2>/dev/null)
    if [[ -n "$ALLOWED" ]]; then
        ok "ALLOWED_HOST_LIST is set: $ALLOWED"
    else
        fail "ALLOWED_HOST_LIST not set in app.ini"
        echo "  Fix: add to [webhook] section:"
        echo "       ALLOWED_HOST_LIST = private"
        echo "  Then: sudo systemctl restart gitea"
    fi
else
    warn "Gitea app.ini not found locally (expected if Gitea is on Server A)"
fi

# =============================================================================
header "WEBHOOK CONNECTIVITY TEST"
# =============================================================================

echo "  Simulating a webhook call from Server B to PR Agent:"
WEBHOOK_RESPONSE=$(curl -s -o /dev/null -w "%{http_code}" \
    --max-time 10 \
    -X POST \
    -H "Content-Type: application/json" \
    -H "X-Gitea-Event: ping" \
    -d '{"zen":"Gitea PR Agent test ping"}' \
    http://localhost:3001/api/v1/gitea_webhooks 2>/dev/null)

if [[ "$WEBHOOK_RESPONSE" == "200" ]]; then
    ok "Webhook endpoint responded HTTP 200 ✓"
elif [[ "$WEBHOOK_RESPONSE" == "403" || "$WEBHOOK_RESPONSE" == "401" ]]; then
    warn "Webhook endpoint returned HTTP $WEBHOOK_RESPONSE — likely secret mismatch"
    echo "  This is normal for a test ping without proper HMAC signature"
elif [[ "$WEBHOOK_RESPONSE" == "000" ]]; then
    fail "Webhook endpoint not reachable (connection refused)"
else
    warn "Webhook endpoint returned HTTP $WEBHOOK_RESPONSE"
fi

# =============================================================================
header "SUMMARY"
# =============================================================================

echo ""
echo "  If everything shows ✓ above but PR Agent still isn't reviewing PRs:"
echo "  1. Verify webhook in Gitea is set to 'Pull Request' events (not just Push)"
echo "  2. Check webhook secret matches in both Gitea and docker-compose.yml"
echo "  3. Run: docker logs pr-agent -f  then open a PR and watch output"
echo "  4. Check Gitea version: gitea --version (need 1.16.5+ for best support)"
echo ""
echo "  Share this full output when asking for help."
echo ""
