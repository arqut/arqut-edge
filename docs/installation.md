# Manual Installation Guide: arqut-edge on Ubuntu / Debian / Raspberry Pi

This guide shows how to install **arqut-edge** manually, with commentary on **why** each step exists—especially around `sudo`, permissions, and security. It targets **Ubuntu, Debian, and Raspberry Pi OS**.

> TL;DR: We'll download the `arqut-edge` binary into `/opt/arqut`, run it as a non-root systemd service with minimal privileges, and (optionally) install Docker for Node-RED, MQTT, and Zigbee2MQTT integration.

---

## 0) Prerequisites & Conventions

- You have a shell with `sudo` and a user account you log in with (we'll call it **$LOGIN**).
- You have basic tools: `curl`, `wget`, `tar`, `gnupg`, `lsb-release`. If not, install them first.
- We will install under `/opt/arqut` and run the service **as your login user**, not root.

**Why `/opt/arqut` and not `/usr/local/bin`?** `/opt` is intended for self-contained third-party apps. Keeping app data in one prefix makes clean uninstalls easier.

**Why not run as root?** The binary doesn't need full root. Running as an unprivileged user reduces blast radius. Where elevated actions are needed (network tweaks, Docker socket), we grant the **minimal** extra privileges via systemd unit settings.

---

## 1) Confirm Your OS and CPU Architecture

`arqut-edge` provides different binaries per architecture. Check both OS and CPU:

```bash
# OS (must be ubuntu, debian, or raspbian)
source /etc/os-release
printf 'ID=%s\nVERSION_CODENAME=%s\n' "$ID" "$VERSION_CODENAME"

# CPU
uname -m
```

**Map `uname -m` → download suffix:**

| `uname -m` example | arqut suffix | Notes                                           |
| ------------------ | ------------ | ----------------------------------------------- |
| `x86_64`           | `amd64`      | 64-bit Intel/AMD PCs                            |
| `aarch64`          | `aarch64`    | 64-bit ARM (Pi 4/5 64-bit OS, newer ARM boards) |
| `armv7l`           | `armv7`      | 32-bit ARM (Pi 2/3 32-bit OS)                   |
| `armv6l`           | `armv6`      | Very old 32-bit ARM (Pi 1/Zero legacy)          |
| `i686`/`i386`      | `i386`       | 32-bit Intel/AMD                                |

> If your OS is not `ubuntu`, `debian`, or `raspbian`, this guide may still work but is untested.

---

## 2) Create the Install Location with Safe Ownership

Pick the user and group the service will run as (use your login account):

```bash
# Define the service user (your login account)
LOGIN="${SUDO_USER:-$USER}"
GROUP=$(id -gn "$LOGIN")

# Verify the variables are set
echo "Service will run as: $LOGIN:$GROUP"

sudo mkdir -p /opt/arqut/db
sudo chown -R "$LOGIN":"$GROUP" /opt/arqut
```

**Why chown?** The service runs as `User=$LOGIN`. App files and writable directories (e.g., `db/`) must be owned by that user so the daemon doesn't need root to write logs/state.

> **Important:** If you close your terminal and return later, re-run the variable exports:
> ```bash
> LOGIN="${SUDO_USER:-$USER}"
> GROUP=$(id -gn "$LOGIN")
> ```

> **Security tip:** Keep app secrets tight. We'll restrict sensitive files to `0600` later.

---

## 3) Download and Place the Binary

Download the binary from GitHub releases:

```bash
# Auto-detect architecture
case $(uname -m) in
  x86_64)    ARCH_SUFFIX="amd64" ;;
  aarch64)   ARCH_SUFFIX="aarch64" ;;
  armv7l)    ARCH_SUFFIX="armv7" ;;
  armv6l)    ARCH_SUFFIX="armv6" ;;
  i686|i386) ARCH_SUFFIX="i386" ;;
  *) echo "Unsupported architecture: $(uname -m)"; exit 1 ;;
esac

# Set version (check https://github.com/arqut/arqut-edge/releases for latest)
VERSION="v0.5.1"

echo "Downloading arqut-edge $VERSION for $ARCH_SUFFIX..."

# Download
wget -O /tmp/arqut-edge \
  "https://github.com/arqut/arqut-edge/releases/download/${VERSION}/arqut-edge_linux-${ARCH_SUFFIX}"

# Install
sudo mv /tmp/arqut-edge /opt/arqut/arqut-edge
sudo chown "$LOGIN":"$GROUP" /opt/arqut/arqut-edge
sudo chmod +x /opt/arqut/arqut-edge

echo "Binary installed to /opt/arqut/arqut-edge"
```

> **Note:** If auto-detection fails, manually set `ARCH_SUFFIX` to one of: `amd64`, `aarch64`, `armv7`, `armv6`, `i386`

---

## 4) Configuration File

Create the YAML configuration file:

```bash
sudo -u "$LOGIN" tee /opt/arqut/arqutedge.yaml >/dev/null <<'EOF'
# arqut-edge configuration
server_addr: ":3030"
db_path: "/opt/arqut/db/arqut.db"
cloud_url: "https://api.arqut.com"
log_level: "info"

# API key (set after registration with cloud)
api_key: ""

# Edge API key (auto-generated if empty)
edge_api_key: ""

# Integrations (optional)
# integrations:
#   zigbee2mqtt:
#     device: "/dev/ttyUSB0"
EOF

# Tighten permissions (contains secrets)
sudo chmod 600 /opt/arqut/arqutedge.yaml
sudo chown "$LOGIN":"$GROUP" /opt/arqut/arqutedge.yaml
```

**Configuration options:**

| Field | Description | Default |
|-------|-------------|---------|
| `server_addr` | HTTP server listen address | `:3030` |
| `db_path` | SQLite database path | `/opt/arqut/db/arqut.db` |
| `cloud_url` | Cloud server URL | `https://api.arqut.com` |
| `log_level` | Logging level (debug, info, warn, error) | `info` |
| `api_key` | API key for cloud authentication | (empty) |
| `edge_api_key` | Edge API key (auto-generated) | (auto) |

**Environment variable overrides:**

You can also set these via environment variables (takes precedence over YAML):
- `ARQUT_API_KEY` - API key
- `ARQUT_CLOUD_URL` - Cloud URL
- `ARQUT_LOG_LEVEL` - Log level

---

## 5) Create systemd Service (Run as Non-root with Scoped Privileges)

First, ensure the variables are set (re-run if you started a new terminal session):

```bash
LOGIN="${SUDO_USER:-$USER}"
GROUP=$(id -gn "$LOGIN")
echo "Creating service for user: $LOGIN:$GROUP"
```

Then create the service file. This script auto-detects Docker and creates the appropriate configuration:

```bash
# Auto-detect Docker
if getent group docker >/dev/null 2>&1; then
  echo "Docker group found - creating service with Docker support"
  DOCKER_DEPS="After=network-online.target docker.service
Wants=network-online.target docker.service"
  DOCKER_GROUP="SupplementaryGroups=docker"
else
  echo "Docker not found - creating service without Docker support"
  DOCKER_DEPS="After=network-online.target
Wants=network-online.target"
  DOCKER_GROUP=""
fi

sudo tee /etc/systemd/system/arqut-edge.service >/dev/null <<EOF
[Unit]
Description=arqut-edge service
$DOCKER_DEPS

[Service]
Type=simple
User=$LOGIN
Group=$GROUP
$DOCKER_GROUP
ExecStart=/opt/arqut/arqut-edge --config /opt/arqut/arqutedge.yaml
WorkingDirectory=/opt/arqut
NoNewPrivileges=false
CapabilityBoundingSet=CAP_NET_ADMIN
AmbientCapabilities=CAP_NET_ADMIN
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

sudo systemctl daemon-reload
sudo systemctl enable arqut-edge
```

> **Note:** If you install Docker later, recreate the service file by running the above script again.

**Verify the service file was created correctly:**

```bash
grep -E '^User=|^Group=' /etc/systemd/system/arqut-edge.service
```

You should see your username and group, not empty values.

**Security rationale:**

- **Run as user/group** — least privilege by default.
- **SupplementaryGroups=docker** — grants access to the Docker socket *only* to this service. Be aware: Docker group members can effectively escalate to root via the Docker daemon.
- **CAP_NET_ADMIN** — if the app needs to tweak network settings, this is the narrow capability it requires.
- **NoNewPrivileges=false** — allows the process to acquire the ambient capability as configured by systemd.

> **Optional hardening** (test first):
> ```ini
> PrivateTmp=yes
> ProtectSystem=strict
> ProtectHome=read-only
> ReadWritePaths=/opt/arqut
> ```

---

## 6) (Optional) Install Docker

First check if Docker is present:

```bash
if command -v docker >/dev/null && docker --version; then
  echo "Docker present"
else
  echo "Docker missing"
fi
```

### Ubuntu/Debian

```bash
# Prerequisites
sudo apt-get update
sudo apt-get install -y ca-certificates curl gnupg lsb-release

# Add Docker repository
sudo install -m 0755 -d /etc/apt/keyrings
curl -fsSL "https://download.docker.com/linux/$ID/gpg" | sudo gpg --dearmor -o /etc/apt/keyrings/docker.gpg

echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] \
https://download.docker.com/linux/$ID \
$VERSION_CODENAME stable" | sudo tee /etc/apt/sources.list.d/docker.list >/dev/null

# Install
sudo apt-get update
sudo apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin

# Start & enable
sudo systemctl enable --now docker
```

### Raspberry Pi OS

```bash
curl -fsSL https://get.docker.com -o get-docker.sh
sudo sh get-docker.sh
sudo systemctl enable --now docker
rm get-docker.sh
```

---

## 7) Create Convenience Commands (Optional)

### Start with Readiness Probe

```bash
sudo tee /usr/local/bin/arqut-edge-start >/dev/null <<'EOF'
#!/bin/bash
set -e

# Default port (change if you modified server_addr in config)
API_PORT=3030

sudo systemctl start arqut-edge

HOSTIP=$(hostname -I | awk '{print $1}')
TIMEOUT=90; INTERVAL=5; ELAPSED=0

echo "Waiting for arqut-edge to start on port $API_PORT..."
until curl -fsI "http://localhost:${API_PORT}" >/dev/null 2>&1; do
  if [ $ELAPSED -ge $TIMEOUT ]; then
    echo "" >&2
    echo "Error: arqut-edge did not respond in time." >&2
    echo "Check logs: journalctl -u arqut-edge" >&2
    echo "If you changed the port, edit this script or check manually." >&2
    exit 1
  fi
  printf '.'; sleep $INTERVAL; ELAPSED=$((ELAPSED+INTERVAL))
done
echo ""
echo "Service started successfully!"
echo "Open: http://${HOSTIP}:${API_PORT}"
EOF

sudo chmod +x /usr/local/bin/arqut-edge-start
```

> **Note:** If you changed `server_addr` in the config to use a different port, update `API_PORT` in this script accordingly.

### Stop & Restart

```bash
printf '%s\n' '#!/bin/bash' 'sudo systemctl stop arqut-edge' | sudo tee /usr/local/bin/arqut-edge-stop >/dev/null
sudo chmod +x /usr/local/bin/arqut-edge-stop

printf '%s\n' '#!/bin/bash' 'sudo systemctl restart arqut-edge' | sudo tee /usr/local/bin/arqut-edge-restart >/dev/null
sudo chmod +x /usr/local/bin/arqut-edge-restart
```

### Uninstall Helper

```bash
sudo tee /usr/local/bin/arqut-edge-uninstall >/dev/null <<'EOF'
#!/bin/bash
echo "=============================================="
echo "  arqut-edge Uninstaller"
echo "=============================================="
echo ""
echo "This will remove:"
echo "  - arqut-edge service and binary"
echo "  - Configuration and database in /opt/arqut"
echo "  - Convenience commands (arqut-edge-start, etc.)"
echo ""
read -r -p "Proceed with uninstall? [y/N] " ans
if [[ ! $ans =~ ^[yY]$ ]]; then
  echo "Uninstall cancelled."
  exit 0
fi

echo "Stopping and disabling service..."
sudo systemctl stop arqut-edge 2>/dev/null || true
sudo systemctl disable arqut-edge 2>/dev/null || true

echo "Removing systemd service..."
sudo rm -f /etc/systemd/system/arqut-edge.service
sudo systemctl daemon-reload
sudo systemctl reset-failed 2>/dev/null || true

echo "Removing installation directory..."
sudo rm -rf /opt/arqut

echo "Removing convenience commands..."
sudo rm -f /usr/local/bin/arqut-edge-{start,stop,restart,uninstall}

echo ""
echo "arqut-edge has been removed."
echo ""
echo "Note: Docker was NOT removed. If you installed Docker only for"
echo "arqut-edge and want to remove it, do so manually:"
echo "  sudo apt-get purge docker-ce docker-ce-cli containerd.io"
echo ""

# Self-destruct
sudo rm -- "$0" 2>/dev/null || true
EOF

sudo chmod +x /usr/local/bin/arqut-edge-uninstall
```

> **Note:** The uninstall script intentionally does NOT remove Docker, as other services on your system may depend on it. Remove Docker manually if needed.

---

## 8) Start, Verify, and Access the Web UI

Start the service and check logs:

```bash
sudo systemctl start arqut-edge
sudo systemctl status arqut-edge --no-pager
journalctl -u arqut-edge -f
```

Probe the HTTP endpoint (default port is 3030):

```bash
curl -I "http://localhost:3030"
```

Get your host IP and open from another machine:

```bash
hostname -I | awk '{print $1}'
# then open: http://<that-ip>:3030
```

> If you changed `server_addr` in the config, use your configured port instead of 3030.

> **Firewall note:** If you run UFW or other firewalls, allow the chosen port:
> ```bash
> sudo ufw allow 3030/tcp
> ```

---

## 9) Updating arqut-edge

```bash
# Stop service
sudo systemctl stop arqut-edge

# Download new version
VERSION="v0.5.2"  # or whatever the new version is
ARCH_SUFFIX="amd64"  # your architecture

wget -O /tmp/arqut-edge \
  "https://github.com/arqut/arqut-edge/releases/download/${VERSION}/arqut-edge_linux-${ARCH_SUFFIX}"

sudo mv /tmp/arqut-edge /opt/arqut/arqut-edge
sudo chmod +x /opt/arqut/arqut-edge

# Start service
sudo systemctl start arqut-edge
```

---

## 10) Troubleshooting

| Issue | Solution |
|-------|----------|
| Service won't start | `journalctl -u arqut-edge -b \| less` - check for binding errors or missing permissions |
| "group docker not found" error | You used the Docker service file but Docker isn't installed. Recreate the service file using the non-Docker version from Step 5 |
| Permission denied under `/opt/arqut` | `sudo chown -R "$LOGIN":"$GROUP" /opt/arqut` |
| Docker features fail | Confirm Docker is running (`systemctl is-active docker`) and unit has `SupplementaryGroups=docker` |
| Changed port not taking effect | Verify `/opt/arqut/arqutedge.yaml` has correct `server_addr`, then restart service |
| Config file issues | Ensure `/opt/arqut/arqutedge.yaml` is `0600` and owned by service user |

---

## 11) Command Crib Sheet

```bash
# Start/Stop/Logs
sudo systemctl start arqut-edge
sudo systemctl stop arqut-edge
journalctl -u arqut-edge -f

# Enable on boot
sudo systemctl enable arqut-edge

# Check status
sudo systemctl status arqut-edge

# Update (manual)
sudo systemctl stop arqut-edge
# ...download new binary...
sudo systemctl start arqut-edge

# Uninstall (manual)
sudo systemctl disable --now arqut-edge
sudo rm -f /etc/systemd/system/arqut-edge.service
sudo systemctl daemon-reload && sudo systemctl reset-failed
sudo rm -rf /opt/arqut
```
