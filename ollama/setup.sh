#!/bin/bash
# =============================================================================
# Ollama Setup & Model Management Script
# Run this on Server B (AI Server)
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
header() { echo -e "\n${BLUE}══ $1 ══${NC}"; }

# =============================================================================
header "Installing Ollama"
# =============================================================================

if command -v ollama &>/dev/null; then
    warn "Ollama already installed. Skipping install."
    ollama --version
else
    log "Installing Ollama..."
    curl -fsSL https://ollama.com/install.sh | sh
    log "Ollama installed successfully."
fi

# =============================================================================
header "Configuring Systemd Service"
# =============================================================================

SERVICE_FILE="/etc/systemd/system/ollama.service"

log "Copying optimized service file..."
sudo cp "$(dirname "$0")/ollama.service" "$SERVICE_FILE"

log "Reloading systemd and restarting Ollama..."
sudo systemctl daemon-reload
sudo systemctl enable ollama
sudo systemctl restart ollama

sleep 3
sudo systemctl status ollama --no-pager
log "Ollama service configured and running."

# =============================================================================
header "Pulling Recommended Models"
# =============================================================================

# Models to pull — edit this list as needed
# Format: "model_name:tag"
MODELS=(
    "qwen2.5-coder:7b"    # Best for code review (PR Agent default)
    "qwen2.5:7b"          # Good general purpose chat
    "mistral:7b"          # Lightweight, fast responses
)

for MODEL in "${MODELS[@]}"; do
    echo ""
    log "Pulling model: $MODEL"
    ollama pull "$MODEL"
    log "Done: $MODEL"
done

# =============================================================================
header "Verifying Setup"
# =============================================================================

echo ""
log "Currently loaded models:"
ollama list

echo ""
log "Testing Ollama API..."
RESPONSE=$(curl -s http://localhost:11434/api/tags)
if echo "$RESPONSE" | grep -q "models"; then
    log "Ollama API is responding correctly."
else
    error "Ollama API not responding. Check: journalctl -u ollama -f"
fi

echo ""
log "Setup complete!"
echo ""
echo "  Ollama API:     http://localhost:11434"
echo "  Logs:           journalctl -u ollama -f"
echo "  List models:    ollama list"
echo "  Pull a model:   ollama pull <model-name>"
echo ""
