# 🤖 PR Agent + Gitea + Ollama — Local AI Code Review Stack

A fully self-hosted, privacy-first AI code review system. No cloud. No API keys. No data leaving your network.

---

## 📋 Table of Contents

- [What This Does](#-what-this-does)
- [Architecture](#-architecture)
- [How PR Agent Works](#-how-pr-agent-works)
- [Prerequisites](#-prerequisites)
- [Server A — Gitea Setup](#-server-a--gitea-setup)
- [Server B — AI Server Setup](#-server-b--ai-server-setup)
- [Connecting Everything — Webhook Setup](#-connecting-everything--webhook-setup)
- [Testing the Full Flow](#-testing-the-full-flow)
- [Scaling to 150 Users](#-scaling-to-150-users)
- [Open WebUI Performance Tuning](#-open-webui-performance-tuning)
- [PR Agent Commands Reference](#-pr-agent-commands-reference)
- [Per-Repo Configuration](#-per-repo-configuration)
- [Ollama vs Docker — Which to Use](#-ollama-vs-docker--which-to-use)
- [Troubleshooting](#-troubleshooting)
- [File Reference](#-file-reference)

---

## 🎯 What This Does

| Component | What it is | Where it runs |
|-----------|-----------|---------------|
| **Gitea** | Self-hosted Git server (like GitHub) | Server A |
| **PR Agent** | AI bot that reviews Pull Requests automatically | Server B |
| **Ollama** | Runs LLM models locally (no GPU cloud needed) | Server B |
| **Open WebUI** | Chat interface for your Ollama models | Server B |

When a developer opens a Pull Request on Gitea, PR Agent automatically reviews it using your local Ollama model and posts feedback as a comment — all within your local network.

---

## 🏗 Architecture

```
╔══════════════════════════╗        ╔══════════════════════════════════════╗
║   Server A (Gitea)       ║        ║   Server B (AI Server)               ║
║   192.168.1.10           ║        ║   192.168.1.20                       ║
║                          ║        ║                                      ║
║  ┌──────────────────┐    ║        ║  ┌─────────────┐  ┌──────────────┐  ║
║  │  Gitea  :3000    │    ║        ║  │   Ollama    │  │  Open WebUI  │  ║
║  │                  │────╬────────╬─▶│  :11434     │  │  :8080       │  ║
║  │  All your repos  │    ║  POST  ║  │  (systemd)  │  │  (Docker)    │  ║
║  │  150 users       │◀───╬────────╬──│             │  │              │  ║
║  └──────────────────┘    ║ review ║  └──────┬──────┘  └──────────────┘  ║
║                          ║comment ║         │ serves                     ║
╚══════════════════════════╝        ║  ┌──────▼──────┐                    ║
                                    ║  │  PR Agent   │                    ║
                                    ║  │  :3001      │                    ║
                                    ║  │  (Docker)   │                    ║
                                    ║  └─────────────┘                    ║
                                    ╚══════════════════════════════════════╝
```

**Key point:** Open WebUI and PR Agent both use the same Ollama instance independently. They don't conflict. Open WebUI shows all your models. PR Agent uses only the one model you configure for it.

---

## 🔄 How PR Agent Works

> **Important:** PR Agent does NOT auto-create Pull Requests. Developers still open PRs manually. PR Agent automatically *reviews* them.

```
1. Developer pushes a branch to Gitea
2. Developer opens a Pull Request in Gitea UI
3. Gitea fires a webhook → PR Agent receives it
4. PR Agent sends the code diff to Ollama
5. Ollama runs the LLM and generates a review
6. PR Agent posts the review as a comment on the PR
```

The whole process takes 30–120 seconds depending on your hardware and model size.

Developers can also trigger reviews manually by commenting on any PR:

```
/review           → Full AI code review
/describe         → Auto-generate PR title and description  
/improve          → Specific code improvement suggestions
/ask <question>   → Ask anything about the PR
```

---

## ✅ Prerequisites

**Server A (Gitea server):**
- Docker + Docker Compose  OR  bare metal Linux

**Server B (AI server):**
- Linux (Ubuntu 20.04+ recommended)
- Docker + Docker Compose
- 8GB+ RAM (16GB recommended for 7B models)
- GPU strongly recommended (NVIDIA with CUDA, or AMD with ROCm)
- Both servers on the same local network

**Check Docker is installed on Server B:**
```bash
docker --version
docker compose version
```

If not installed:
```bash
curl -fsSL https://get.docker.com | sh
sudo usermod -aG docker $USER
# Log out and back in
```

---

## 🖥 Server A — Gitea Setup

### Option 1: Docker (Recommended)

```bash
cd gitea/
# Edit docker-compose.yml first — replace 192.168.1.10 with your actual Server A IP
docker compose up -d
```

Open `http://192.168.1.10:3000` and complete the setup wizard.

### Option 2: Bare Metal

If Gitea is already installed as a systemd service, edit `/etc/gitea/app.ini` and add:

```ini
[webhook]
ALLOWED_HOST_LIST = private
DELIVER_TIMEOUT   = 30
```

Then restart: `sudo systemctl restart gitea`

> **Why this matters:** By default, Gitea blocks webhooks to private/local IPs as a security measure. Since PR Agent runs on your local network, you must explicitly allow it.

### Create the Bot User

PR Agent needs its own Gitea account to post review comments.

1. Go to `http://YOUR_GITEA_IP:3000` → Register a new user
   - Username: `pr-agent-bot`
   - Email: `bot@local.dev`
   - Password: anything secure

2. Log back in as your **admin account** → go to your repo or organization → **Settings → Collaborators** → add `pr-agent-bot` with **Write** access

3. Log in as `pr-agent-bot` → **User Settings → Applications → Generate New Token**
   - Name: `pr-agent`
   - Permissions: Issues + Repository (or all)
   - **Copy the token — you only see it once**

4. Generate a webhook secret (a shared password between Gitea and PR Agent):
```bash
python3 -c "import secrets; print(secrets.token_hex(20))"
# Save this output — you'll use it in both PR Agent config and Gitea webhook
```

---

## 🤖 Server B — AI Server Setup

### Step 1 — Install and Configure Ollama

```bash
# Install Ollama
curl -fsSL https://ollama.com/install.sh | sh

# Apply the optimized systemd service config
sudo cp ollama/ollama.service /etc/systemd/system/ollama.service
sudo systemctl daemon-reload
sudo systemctl restart ollama
```

**What the optimized config does:**

| Setting | Value | Effect |
|---------|-------|--------|
| `OLLAMA_NUM_PARALLEL` | 4 | Serve 4 users simultaneously |
| `OLLAMA_MAX_QUEUE` | 100 | Queue up to 100 waiting requests |
| `OLLAMA_KEEP_ALIVE` | -1 | Keep model in memory forever (no cold-start delay) |
| `OLLAMA_FLASH_ATTENTION` | 1 | Faster inference, less VRAM |
| `OLLAMA_HOST` | 0.0.0.0:11434 | Accept connections from Docker containers |

**Pull your models:**
```bash
ollama pull qwen2.5-coder:7b   # Best for code review (PR Agent)
ollama pull qwen2.5:7b         # Good general chat (Open WebUI)
ollama pull mistral:7b         # Lightweight, fast responses

# Verify:
ollama list
```

### Step 2 — Deploy PR Agent

Edit `pr-agent/docker-compose.yml` and fill in these values:

```yaml
- GITEA__URL=http://192.168.1.10:3000            # ← Server A's IP
- GITEA__PERSONAL_ACCESS_TOKEN=YOUR_TOKEN_HERE   # ← Bot token from Gitea
- GITEA__WEBHOOK_SECRET=YOUR_SECRET_HERE         # ← Webhook secret you generated
- CONFIG__MODEL=openai/qwen2.5-coder:7b          # ← Must match `ollama list` output
```

> **Model name format:** Always prefix with `openai/` — e.g. if `ollama list` shows `qwen2.5-coder:7b`, set `CONFIG__MODEL=openai/qwen2.5-coder:7b`. This is because PR Agent talks to Ollama through its OpenAI-compatible API endpoint.

Then deploy:
```bash
cd pr-agent/
docker compose up -d
docker logs pr-agent -f   # Should show: Uvicorn running on http://0.0.0.0:3001
```

### Step 3 — Deploy Open WebUI

```bash
cd openwebui/
docker compose up -d
# Access at http://192.168.1.20:8080
# First user to register becomes admin
```

Open WebUI connects to Ollama independently and shows **all your models**. PR Agent uses only the one model you specified. They don't interfere with each other.

### Step 4 — Quick Setup Script (Alternative)

Instead of the manual steps above, you can run the interactive setup script:

```bash
chmod +x scripts/setup-server-b.sh
./scripts/setup-server-b.sh
```

---

## 🔗 Connecting Everything — Webhook Setup

### Option A: Org-Level Webhook (Recommended for 150 users)

Create a **Gitea Organization**, add all repos to it, then add **one webhook** that covers every repo automatically — including new repos you create later.

**Using the script:**
```bash
chmod +x scripts/setup-gitea-webhook.sh
./scripts/setup-gitea-webhook.sh
```

**Manually via Gitea UI:**
1. Go to your org → **Settings → Webhooks → Add Webhook → Gitea**
2. Fill in:

| Field | Value |
|-------|-------|
| Target URL | `http://192.168.1.20:3001/api/v1/gitea_webhooks` |
| Content Type | `application/json` |
| Secret | your webhook secret |
| Trigger Events | Pull Request + Pull Request Comment |

3. Click **Add Webhook → Test Delivery** — should return HTTP 200 ✅

### Option B: Repo-Level Webhook

Same settings as above but go to individual **repo → Settings → Webhooks**. You'd need to repeat this for every repo, so org-level is strongly preferred.

---

## 🧪 Testing the Full Flow

```bash
# 1. Check all services are healthy
chmod +x scripts/health-check.sh
./scripts/health-check.sh

# 2. Create a test repo in Gitea, make a branch, push some code
git checkout -b test/pr-agent-test
echo "def hello(): pass" > test.py
git add . && git commit -m "Test PR Agent"
git push origin test/pr-agent-test

# 3. Open a Pull Request in Gitea UI

# 4. Watch PR Agent logs
docker logs pr-agent -f

# 5. Within 30-120 seconds, PR Agent posts a review comment on the PR
```

---

## 👥 Scaling to 150 Users

### The Problem

With 150 users, you'll have multiple PRs opened around the same time (sprint end, morning standup). By default, Ollama handles one request at a time, so requests queue up.

### Solution 1 — Ollama Parallel Processing (Do This First)

Already configured in `ollama/ollama.service`:
```ini
Environment="OLLAMA_NUM_PARALLEL=4"
Environment="OLLAMA_MAX_QUEUE=100"
```

Tune `OLLAMA_NUM_PARALLEL` based on your VRAM:

| VRAM | Recommended parallel |
|------|---------------------|
| 8 GB | 2 |
| 16 GB | 4 |
| 24 GB | 6 |
| 48 GB+ | 8+ |

### Solution 2 — Multiple PR Agent Workers + Load Balancer

For higher throughput, run two PR Agent workers behind Nginx:

```bash
cd pr-agent/
# Edit docker-compose.scaled.yml with your values (same as docker-compose.yml)
docker compose -f docker-compose.scaled.yml up -d
```

Gitea's webhook still points to one URL (`http://192.168.1.20:3001`) — Nginx distributes requests between the two PR Agent workers.

### Solution 3 — Org-Level Webhook

Use a Gitea Organization with one webhook instead of per-repo webhooks. Covers all 150 users' repos automatically. See [Connecting Everything](#-connecting-everything--webhook-setup).

### Solution 4 — Per-Team Config

Each repo can have a custom `.pr_agent.toml` file with different review styles:

```toml
# For a strict team:
[pr_reviewer]
extra_instructions = "Be strict. Flag missing tests and security issues."

# For a junior dev team:
[pr_reviewer]
extra_instructions = "Be encouraging. Explain issues clearly for beginners."
```

See `pr-agent/.pr_agent.toml` for a full example.

---

## ⚡ Open WebUI Performance Tuning

If Open WebUI feels slow for your 150 users, apply these fixes in order:

### Fix 1 — Ollama Parallel + Keep Alive (Biggest Impact)

Already in `ollama/ollama.service`. Just apply the service file and restart:
```bash
sudo cp ollama/ollama.service /etc/systemd/system/ollama.service
sudo systemctl daemon-reload && sudo systemctl restart ollama
```

### Fix 2 — Use the Right Model Size

```
Response speed on RTX 3090 (24GB VRAM):

3B  model  →  ~80 tok/s   → feels instant
7B  model  →  ~40 tok/s   → very fast  ✅ recommended default
14B model  →  ~20 tok/s   → acceptable
32B model  →  ~8  tok/s   → slow for 150 users
70B model  →  ~3  tok/s   → painful
```

Set a fast default in Open WebUI: **Admin Panel → Settings → Models → Default Model** → pick a 7B model.

### Fix 3 — Model Quantization

Pull quantized models for faster speed with minimal quality loss:
```bash
ollama pull qwen2.5:7b-instruct-q4_K_M   # Fast, good quality
# instead of the larger q8 version
```

### Fix 4 — Nginx Reverse Proxy (Optional)

For production use, put Nginx in front of Open WebUI for connection pooling and proper WebSocket handling. See `nginx/openwebui.conf`.

```bash
sudo cp nginx/openwebui.conf /etc/nginx/conf.d/
sudo nginx -t && sudo systemctl reload nginx
```

### Fix 5 — Admin Settings in Open WebUI

Go to **Admin Panel** and:
- Set default model to a fast 7B model
- Restrict regular users from selecting huge models
- Disable Web Search (requires external APIs)
- Disable RAG if not using document chat (saves resources)

---

## 📖 PR Agent Commands Reference

Post these as comments on any Pull Request in Gitea:

| Command | What it does |
|---------|-------------|
| `/review` | Full code review — issues, suggestions, score |
| `/describe` | Auto-generates PR title and description |
| `/improve` | Specific code improvement suggestions with diffs |
| `/ask <question>` | Ask anything about the PR code |
| `/review --pr_reviewer.extra_instructions="focus on security"` | Review with custom instructions |

Auto-triggered commands (configured in `.pr_agent.toml` or docker-compose env):
```yaml
- GITEA__PR_COMMANDS=/describe,/review
```

---

## ⚙️ Per-Repo Configuration

Create a `.pr_agent.toml` file at the root of any repo to customize PR Agent behavior for that specific repo. The file must be on the default branch before a PR is opened.

```toml
[pr_reviewer]
extra_instructions = "Focus on security and performance."
require_score_review = true
num_code_suggestions = 3

[gitea]
pr_commands = ["/describe", "/review"]
```

See `pr-agent/.pr_agent.toml` for all available options with comments.

---

## 🐳 Ollama vs Docker — Which to Use

**TL;DR: Keep Ollama as a systemd service. Don't move it to Docker.**

| | Systemd Service | Docker Container |
|---|---|---|
| **GPU access** | ✅ Automatic, zero config | ⚠️ Requires `nvidia-container-toolkit` + extra flags |
| **Simplicity** | ✅ Just works | Requires more setup |
| **Performance** | ✅ Native speed | Minimal overhead, same speed |
| **Portability** | Tied to OS | Compose file works anywhere |
| **Logs** | `journalctl -u ollama` | `docker logs ollama` |
| **Updates** | Re-run install script | `docker pull ollama/ollama` |

**Use Docker for Ollama only if** you're managing multiple identical servers and want reproducible deployments. For a single homelab machine, systemd is simpler and GPU access works out of the box.

---

## 🔧 Troubleshooting

> **Full troubleshooting guide:** See [`troubleshooting/TROUBLESHOOTING.md`](troubleshooting/TROUBLESHOOTING.md) — covers every possible error across all components with exact fixes.

### Run the Diagnostic Script First

When something isn't working, always start here:

```bash
chmod +x scripts/diagnose.sh
./scripts/diagnose.sh 192.168.1.10    # pass your Gitea server IP
```

This checks every service, every connection, every config setting and tells you exactly what's broken.

---

### Most Common Issues — Quick Reference

#### ❌ Webhook delivery history shows nothing (not even failed attempts)

**Cause:** Gitea is not even trying to send the webhook.

```bash
# 1. Check webhook event types in Gitea:
#    repo → Settings → Webhooks → Edit
#    Must have: ✅ Pull Request Events (NOT just Push)
#               ✅ Active checkbox ticked

# 2. Check ALLOWED_HOST_LIST in app.ini on Server A:
sudo grep -r "ALLOWED_HOST" /etc/gitea/ /var/lib/gitea/ 2>/dev/null

# If missing, add to [webhook] section and restart:
# ALLOWED_HOST_LIST = private
sudo systemctl restart gitea

# 3. Check Gitea version — versions below 1.16.5 have delivery history bug:
gitea --version
# If old, upgrade: scripts/gitea-upgrade.sh
```

#### ❌ Webhook shows grey indicator

**Cause:** Gitea sent the webhook but got no response (timeout or connection refused).

```bash
# From Server A — test if PR Agent is reachable:
curl -v http://192.168.1.20:3001/api/v1/gitea_webhooks

# If connection refused — open firewall on Server B:
sudo ufw allow from 192.168.1.10 to any port 3001

# If timeout — increase in app.ini:
# DELIVER_TIMEOUT = 60
```

#### ❌ Webhook shows red (401 or 403)

**Cause:** Webhook secret mismatch between Gitea and PR Agent.

```bash
# Generate a fresh clean secret:
python3 -c "import secrets; print(secrets.token_hex(20))"

# 1. Update Gitea: repo → Settings → Webhooks → Edit → Secret field
# 2. Update PR Agent docker-compose.yml: GITEA__WEBHOOK_SECRET=new_secret
# 3. Restart: docker compose down && docker compose up -d

# Debug the full webhook chain:
chmod +x scripts/webhook-debug.sh && ./scripts/webhook-debug.sh
```

#### ❌ PR Agent receives webhook but posts no comment

```bash
# Check logs while opening a PR:
docker logs pr-agent -f

# Most common causes:
# A) Model name wrong format:
#    Wrong:  CONFIG__MODEL=qwen2.5-coder:7b
#    Right:  CONFIG__MODEL=openai/qwen2.5-coder:7b

# B) Ollama not reachable from container:
docker exec pr-agent curl http://host.docker.internal:11434/api/tags

# C) Bot user has no write access to repo:
#    repo → Settings → Collaborators → pr-agent-bot → Write role

# D) Token belongs to admin not bot user — regenerate:
chmod +x scripts/verify-token.sh && ./scripts/verify-token.sh
```

#### ❌ Ollama not accessible from Docker containers

```bash
# Ollama must listen on 0.0.0.0, not 127.0.0.1
ss -tlnp | grep 11434
# Must show: 0.0.0.0:11434

# Fix — add to /etc/systemd/system/ollama.service:
# Environment="OLLAMA_HOST=0.0.0.0:11434"
sudo systemctl daemon-reload && sudo systemctl restart ollama

# Also ensure extra_hosts is in docker-compose.yml:
# extra_hosts:
#   - "host.docker.internal:host-gateway"
```

#### ❌ app.ini changes not taking effect

```bash
# Find the REAL app.ini location Gitea is using:
sudo systemctl cat gitea | grep -iE "workingdir|execstart|\-c"

# Always restart after changes:
sudo systemctl restart gitea
sudo systemctl status gitea    # confirm it started

# Section names are lowercase — [webhook] not [Webhook]
```

#### ❌ Gitea version too old — webhooks broken

```bash
gitea --version
# Need 1.16.5+ for delivery history, 1.17+ recommended

# Safe upgrade (backs up first):
chmod +x scripts/gitea-upgrade.sh
./scripts/gitea-upgrade.sh
```

---

### Firewall Setup

```bash
# Interactive firewall configuration for both servers:
chmod +x scripts/firewall-setup.sh

# Run on Server A (Gitea):
./scripts/firewall-setup.sh server-a

# Run on Server B (AI server):
./scripts/firewall-setup.sh server-b
```

---

## 📁 File Reference

```
pr-agent-gitea-ollama/
│
├── README.md                            ← You are here
│
├── ollama/
│   ├── ollama.service                   ← Optimized systemd service file
│   │                                      Copy to /etc/systemd/system/ollama.service
│   └── setup.sh                         ← Install Ollama + pull models automatically
│
├── gitea/
│   ├── docker-compose.yml               ← Gitea via Docker (Server A)
│   └── app.ini                          ← Gitea config for bare metal installs
│                                          Includes all webhook settings + version notes
│
├── pr-agent/
│   ├── docker-compose.yml               ← PR Agent single instance (Server B)
│   ├── docker-compose.scaled.yml        ← 2 workers + Nginx load balancer (150+ users)
│   ├── nginx.conf                       ← Nginx config for scaled PR Agent setup
│   └── .pr_agent.toml                   ← Per-repo config template (put in each repo root)
│
├── openwebui/
│   └── docker-compose.yml               ← Open WebUI with performance tuning
│
├── nginx/
│   └── openwebui.conf                   ← Nginx reverse proxy for Open WebUI
│
├── troubleshooting/
│   └── TROUBLESHOOTING.md               ← Every possible error with exact fixes
│                                          Covers: Gitea, Ollama, PR Agent, Docker,
│                                          Network, Tokens, Versions, Performance
│
└── scripts/
    ├── setup-server-b.sh                ← Interactive setup — asks your config, does everything
    ├── setup-gitea-webhook.sh           ← Creates org-level webhook via Gitea API
    ├── health-check.sh                  ← Verify all services are up and connected
    ├── diagnose.sh                      ← Full diagnostic — run this when stuck
    ├── webhook-debug.sh                 ← Simulate Gitea webhook to test PR Agent directly
    ├── verify-token.sh                  ← Check Gitea bot token has correct permissions
    ├── firewall-setup.sh                ← Configure UFW rules for both servers
    └── gitea-upgrade.sh                 ← Safely upgrade Gitea with backup + rollback
```

---

## 🚀 Quick Start Summary

```bash
# SERVER A — Start Gitea
cd gitea && docker compose up -d

# SERVER B — Install Ollama
curl -fsSL https://ollama.com/install.sh | sh
sudo cp ollama/ollama.service /etc/systemd/system/ollama.service
sudo systemctl daemon-reload && sudo systemctl restart ollama
ollama pull qwen2.5-coder:7b

# SERVER B — Start PR Agent (edit docker-compose.yml with your values first)
cd pr-agent && docker compose up -d

# SERVER B — Start Open WebUI
cd openwebui && docker compose up -d

# GITEA — Add org-level webhook
./scripts/setup-gitea-webhook.sh

# VERIFY
./scripts/health-check.sh
```

---

## 📄 License

MIT — use freely, modify as needed.
