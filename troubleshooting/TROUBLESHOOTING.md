# Complete Troubleshooting Guide
# Every Possible Error — From Minute to Major

This document covers every error you can hit while deploying the
PR Agent + Gitea + Ollama stack, organized by component.

---

## Table of Contents

1. [Gitea Issues](#1-gitea-issues)
2. [Ollama Issues](#2-ollama-issues)
3. [PR Agent Issues](#3-pr-agent-issues)
4. [Webhook Issues](#4-webhook-issues)
5. [Open WebUI Issues](#5-open-webui-issues)
6. [Docker Issues](#6-docker-issues)
7. [Network & Firewall Issues](#7-network--firewall-issues)
8. [Cross-Server Issues](#8-cross-server-issues)
9. [Model & LLM Issues](#9-model--llm-issues)
10. [Permission & Token Issues](#10-permission--token-issues)
11. [Version Compatibility Issues](#11-version-compatibility-issues)
12. [Performance Issues](#12-performance-issues)
13. [Quick Diagnostic Script](#13-quick-diagnostic-script)

---

## 1. Gitea Issues

---

### 1.1 Webhook Never Fires — Nothing in Delivery History

**Symptom:** You open a PR, check webhook delivery history — completely empty. No attempts shown.

**Causes and fixes:**

**A) Wrong event types selected on webhook**
```
Fix: Repo → Settings → Webhooks → Edit webhook
     Enable: ✅ Pull Request Events
             ✅ Pull Request Comment Events
     NOT just "Push" events — push events don't fire on PR open
```

**B) Webhook is inactive**
```
Fix: Repo → Settings → Webhooks → Edit
     Make sure "Active" checkbox is ticked ✅
```

**C) app.ini change not applied / wrong file location**
```bash
# Find the REAL app.ini Gitea is using
sudo systemctl cat gitea | grep -i "workingdir\|execstart\|\-c"
sudo systemctl show gitea | grep WorkingDirectory

# Common locations:
/etc/gitea/app.ini
/var/lib/gitea/custom/conf/app.ini
/home/git/gitea/custom/conf/app.ini
/opt/gitea/custom/conf/app.ini

# After finding and editing the correct file, always restart:
sudo systemctl restart gitea

# Verify restart applied:
sudo systemctl status gitea
```

**D) Gitea version below 1.15 — ALLOWED_HOST_LIST not supported**
```bash
gitea --version

# If below 1.15, use wildcard instead:
[webhook]
ALLOWED_HOST_LIST = *
# Then upgrade Gitea (see section 11)
```

**E) Delivery history UI bug (Gitea 1.15.x – 1.16.4)**
```
Known bug: history stays blank even when webhook fires.
Fix: Upgrade to Gitea 1.16.5+ or 1.17+
     Webhooks may actually be working — check PR Agent logs to confirm
```

---

### 1.2 Webhook Shows Grey Indicator

**Symptom:** Webhook delivery shows grey dot — not green, not red.

**Meaning:** Grey = delivery was attempted but got no response, OR delivery timed out.

```bash
# Check delivery timeout in app.ini
[webhook]
DELIVER_TIMEOUT = 30    # increase to 60 if PR Agent is slow to respond

# Click the grey delivery to see the response code
# Common grey responses:
# - Connection refused  → PR Agent not running or port closed
# - Connection timeout  → Firewall blocking
# - No response         → PR Agent crashed mid-request
```

**Fix:**
```bash
# On Server B — verify PR Agent is running and port is open
docker ps | grep pr-agent
ss -tlnp | grep 3001
sudo ufw status | grep 3001
```

---

### 1.3 Webhook Shows Red — Non-200 Response

**Symptom:** Red indicator. Click it and see HTTP 400, 401, 403, 422, 500.

| Code | Meaning | Fix |
|------|---------|-----|
| 400 | Bad request payload | Wrong webhook type — use "Gitea" not "Slack" or "Generic" |
| 401 | Unauthorized | Webhook secret mismatch |
| 403 | Forbidden | PR Agent rejecting signature |
| 422 | Unprocessable | PR Agent received it but Gitea event type unsupported |
| 500 | PR Agent crashed | Check `docker logs pr-agent` |

**For 401/403 — Secret mismatch:**
```bash
# Generate fresh secret
python3 -c "import secrets; print(secrets.token_hex(20))"

# Update Gitea webhook: Settings → Webhooks → Edit → Secret field
# Update PR Agent docker-compose.yml:
# - GITEA__WEBHOOK_SECRET=new_secret_here
docker compose down && docker compose up -d
```

---

### 1.4 Gitea Cannot Start After Editing app.ini

**Symptom:** `sudo systemctl start gitea` fails after you edited app.ini.

```bash
# Check what's wrong
sudo systemctl status gitea
sudo journalctl -u gitea -n 50

# Common causes:
# - Syntax error in app.ini (wrong indentation, missing = sign)
# - Wrong section header (e.g. [Webhook] instead of [webhook] — case sensitive!)

# Validate app.ini manually
gitea admin -c /etc/gitea/app.ini help 2>&1 | head -20
```

**Correct app.ini webhook section:**
```ini
[webhook]
ALLOWED_HOST_LIST = private
DELIVER_TIMEOUT   = 30
```
> Section names in app.ini are **lowercase and case-sensitive**.

---

### 1.5 Gitea app.ini Changes Ignored

**Symptom:** You edited app.ini but behavior doesn't change.

```bash
# Gitea might be using environment variables that OVERRIDE app.ini
# Check if Gitea service file has env vars set
sudo systemctl cat gitea | grep -i "environment\|env"

# Also check if there's a .env file
ls -la /etc/gitea/
ls -la /var/lib/gitea/

# Restart is always required after app.ini changes
sudo systemctl daemon-reload
sudo systemctl restart gitea
```

---

### 1.6 Gitea Bot Token Shows Wrong User in Logs

**Symptom:** PR Agent logs show it's posting as admin, not pr-agent-bot.

```bash
# You probably generated the token while logged in as admin
# Fix:
# 1. Log OUT of admin in Gitea browser
# 2. Log IN as pr-agent-bot
# 3. Settings → Applications → Generate New Token
# 4. Update PR Agent:
docker compose down
# Edit docker-compose.yml — update GITEA__PERSONAL_ACCESS_TOKEN
docker compose up -d
```

---

### 1.7 pr-agent-bot Cannot Post Comments

**Symptom:** PR Agent receives webhook, calls Ollama, but no comment appears on PR.

```bash
# Check PR Agent logs for API errors
docker logs pr-agent -f

# Common error: 403 Forbidden when posting comment
# Cause: pr-agent-bot doesn't have write access to the repo

# Fix: Go to repo → Settings → Collaborators
# Add pr-agent-bot with WRITE role (not just Read)

# For org repos: org → Settings → Members → pr-agent-bot → set role to Owner or Member with write
```

---

## 2. Ollama Issues

---

### 2.1 Ollama Service Fails to Start

```bash
sudo systemctl status ollama
sudo journalctl -u ollama -n 50 --no-pager

# Common errors:
```

**"address already in use"**
```bash
# Something else is using port 11434
sudo ss -tlnp | grep 11434
sudo kill -9 $(sudo lsof -t -i:11434)
sudo systemctl start ollama
```

**"permission denied"**
```bash
# ollama user doesn't exist or wrong permissions
id ollama
# If no ollama user:
sudo useradd -r -s /bin/false -m -d /usr/share/ollama ollama
sudo systemctl restart ollama
```

**"no such file or directory: /usr/local/bin/ollama"**
```bash
# Ollama not installed or installed to different path
which ollama
ls -la /usr/local/bin/ollama
# Reinstall:
curl -fsSL https://ollama.com/install.sh | sh
```

---

### 2.2 Ollama Starts But API Not Responding

```bash
# Test API
curl http://localhost:11434/api/tags

# If no response:
# Check OLLAMA_HOST — if set to 127.0.0.1, Docker can't reach it
sudo systemctl cat ollama | grep OLLAMA_HOST

# Fix: set to 0.0.0.0 in service file
Environment="OLLAMA_HOST=0.0.0.0:11434"
sudo systemctl daemon-reload && sudo systemctl restart ollama
```

---

### 2.3 Ollama Not Accessible from Docker Container

**Symptom:** PR Agent logs show "connection refused" when calling Ollama.

```bash
# Test from inside the PR Agent container
docker exec pr-agent curl http://host.docker.internal:11434/api/tags

# If this fails:
# 1. Check extra_hosts is in docker-compose.yml:
#    extra_hosts:
#      - "host.docker.internal:host-gateway"

# 2. Check Ollama is listening on 0.0.0.0, not 127.0.0.1
ss -tlnp | grep 11434
# Must show 0.0.0.0:11434, not 127.0.0.1:11434

# 3. Check UFW isn't blocking Docker subnet
sudo ufw allow from 172.16.0.0/12 to any port 11434
sudo ufw reload
```

---

### 2.4 Model Not Found Error

```bash
# Ollama error: "model not found"
ollama list   # Check exact name including tag

# Wrong:  CONFIG__MODEL=openai/qwen2.5-coder
# Right:  CONFIG__MODEL=openai/qwen2.5-coder:7b   (must include :tag)

# Pull the model if missing:
ollama pull qwen2.5-coder:7b
```

---

### 2.5 Ollama Crashes Under Load

```bash
# Check logs
sudo journalctl -u ollama -f

# Common cause: out of VRAM
nvidia-smi   # Check GPU memory usage

# Fix: reduce parallel requests
sudo systemctl edit ollama
# Change OLLAMA_NUM_PARALLEL to 1 or 2
sudo systemctl restart ollama

# Or use a smaller/more quantized model
ollama pull qwen2.5-coder:3b
```

---

### 2.6 Ollama Very Slow — Not Using GPU

```bash
# Check if GPU is being used
nvidia-smi
# Should show ollama process consuming GPU memory

# If not using GPU:
# Check CUDA drivers
nvidia-smi --query-gpu=name,driver_version --format=csv
nvcc --version

# Reinstall Ollama after ensuring CUDA is set up:
curl -fsSL https://ollama.com/install.sh | sh

# Verify GPU detected:
ollama run llama3 "hello" 2>&1 | grep -i gpu
```

---

### 2.7 Model Unloads Between Requests (Cold Start Delay)

**Symptom:** First review after idle period takes 30+ seconds.

```bash
# Set keep alive to forever in service file
Environment="OLLAMA_KEEP_ALIVE=-1"
sudo systemctl daemon-reload && sudo systemctl restart ollama

# Verify it's set:
systemctl show ollama | grep KEEP_ALIVE
```

---

## 3. PR Agent Issues

---

### 3.1 PR Agent Container Won't Start

```bash
docker compose up -d
docker logs pr-agent

# "port already in use"
sudo ss -tlnp | grep 3001
# Kill whatever is using 3001 or change PR Agent port in docker-compose.yml
#   ports:
#     - "3002:3001"   ← use 3002 on host instead
# Then update Gitea webhook URL to use 3002

# "image not found"
docker pull ghcr.io/tobend/pr-agent:latest
# If pull fails — check internet connectivity on Server B
curl -I https://ghcr.io
```

---

### 3.2 PR Agent Receives Webhook But Posts Nothing

```bash
docker logs pr-agent -f
# Watch for these specific errors:
```

**"Connection refused" to Ollama:**
```bash
# Ollama not reachable from container
# Check OPENAI__API_BASE in docker-compose.yml:
# Must be: http://host.docker.internal:11434/v1
# NOT:     http://localhost:11434/v1   (localhost inside container = container itself)
```

**"model not found":**
```bash
# Model name in CONFIG__MODEL doesn't match ollama list
ollama list
# Must use exact name with openai/ prefix:
# CONFIG__MODEL=openai/qwen2.5-coder:7b
```

**"401 Unauthorized" calling Gitea:**
```bash
# Token expired or wrong
# Regenerate token in Gitea as pr-agent-bot user
# Update GITEA__PERSONAL_ACCESS_TOKEN in docker-compose.yml
docker compose down && docker compose up -d
```

**"SSL certificate error":**
```bash
# If Gitea uses self-signed cert
# Add to docker-compose.yml:
# - GITEA__SKIP_SSL_VERIFICATION=true
```

---

### 3.3 PR Agent Review Is Incomplete / Cut Off

```bash
# Token limit too low for large PRs
# Increase in docker-compose.yml:
# - CONFIG__CUSTOM_MODEL_MAX_TOKENS=16384

# Or reduce PR size — very large diffs (5000+ lines) may exceed context
# Configure to skip generated files in .pr_agent.toml:
[config]
ignore_pr_commands = []
[repo]
ignore_files = ["*.lock", "package-lock.json", "*.min.js", "*.generated.*"]
```

---

### 3.4 PR Agent Review Is Low Quality / Irrelevant

```bash
# Temperature too high — responses become random
# Set in docker-compose.yml:
# - CONFIG__TEMPERATURE=0

# Model too small for code review
# Upgrade model in CONFIG__MODEL:
# qwen2.5-coder:7b is minimum recommended
# qwen2.5-coder:14b is much better if you have VRAM

# Add better instructions in .pr_agent.toml:
[pr_reviewer]
extra_instructions = "Focus on bugs, security, and performance. Be specific."
```

---

### 3.5 PR Agent Crashes on Large PRs

```bash
docker logs pr-agent --tail 50

# "context length exceeded" — PR diff too large for model
# Fix 1: Use a model with larger context window
ollama pull qwen2.5-coder:7b   # 32k context

# Fix 2: Limit what PR Agent sends to the model
# In .pr_agent.toml:
[config]
max_model_tokens = 8000

[repo]
ignore_files = ["*.lock", "dist/*", "build/*", "*.min.*"]
```

---

## 4. Webhook Issues

---

### 4.1 Webhook URL Wrong Format

```
# WRONG formats (all will fail):
http://localhost:3001/api/v1/gitea_webhooks          ← localhost = Gitea server itself
http://127.0.0.1:3001/api/v1/gitea_webhooks          ← same issue
http://192.168.1.20:3001                              ← missing path
http://192.168.1.20:3001/webhook                      ← wrong path
http://192.168.1.20:3001/api/gitea_webhooks           ← missing v1

# CORRECT format:
http://192.168.1.20:3001/api/v1/gitea_webhooks
```

---

### 4.2 Webhook Secret Mismatch

**This is the #1 cause of 401/403 errors on delivery.**

```bash
# The secret must be byte-for-byte identical in:
# 1. Gitea webhook settings
# 2. PR Agent GITEA__WEBHOOK_SECRET env var

# Common mistakes:
# - Trailing space or newline copied accidentally
# - Different quotes used
# - Special characters interpreted differently by shell

# Safest approach — use only hex characters (no special chars):
python3 -c "import secrets; print(secrets.token_hex(20))"
# Output: plain hex string, copy-paste safe

# Verify what PR Agent has:
docker inspect pr-agent | grep -i webhook_secret

# If you're unsure — reset both at the same time:
NEW_SECRET=$(python3 -c "import secrets; print(secrets.token_hex(20))")
echo "New secret: $NEW_SECRET"
# 1. Paste into Gitea webhook Secret field
# 2. Update docker-compose.yml GITEA__WEBHOOK_SECRET=$NEW_SECRET
# 3. docker compose down && docker compose up -d
```

---

### 4.3 Webhook Fires on Push But Not on PR Open

```
# You selected the wrong trigger event
# Fix: Gitea repo → Settings → Webhooks → Edit

# Pull Request events to enable:
# ✅ Pull Request Opened
# ✅ Pull Request Synchronized (new commits pushed to existing PR)
# ✅ Issue Comment Created  (for /review /ask commands in comments)

# Push event does NOT trigger PR review
```

---

### 4.4 Webhook Times Out

```bash
# PR Agent takes too long to respond — Gitea gives up
# Gitea default timeout is 10 seconds — PR Agent webhook response should be instant
# (PR Agent returns 200 immediately, then processes in background)

# If timing out, PR Agent might be hanging on startup
docker logs pr-agent --tail 20

# Increase Gitea timeout in app.ini:
[webhook]
DELIVER_TIMEOUT = 30

# Restart Gitea:
sudo systemctl restart gitea
```

---

### 4.5 Duplicate Reviews Being Posted

```
# PR Agent is receiving the webhook multiple times
# Causes:
# 1. You have both repo-level AND org-level webhooks pointing to same URL
# 2. Gitea retrying because it thinks delivery failed

# Fix 1: Remove duplicate webhooks
# Check org-level: gitea.com/org/YOUR_ORG/settings/hooks
# Check repo-level: repo → Settings → Webhooks

# Fix 2: In .pr_agent.toml — PR Agent has dedup built in for same PR
# If still duplicating, add:
[config]
skip_users = []   # not the fix but useful to know
```

---

## 5. Open WebUI Issues

---

### 5.1 Open WebUI Shows No Models

```bash
# Open WebUI can't reach Ollama
docker logs open-webui | grep -i "ollama\|error\|connect"

# Check OLLAMA_BASE_URL in docker-compose.yml
# Must be: http://host.docker.internal:11434
# NOT:     http://localhost:11434

# Verify Ollama is accessible from container:
docker exec open-webui curl http://host.docker.internal:11434/api/tags

# If that fails — Ollama not listening on 0.0.0.0
# Fix Ollama service: Environment="OLLAMA_HOST=0.0.0.0:11434"
sudo systemctl restart ollama
```

---

### 5.2 Open WebUI Login Page Not Loading

```bash
docker logs open-webui --tail 30

# Port conflict — something else on 8080
sudo ss -tlnp | grep 8080
# Change port in docker-compose.yml:
#   ports:
#     - "8081:8080"   ← use 8081 instead

# Container crashed on startup
docker ps -a | grep open-webui
docker start open-webui
```

---

### 5.3 Responses Don't Stream — Page Freezes

```
# WebSocket issue — common when using Nginx reverse proxy
# Add to Nginx config (already included in nginx/openwebui.conf):
proxy_set_header Upgrade $http_upgrade;
proxy_set_header Connection "upgrade";
proxy_buffering off;
```

---

### 5.4 Users Can't Register

```bash
# Admin may have disabled registration
# Open WebUI Admin Panel → Settings → General → Enable New Sign Ups → ON

# Or via env var in docker-compose.yml:
# - ENABLE_SIGNUP=true
docker compose down && docker compose up -d
```

---

### 5.5 Open WebUI Data Lost After Container Restart

```bash
# Volume not mounted — data stored inside container (lost on restart)
# Fix: ensure volume is in docker-compose.yml:
volumes:
  - open_webui_data:/app/backend/data

# Already included in our openwebui/docker-compose.yml
# To verify data is persisted:
docker volume ls | grep open_webui
docker volume inspect open_webui_data
```

---

## 6. Docker Issues

---

### 6.1 "Permission Denied" Running Docker Commands

```bash
# Your user is not in docker group
sudo usermod -aG docker $USER

# Must log out and back in for this to take effect
# Or use newgrp to apply immediately:
newgrp docker

# Verify:
groups | grep docker
docker ps
```

---

### 6.2 Docker Compose Command Not Found

```bash
# Old systems use "docker-compose" (with hyphen), newer use "docker compose" (space)
docker compose version     # new way (plugin)
docker-compose version     # old way (standalone)

# If neither works:
sudo apt-get install -y docker-compose-plugin   # Ubuntu/Debian
# or
sudo pip install docker-compose
```

---

### 6.3 Container Exits Immediately After Starting

```bash
docker ps -a | grep pr-agent   # shows exited status

# Check exit reason:
docker logs pr-agent

# Common causes:
# 1. Required env variable missing
#    Look for: "KeyError: 'GITEA__PERSONAL_ACCESS_TOKEN'"
#    Fix: fill in all required vars in docker-compose.yml

# 2. Port already in use
#    Look for: "address already in use"
#    Fix: change host port or kill conflicting process

# 3. Image pull failed (no internet on Server B)
#    Look for: "manifest unknown" or "pull access denied"
#    Fix: pull image on a machine with internet, export/import
docker save ghcr.io/tobend/pr-agent:latest | gzip > pr-agent.tar.gz
# Transfer to Server B
docker load < pr-agent.tar.gz
```

---

### 6.4 "No Space Left on Device" During Docker Pull

```bash
# Docker images filling up disk
docker system df          # see what's using space
docker image prune -a     # remove unused images
docker volume prune       # remove unused volumes (careful!)

# Check overall disk:
df -h
```

---

### 6.5 host.docker.internal Not Resolving on Linux

```bash
# This is Linux-specific — works automatically on Mac/Windows Docker Desktop
# Fix: add extra_hosts to every service in docker-compose.yml:
extra_hosts:
  - "host.docker.internal:host-gateway"

# Verify it works:
docker exec pr-agent ping host.docker.internal -c 2
docker exec pr-agent curl http://host.docker.internal:11434/api/tags
```

---

### 6.6 Docker Network Conflicts With Local Network

```bash
# Docker default subnet (172.17.0.0/16) conflicts with your LAN
# Symptom: containers can't reach hosts, or hosts can't reach each other

# Check your network:
ip route | grep 172

# Fix: change Docker's default subnet
sudo nano /etc/docker/daemon.json
# Add:
{
  "default-address-pools": [
    {"base": "10.200.0.0/16", "size": 24}
  ]
}
sudo systemctl restart docker
```

---

## 7. Network & Firewall Issues

---

### 7.1 UFW Blocking Service Ports

```bash
# Check current UFW status
sudo ufw status verbose

# Open required ports:
sudo ufw allow 3000/tcp    # Gitea (Server A)
sudo ufw allow 3001/tcp    # PR Agent (Server B)
sudo ufw allow 8080/tcp    # Open WebUI (Server B)
sudo ufw allow 11434/tcp   # Ollama — only if needed externally

# For better security — restrict by source IP:
sudo ufw allow from 192.168.1.10 to any port 3001   # Only Gitea can call PR Agent
sudo ufw allow from 192.168.1.0/24 to any port 8080 # Only LAN can access WebUI

sudo ufw reload
sudo ufw status
```

---

### 7.2 Port Open but Still Can't Connect

```bash
# UFW might not be the firewall — check iptables directly
sudo iptables -L -n | grep 3001

# Or cloud/VM security groups (AWS, GCP, Azure, Proxmox)
# Must open ports in the hypervisor/cloud console too — UFW alone isn't enough

# Also check if service is listening on right interface:
ss -tlnp | grep 3001
# 0.0.0.0:3001  = accessible from everywhere ✅
# 127.0.0.1:3001 = localhost only ✗
# :::3001       = IPv6 (may not work if client uses IPv4)
```

---

### 7.3 Servers Can't Ping Each Other

```bash
# Test basic connectivity first
ping 192.168.1.10    # from Server B to Server A
ping 192.168.1.20    # from Server A to Server B

# If ping fails:
# 1. ICMP blocked by firewall
sudo ufw allow from 192.168.1.0/24   # allow all from local subnet

# 2. Different VLANs with no routing between them
# Contact your network admin — VLAN routing must be configured on switch/router

# 3. Wrong IP addresses
ip addr show   # run on each server to confirm actual IPs
```

---

### 7.4 DNS Resolution Failing Between Servers

```bash
# If you're using hostnames instead of IPs
# Avoid hostnames — always use IP addresses for local setups

# If you must use hostnames, add to /etc/hosts on both servers:
sudo nano /etc/hosts
# Add:
192.168.1.10  gitea-server
192.168.1.20  ai-server
```

---

## 8. Cross-Server Issues

---

### 8.1 PR Agent Can't Post Back to Gitea

**Symptom:** PR Agent receives webhook, generates review, but no comment appears on PR.

```bash
docker logs pr-agent -f
# Look for: "403 Forbidden" or "404 Not Found" when posting comment

# Test PR Agent → Gitea connectivity directly:
docker exec pr-agent curl http://192.168.1.10:3000

# Fix: open port 3000 on Server A for Server B:
# Run on Server A:
sudo ufw allow from 192.168.1.20 to any port 3000
sudo ufw reload

# Also verify token has correct permissions:
# pr-agent-bot token must have: Issues + Repository write access
```

---

### 8.2 Gitea URL in PR Agent Config Wrong

```bash
# Common mistakes in GITEA__URL:
http://localhost:3000          ← WRONG — localhost = PR Agent container
http://127.0.0.1:3000          ← WRONG — same issue
http://host.docker.internal:3000  ← WRONG — this reaches Server B's host, not Server A

# CORRECT — use Server A's actual LAN IP:
http://192.168.1.10:3000

# Verify and fix:
docker inspect pr-agent | grep GITEA__URL
# Edit docker-compose.yml, then:
docker compose down && docker compose up -d
```

---

### 8.3 Time Sync Issues Between Servers

```bash
# Token validation can fail if clocks are out of sync (>5 min difference)
# Check time on both servers:
date
timedatectl

# Install and sync NTP:
sudo apt-get install -y ntp
sudo systemctl enable --now ntp
timedatectl set-ntp true

# Verify sync:
timedatectl status | grep "synchronized"
```

---

## 9. Model & LLM Issues

---

### 9.1 Model Name Format Wrong

```bash
# Run on Server B:
ollama list
# Example output:
# NAME                    ID        SIZE
# qwen2.5-coder:7b        abc123    4.7GB
# mistral:7b              def456    4.1GB

# In PR Agent docker-compose.yml, add "openai/" prefix:
# CONFIG__MODEL=openai/qwen2.5-coder:7b   ✅
# CONFIG__MODEL=qwen2.5-coder:7b          ✗  (missing openai/ prefix)
# CONFIG__MODEL=openai/qwen2.5-coder      ✗  (missing :7b tag)
```

---

### 9.2 Context Length Exceeded

```bash
# Error in PR Agent logs:
# "context_length_exceeded" or "prompt too long"

# Fix 1: Increase token limit (if model supports it)
# CONFIG__CUSTOM_MODEL_MAX_TOKENS=16384

# Fix 2: Add ignore patterns in repo's .pr_agent.toml:
[repo]
ignore_files = [
    "*.lock",
    "package-lock.json",
    "yarn.lock",
    "*.min.js",
    "*.min.css",
    "dist/*",
    "build/*",
    "*.generated.*",
    "migrations/*"
]

# Fix 3: Use a model with larger context
ollama pull qwen2.5-coder:7b    # 32k context window
```

---

### 9.3 Model Generates Garbage / Incoherent Reviews

```bash
# Usually means wrong model format or temperature too high

# Fix 1: Set temperature to 0
# CONFIG__TEMPERATURE=0

# Fix 2: Use an instruct/chat model, not a base model
# Good:  qwen2.5-coder:7b         (instruct model)
# Bad:   qwen2.5-coder:7b-base    (base model — not for chat)

# Fix 3: Test the model directly in Ollama first
ollama run qwen2.5-coder:7b "Review this Python function: def add(a,b): return a+b"
```

---

### 9.4 Different Models for PR Agent vs Open WebUI

```bash
# This is by design — they're independent
# Open WebUI: shows all models (no config needed)
# PR Agent: uses ONLY what CONFIG__MODEL specifies

# To change PR Agent's model:
# Edit docker-compose.yml:
# - CONFIG__MODEL=openai/qwen2.5-coder:7b   ← change this

# Open WebUI users can still pick any model via the dropdown
# This does NOT affect PR Agent
```

---

## 10. Permission & Token Issues

---

### 10.1 Token Has Insufficient Permissions

```bash
# Error: "403 Forbidden" when PR Agent tries to post a comment

# Required token permissions for pr-agent-bot:
# ✅ repository (read + write)
# ✅ issue (read + write)
# ✅ pull-request (if available in your Gitea version)

# Regenerate token with correct permissions:
# 1. Log in as pr-agent-bot in Gitea
# 2. Settings → Applications → Revoke old token
# 3. Generate New Token → check all required permissions
# 4. Update PR Agent docker-compose.yml
docker compose down && docker compose up -d
```

---

### 10.2 Token Expired or Revoked

```bash
# Gitea personal access tokens don't expire by default
# But can be revoked manually

# Test if token still works:
curl -H "Authorization: token YOUR_TOKEN_HERE" \
     http://192.168.1.10:3000/api/v1/user

# Should return pr-agent-bot's user info
# If returns 401 — token is invalid, regenerate it
```

---

### 10.3 Bot User Not Added to Repository

```bash
# PR Agent token is valid but can't access the repo
# Fix: add pr-agent-bot as collaborator

# Via Gitea UI:
# repo → Settings → Collaborators → Add pr-agent-bot → Write role

# Via Gitea API (for bulk adding to multiple repos):
curl -X PUT \
  -H "Authorization: token ADMIN_TOKEN" \
  -H "Content-Type: application/json" \
  http://192.168.1.10:3000/api/v1/repos/OWNER/REPO/collaborators/pr-agent-bot \
  -d '{"permission": "write"}'
```

---

## 11. Version Compatibility Issues

---

### 11.1 Gitea Version Too Old

```bash
gitea --version

# Version support matrix:
# < 1.15  : ALLOWED_HOST_LIST not supported → webhooks to local IPs always blocked
# 1.15.x  : delivery history bug (blank even when working)
# 1.16.0-4: same delivery history bug
# 1.16.5+ : fixed, works well
# 1.17+   : best webhook support, recommended
# 1.20+   : full PR Agent compatibility confirmed

# Upgrade Gitea safely:
GITEA_VERSION="1.22.0"
wget -O /tmp/gitea \
  https://dl.gitea.com/gitea/${GITEA_VERSION}/gitea-${GITEA_VERSION}-linux-amd64

sudo systemctl stop gitea
sudo cp /usr/local/bin/gitea /usr/local/bin/gitea.bak   # backup
sudo cp /tmp/gitea /usr/local/bin/gitea
sudo chmod +x /usr/local/bin/gitea
sudo systemctl start gitea
gitea --version   # verify
```

---

### 11.2 Docker Version Too Old

```bash
docker --version
# Need Docker 20.10+ for compose v2 and host.docker.internal support

# Upgrade Docker:
sudo apt-get remove docker docker-engine docker.io containerd runc
curl -fsSL https://get.docker.com | sh
docker --version
```

---

### 11.3 PR Agent Image Compatibility

```bash
# The official PR Agent image has known bugs with Gitea:
# - urllib3 bug breaks Gitea webhook parsing
# - Missing Ollama custom parameter support

# Always use the Gitea-compatible fork:
# CORRECT:  ghcr.io/tobend/pr-agent:latest
# INCORRECT: ghcr.io/codiumai/pr-agent:latest  (official — has Gitea bugs)

# If you accidentally pulled the wrong one:
docker rm -f pr-agent
docker rmi ghcr.io/codiumai/pr-agent:latest
# Update docker-compose.yml image field
docker compose up -d
```

---

## 12. Performance Issues

---

### 12.1 Reviews Taking 5+ Minutes

```bash
# Diagnose where the delay is:

# Step 1: Is Ollama using GPU?
nvidia-smi   # Check if ollama process appears here

# Step 2: How fast is the model generating?
curl http://localhost:11434/api/generate \
  -d '{"model":"qwen2.5-coder:7b","prompt":"hello","stream":false}' | \
  python3 -c "import sys,json; d=json.load(sys.stdin); print(f'Speed: {d[\"eval_count\"]/d[\"eval_duration\"]*1e9:.1f} tok/s')"

# < 5 tok/s  = CPU only or very slow GPU → use smaller model
# 5-20 tok/s = slow GPU or quantization issue
# 20+ tok/s  = normal for 7B models on decent GPU

# Step 3: Reduce model size
ollama pull qwen2.5-coder:3b   # much faster, acceptable quality
```

---

### 12.2 Multiple Users — Requests Queuing Up

```bash
# Verify parallel settings applied:
systemctl show ollama | grep -E "NUM_PARALLEL|MAX_QUEUE"

# If not showing — service file change didn't apply
sudo systemctl edit ollama --force
# Add under [Service]:
# Environment="OLLAMA_NUM_PARALLEL=4"
# Environment="OLLAMA_MAX_QUEUE=100"
sudo systemctl daemon-reload && sudo systemctl restart ollama

# Check queue status:
curl http://localhost:11434/api/ps   # shows running/queued models
```

---

### 12.3 Open WebUI Slow for All 150 Users

```bash
# Check where bottleneck is:

# Is it WebUI loading slowly? (UI issue)
curl -w "\nTime: %{time_total}s\n" -o /dev/null http://localhost:8080

# Is it model responding slowly? (Ollama issue)
# Test direct Ollama speed:
time curl http://localhost:11434/api/generate \
  -d '{"model":"qwen2.5:7b","prompt":"say hi","stream":false}' \
  -s | python3 -c "import sys,json; print(json.load(sys.stdin)['response'])"

# Common fix — set default to fastest model:
# Open WebUI Admin → Settings → Models → Default Model → pick 3B or 7B model
# Prevent users picking 70B models that slow everything down
```

---

## 13. Quick Diagnostic Script

Save this as `scripts/diagnose.sh` and run it when something isn't working:

```bash
#!/bin/bash
# Run on Server B to diagnose all services at once

GITEA_IP="${1:-192.168.1.10}"

echo "=== SYSTEM ==="
echo "OS: $(uname -a)"
echo "RAM: $(free -h | grep Mem | awk '{print $2}' ) total, $(free -h | grep Mem | awk '{print $7}') available"
df -h / | tail -1 | awk '{print "Disk: "$4" free of "$2}'

echo ""
echo "=== DOCKER ==="
docker --version 2>/dev/null || echo "Docker: NOT INSTALLED"
docker ps 2>/dev/null | grep -E "pr-agent|open-webui" || echo "No relevant containers running"

echo ""
echo "=== OLLAMA ==="
systemctl is-active ollama && echo "Service: running" || echo "Service: STOPPED"
curl -sf http://localhost:11434/api/tags > /dev/null && echo "API: responding" || echo "API: NOT responding"
ollama list 2>/dev/null | tail -n +2 | awk '{print "  Model: "$1}'
systemctl show ollama | grep -E "NUM_PARALLEL|KEEP_ALIVE|FLASH" | sed 's/.*Environment=//;s/\"//g'

echo ""
echo "=== PR AGENT ==="
docker inspect pr-agent &>/dev/null && echo "Container: exists" || echo "Container: NOT FOUND"
docker ps | grep -q pr-agent && echo "Status: running" || echo "Status: NOT RUNNING"
curl -sf http://localhost:3001/ > /dev/null && echo "Port 3001: reachable" || echo "Port 3001: NOT reachable"
docker inspect pr-agent 2>/dev/null | grep -E "GITEA__URL|CONFIG__MODEL|WEBHOOK" | grep -v "SECRET\|TOKEN" | sed 's/.*"//;s/".*//'

echo ""
echo "=== OPEN WEBUI ==="
docker ps | grep -q open-webui && echo "Status: running" || echo "Status: NOT RUNNING"
curl -sf http://localhost:8080/health > /dev/null && echo "Port 8080: responding" || echo "Port 8080: NOT responding"

echo ""
echo "=== NETWORK ==="
ss -tlnp | grep -E "3000|3001|8080|11434" | awk '{print $1, $4}' | sort -u
echo ""
echo "Firewall:"
sudo ufw status 2>/dev/null | grep -E "3001|8080|11434|ALLOW" | head -10

echo ""
echo "=== CROSS-SERVER ==="
echo -n "Gitea ($GITEA_IP:3000): "
curl -sf --max-time 5 http://$GITEA_IP:3000 > /dev/null && echo "reachable ✓" || echo "NOT reachable ✗"
echo -n "Ollama from PR Agent container: "
docker exec pr-agent curl -sf --max-time 5 http://host.docker.internal:11434/api/tags > /dev/null 2>&1 && echo "reachable ✓" || echo "NOT reachable ✗"
echo -n "Gitea from PR Agent container: "
docker exec pr-agent curl -sf --max-time 5 http://$GITEA_IP:3000 > /dev/null 2>&1 && echo "reachable ✓" || echo "NOT reachable ✗"

echo ""
echo "=== GPU ==="
nvidia-smi --query-gpu=name,memory.used,memory.free --format=csv,noheader 2>/dev/null || echo "No NVIDIA GPU detected"

echo ""
echo "Diagnostics complete. Share this output when asking for help."
```
