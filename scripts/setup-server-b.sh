#!/bin/bash
# =============================================================================
# Server B Setup Script — AI Server
# Sets up: Ollama (systemd) + PR Agent (Docker) + Open WebUI (Docker)
#
# Usage:
#   chmod +x setup-server-b.sh
#   ./setup-server-b.sh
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
header() { echo -e "\n${BLUE}════════════════════════════════${NC}"; echo -e "${BLUE} $1${NC}"; echo -e "${BLUE}════════════════════════════════${NC}"; }
prompt() { echo -e "${YELLOW}[?]${NC} $1"; }

# ── Collect config from user ──────────────────────────────────────────────────

header "Configuration"

prompt "Enter Server A (Gitea) IP address:"
read -r GITEA_IP

prompt "Enter your Gitea bot token (from pr-agent-bot user):"
read -r GITEA_TOKEN

prompt "Enter your webhook secret (random string):"
read -r WEBHOOK_SECRET

prompt "Enter the Ollama model to use for PR Agent (e.g. qwen2.5-coder:7b):"
read -r PR_AGENT_MODEL

echo ""
echo "  Gitea IP:        $GITEA_IP"
echo "  PR Agent Model:  $PR_AGENT_MODEL"
echo ""
prompt "Proceed? (y/n)"
read -r CONFIRM
[[ "$CONFIRM" != "y" ]] && echo "Aborted." && exit 0

# ── Install Docker ────────────────────────────────────────────────────────────

header "Installing Docker"

if command -v docker &>/dev/null; then
    warn "Docker already installed."
    docker --version
else
    log "Installing Docker..."
    curl -fsSL https://get.docker.com | sh
    sudo usermod -aG docker "$USER"
    log "Docker installed. You may need to log out and back in for group changes."
fi

if ! command -v docker-compose &>/dev/null && ! docker compose version &>/dev/null 2>&1; then
    log "Installing Docker Compose plugin..."
    sudo apt-get install -y docker-compose-plugin
fi

# ── Install Ollama ────────────────────────────────────────────────────────────

header "Installing Ollama"

if command -v ollama &>/dev/null; then
    warn "Ollama already installed."
else
    log "Installing Ollama..."
    curl -fsSL https://ollama.com/install.sh | sh
fi

# Apply optimized service config
log "Applying optimized Ollama systemd config..."
sudo cp ollama/ollama.service /etc/systemd/system/ollama.service
sudo systemctl daemon-reload
sudo systemctl enable ollama
sudo systemctl restart ollama
sleep 3
log "Ollama service running."

# Pull PR Agent model
log "Pulling model: $PR_AGENT_MODEL"
ollama pull "$PR_AGENT_MODEL"

# ── Deploy PR Agent ───────────────────────────────────────────────────────────

header "Deploying PR Agent"

# Substitute variables into compose file
sed \
    -e "s|192.168.1.10|$GITEA_IP|g" \
    -e "s|YOUR_GITEA_BOT_TOKEN_HERE|$GITEA_TOKEN|g" \
    -e "s|YOUR_WEBHOOK_SECRET_HERE|$WEBHOOK_SECRET|g" \
    -e "s|openai/qwen2.5-coder:7b|openai/$PR_AGENT_MODEL|g" \
    pr-agent/docker-compose.yml > /tmp/pr-agent-compose.yml

docker compose -f /tmp/pr-agent-compose.yml up -d
sleep 5

if docker ps | grep -q pr-agent; then
    log "PR Agent is running on port 3001."
else
    error "PR Agent failed to start. Check: docker logs pr-agent"
fi

# ── Deploy Open WebUI ─────────────────────────────────────────────────────────

header "Deploying Open WebUI"

docker compose -f openwebui/docker-compose.yml up -d
sleep 5

if docker ps | grep -q open-webui; then
    log "Open WebUI is running on port 8080."
else
    error "Open WebUI failed to start. Check: docker logs open-webui"
fi

# ── Summary ───────────────────────────────────────────────────────────────────

SERVER_IP=$(hostname -I | awk '{print $1}')

header "Setup Complete!"
echo ""
echo "  Services running on Server B ($SERVER_IP):"
echo ""
echo "  Ollama       →  http://$SERVER_IP:11434  (systemd service)"
echo "  PR Agent     →  http://$SERVER_IP:3001   (Docker)"
echo "  Open WebUI   →  http://$SERVER_IP:8080   (Docker)"
echo ""
echo "  Next steps:"
echo "  1. Go to Gitea on Server A ($GITEA_IP:3000)"
echo "  2. Create org-level webhook:"
echo "     URL:    http://$SERVER_IP:3001/api/v1/gitea_webhooks"
echo "     Secret: $WEBHOOK_SECRET"
echo "     Events: Pull Request + Comments"
echo ""
echo "  Useful commands:"
echo "    docker logs pr-agent -f      # PR Agent logs"
echo "    docker logs open-webui -f    # Open WebUI logs"
echo "    journalctl -u ollama -f      # Ollama logs"
echo "    ollama list                  # List models"
echo ""
