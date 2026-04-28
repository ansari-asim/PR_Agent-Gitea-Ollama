#!/bin/bash
# =============================================================================
# firewall-setup.sh — Configure UFW firewall rules for the stack
#
# Run the appropriate section on each server.
# Usage:
#   chmod +x firewall-setup.sh
#   ./firewall-setup.sh server-a    # Run on Server A (Gitea server)
#   ./firewall-setup.sh server-b    # Run on Server B (AI server)
# =============================================================================

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

ok()     { echo -e "${GREEN}[✓]${NC} $1"; }
warn()   { echo -e "${YELLOW}[!]${NC} $1"; }
header() { echo -e "\n${BLUE}══ $1 ══${NC}"; }
prompt() { echo -e "${YELLOW}[?]${NC} $1"; }

if [[ "$1" != "server-a" && "$1" != "server-b" ]]; then
    echo "Usage: $0 server-a | server-b"
    exit 1
fi

header "UFW Firewall Setup"

if ! command -v ufw &>/dev/null; then
    echo "Installing UFW..."
    sudo apt-get install -y ufw
fi

prompt "IP of your local network subnet (e.g. 192.168.1.0/24):"
read -r LAN_SUBNET

# ── Common rules for both servers ─────────────────────────────────────────

echo "Applying common rules..."

# Allow SSH — IMPORTANT: do this before enabling UFW or you'll lock yourself out
sudo ufw allow ssh
ok "SSH access allowed"

# Allow established connections
sudo ufw default deny incoming
sudo ufw default allow outgoing

# ── Server A rules ─────────────────────────────────────────────────────────

if [[ "$1" == "server-a" ]]; then

    header "Server A (Gitea) Rules"

    prompt "IP of Server B (AI server, e.g. 192.168.1.20):"
    read -r SERVER_B_IP

    # Gitea web UI — allow from LAN
    sudo ufw allow from "$LAN_SUBNET" to any port 3000 proto tcp
    ok "Port 3000 (Gitea UI) allowed from LAN"

    # Gitea SSH — allow from LAN
    sudo ufw allow from "$LAN_SUBNET" to any port 2222 proto tcp
    ok "Port 2222 (Gitea SSH) allowed from LAN"

    # Allow Server B to POST review comments back to Gitea API
    sudo ufw allow from "$SERVER_B_IP" to any port 3000 proto tcp
    ok "Port 3000 allowed from Server B ($SERVER_B_IP) for PR Agent callbacks"

    echo ""
    echo "  Server A rules summary:"
    echo "  - Port 22   : SSH (all)"
    echo "  - Port 3000 : Gitea (LAN + Server B)"
    echo "  - Port 2222 : Gitea SSH (LAN)"
fi

# ── Server B rules ─────────────────────────────────────────────────────────

if [[ "$1" == "server-b" ]]; then

    header "Server B (AI Server) Rules"

    prompt "IP of Server A (Gitea server, e.g. 192.168.1.10):"
    read -r SERVER_A_IP

    # PR Agent webhook receiver — only allow from Gitea server
    sudo ufw allow from "$SERVER_A_IP" to any port 3001 proto tcp
    ok "Port 3001 (PR Agent) allowed from Gitea server ($SERVER_A_IP)"

    # Open WebUI — allow from LAN
    sudo ufw allow from "$LAN_SUBNET" to any port 8080 proto tcp
    ok "Port 8080 (Open WebUI) allowed from LAN"

    # Ollama — only allow from localhost and Docker subnet (NOT external)
    # Ollama should never be exposed to the network directly
    sudo ufw allow from 172.16.0.0/12 to any port 11434 proto tcp
    ok "Port 11434 (Ollama) allowed from Docker subnet only"
    sudo ufw allow from 127.0.0.1 to any port 11434 proto tcp
    ok "Port 11434 (Ollama) allowed from localhost"

    echo ""
    warn "Port 11434 (Ollama) is NOT exposed to LAN — this is intentional"
    echo "  Users access Ollama only through Open WebUI"

    echo ""
    echo "  Server B rules summary:"
    echo "  - Port 22    : SSH (all)"
    echo "  - Port 3001  : PR Agent (Server A only)"
    echo "  - Port 8080  : Open WebUI (LAN)"
    echo "  - Port 11434 : Ollama (localhost + Docker only)"
fi

# ── Enable UFW ─────────────────────────────────────────────────────────────

header "Enabling UFW"

echo ""
warn "About to enable UFW. Make sure port 22 (SSH) is allowed or you'll be locked out."
prompt "Proceed? (y/n)"
read -r CONFIRM

if [[ "$CONFIRM" == "y" ]]; then
    sudo ufw --force enable
    ok "UFW enabled"
    echo ""
    echo "  Current rules:"
    sudo ufw status verbose
else
    warn "UFW NOT enabled — rules are saved but not active"
    echo "  To enable later: sudo ufw enable"
fi
