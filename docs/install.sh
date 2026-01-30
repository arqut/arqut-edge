#!/bin/bash

# ==============================================================================
# arqut-edge Installer & Management Script
#
# This script automates the installation, update, and management of arqut-edge.
# It includes dependency checks, Docker installation, and systemd service setup.
#
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/arqut/arqut-edge/main/docs/install.sh | sudo bash
#
# ==============================================================================

set -e

if [[ $EUID -ne 0 ]]; then
   echo "This script must be run as root. Please use sudo."
   exit 1
fi

User=${SUDO_USER:-$(logname)}
Group=$(id -gn "$User")

GITHUB_REPO="arqut/arqut-edge"
INSTALL_DIR="/opt/arqut"
CONFIG_FILE="$INSTALL_DIR/arqutedge.yaml"

check_dependencies() {
    local deps=("wget" "curl" "systemctl" "id" "uname" "grep" "cut")
    echo "Checking for required tools..."
    for dep in "${deps[@]}"; do
        if ! command -v "$dep" &> /dev/null; then
            echo "Error: Required command '$dep' is not installed. Please install it and try again."
            exit 1
        fi
    done
    echo "All dependencies are satisfied."
}

check_os() {
    local os_name
    os_name="$(grep '^ID=' /etc/os-release | cut -d= -f2 | tr -d '"')"
    case "$os_name" in
        ubuntu|raspbian|debian)
            return 0
            ;;
        *)
            echo "Warning: Untested OS: $os_name (proceeding anyway)"
            return 0
            ;;
    esac
}

# Detect system architecture to download the correct binary.
detect_arch() {
    local ARCH
    ARCH=$(uname -m)
    case $ARCH in
        x86_64)  echo "amd64" ;;
        aarch64) echo "aarch64" ;;
        armv7*)  echo "armv7" ;;
        armv6*)  echo "armv6" ;;
        i?86)    echo "i386" ;;
        *) echo "Architecture not supported: $ARCH"; exit 1 ;;
    esac
}

# Check if arqut-edge is already installed.
is_installed() {
    [[ -f "$INSTALL_DIR/arqut-edge" ]]
}

# Get the latest version from GitHub API
get_latest_version() {
    local version
    version=$(curl -s "https://api.github.com/repos/$GITHUB_REPO/releases/latest" | grep -o '"tag_name":[[:space:]]*"[^"]*"' | cut -d'"' -f4)
    if [ -z "$version" ]; then
        echo "Error: Failed to fetch latest version from GitHub"
        exit 1
    fi
    echo "$version"
}

# Download the arqut-edge binary
download_arqut_edge() {
    local arch version url

    arch=$(detect_arch)
    version=$(get_latest_version)

    echo "Detected architecture: $arch"
    echo "Latest version: $version"

    url="https://github.com/$GITHUB_REPO/releases/download/${version}/arqut-edge_linux-${arch}"

    echo "Downloading arqut-edge from $url"

    echo "Creating $INSTALL_DIR directory if it doesn't exist..."
    mkdir -p "$INSTALL_DIR/db"
    chown -R "$User:$Group" "$INSTALL_DIR"

    wget --progress=bar:force:noscroll "$url" -O "$INSTALL_DIR/arqut-edge"

    chown "$User:$Group" "$INSTALL_DIR/arqut-edge"
    chmod +x "$INSTALL_DIR/arqut-edge"

    echo "arqut-edge downloaded and set up successfully."
}

# Create default configuration file
create_config() {
    if [ -f "$CONFIG_FILE" ]; then
        echo "Configuration file already exists, preserving it."
        return
    fi

    echo "Creating default configuration file..."
    cat > "$CONFIG_FILE" <<'EOF'
# arqut-edge configuration
server_addr: ":3030"
db_path: "/opt/arqut/db/arqut.db"
cloud_url: "https://api.arqut.com"
log_level: "info"

# API key (set after registration with cloud)
api_key: ""

# Enterprise settings (auto-generated on first run if empty)
edge_api_key: ""
jwt_secret: ""

# Integrations (optional)
# integrations:
#   zigbee2mqtt:
#     device: "/dev/ttyUSB0"
EOF

    chown "$User:$Group" "$CONFIG_FILE"
    chmod 600 "$CONFIG_FILE"
    echo "Configuration file created at $CONFIG_FILE"
}

# Handle the update process for an existing installation.
update_arqut_edge() {
    local was_active=false
    if systemctl is-active --quiet arqut-edge; then
        was_active=true
        echo "Stopping service for update..."
        systemctl stop arqut-edge
    fi

    echo "Updating arqut-edge..."
    download_arqut_edge

    if ! systemctl status arqut-edge.service &> /dev/null; then
        local docker_available=false
        if is_docker_installed; then
            docker_available=true
        fi
        setup_systemd "$docker_available"
    fi

    if [ "$was_active" = true ]; then
        echo "Restarting service..."
        systemctl start arqut-edge
        echo "arqut-edge service has been restarted."
    else
        echo "arqut-edge has been updated. The service was not running, so it was not restarted."
    fi
}


# --- Docker Management ---

# Check if Docker is installed and running.
is_docker_installed() {
    if command -v docker &>/dev/null && docker --version &>/dev/null; then
        echo "Docker is already installed: $(docker --version | head -n 1)"
        return 0
    else
        return 1
    fi
}

# Install Docker on Debian or Ubuntu.
install_docker_debian_family() {
    local distro="$1" # "ubuntu" or "debian"
    echo "Installing Docker for $distro..."
    apt-get update
    apt-get install -y ca-certificates curl gnupg lsb-release
    mkdir -m 0755 -p /etc/apt/keyrings
    curl -fsSL "https://download.docker.com/linux/$distro/gpg" | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
    echo \
        "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/$distro \
        $(. /etc/os-release && echo "$VERSION_CODENAME") stable" | \
        tee /etc/apt/sources.list.d/docker.list > /dev/null
    apt-get update
    apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
    systemctl start docker
    systemctl enable docker

    if ! getent group docker > /dev/null 2>&1; then
        groupadd docker
        echo "Created docker group"
    fi
    echo "Docker installation for $distro completed!"
}

# Handle Docker installation based on OS.
setup_docker() {
    if is_docker_installed; then
        return 0
    fi
    echo "Docker is not installed. Installing Docker..."

    local os_id
    os_id="$(grep '^ID=' /etc/os-release | cut -d= -f2 | tr -d '"')"

    case "$os_id" in
        ubuntu)
            install_docker_debian_family "ubuntu"
            ;;
        debian)
            install_docker_debian_family "debian"
            ;;
        raspbian)
            echo "Installing Docker for Raspberry Pi OS using convenience script..."
            curl -fsSL https://get.docker.com -o get-docker.sh
            sh get-docker.sh
            systemctl start docker
            systemctl enable docker
            if ! getent group docker > /dev/null 2>&1; then
                groupadd docker
                echo "Created docker group"
            fi
            rm get-docker.sh
            echo "Docker installation for Raspberry Pi OS completed!"
            ;;
        *)
            echo "Warning: Unsupported OS for automatic Docker installation: $os_id"
            echo "Please install Docker manually from https://docs.docker.com/engine/install/"
            return 1
            ;;
    esac

    echo "Note: Docker has been installed. The arqut-edge service will have Docker access."
}


# --- System Integration ---

# Setup systemd service with optional Docker access.
setup_systemd() {
    local docker_available=${1:-false}
    local service_config

    if [ "$docker_available" = true ]; then
        # Service file with Docker support
        service_config="[Unit]
Description=arqut-edge service
After=network-online.target docker.service
Wants=network-online.target docker.service

[Service]
Type=simple
User=$User
Group=$Group
SupplementaryGroups=docker
ExecStart=$INSTALL_DIR/arqut-edge --config $CONFIG_FILE
WorkingDirectory=$INSTALL_DIR
NoNewPrivileges=false
CapabilityBoundingSet=CAP_NET_ADMIN
AmbientCapabilities=CAP_NET_ADMIN
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
"
    else
        # Service file without Docker support
        service_config="[Unit]
Description=arqut-edge service
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=$User
Group=$Group
ExecStart=$INSTALL_DIR/arqut-edge --config $CONFIG_FILE
WorkingDirectory=$INSTALL_DIR
NoNewPrivileges=false
CapabilityBoundingSet=CAP_NET_ADMIN
AmbientCapabilities=CAP_NET_ADMIN
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
"
    fi

    echo "$service_config" > /etc/systemd/system/arqut-edge.service

    echo "Reloading systemd daemon and enabling service..."
    systemctl daemon-reload
    systemctl enable arqut-edge
}

# Create user-friendly command shortcuts in /usr/local/bin.
create_shortcuts() {
    echo "Creating command shortcuts..."

    cat > /usr/local/bin/arqut-edge-start <<'EOF'
#!/bin/bash
set -e

# Default port (change if you modified server_addr in config)
API_PORT=3030

echo "Starting arqut-edge service..."
sudo systemctl start arqut-edge

HOSTIP=$(hostname -I | awk '{print $1}')
TIMEOUT=90
INTERVAL=5
ELAPSED=0

echo "Waiting for arqut-edge to start on port $API_PORT..."
until curl --output /dev/null --silent --head --fail http://localhost:"$API_PORT"; do
    if [ $ELAPSED -ge $TIMEOUT ]; then
        echo "" >&2
        echo "Error: arqut-edge did not respond in time." >&2
        echo "Check logs: journalctl -u arqut-edge" >&2
        echo "If you changed the port, edit this script or check manually." >&2
        exit 1
    fi
    printf '.'
    sleep $INTERVAL
    ELAPSED=$((ELAPSED + INTERVAL))
done

echo ""
echo "Service started successfully!"
echo "Open: http://$HOSTIP:$API_PORT"
EOF
    chmod +x /usr/local/bin/arqut-edge-start

    cat > /usr/local/bin/arqut-edge-stop <<'EOF'
#!/bin/bash
echo "Stopping arqut-edge service..."
sudo systemctl stop arqut-edge
echo "Service stopped."
EOF
    chmod +x /usr/local/bin/arqut-edge-stop

    cat > /usr/local/bin/arqut-edge-restart <<'EOF'
#!/bin/bash
echo "Restarting arqut-edge service..."
sudo systemctl restart arqut-edge
echo "Service restarted."
EOF
    chmod +x /usr/local/bin/arqut-edge-restart

    cat > /usr/local/bin/arqut-edge-logs <<'EOF'
#!/bin/bash
echo "Showing arqut-edge logs (Ctrl+C to exit)..."
sudo journalctl -u arqut-edge -f
EOF
    chmod +x /usr/local/bin/arqut-edge-logs

    cat > /usr/local/bin/arqut-edge-status <<'EOF'
#!/bin/bash
sudo systemctl status arqut-edge --no-pager
EOF
    chmod +x /usr/local/bin/arqut-edge-status

    cat > /usr/local/bin/arqut-edge-uninstall <<'EOF'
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
read -rp "Proceed with uninstall? [y/N] " confirm
if [[ ! "$confirm" =~ ^[yY]$ ]]; then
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
sudo rm -f /usr/local/bin/arqut-edge-{start,stop,restart,logs,status,uninstall}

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
    chmod +x /usr/local/bin/arqut-edge-uninstall

    echo "Shortcuts created: arqut-edge-start, arqut-edge-stop, arqut-edge-restart, arqut-edge-logs, arqut-edge-status, arqut-edge-uninstall"
}


# --- Main Script Execution ---
main() {
    echo "========================================"
    echo "  arqut-edge Installer"
    echo "========================================"
    echo ""

    if ! check_os; then
        echo "Installation aborted due to incompatible OS."
        exit 1
    fi

    check_dependencies

    if is_installed; then
        read -rp "arqut-edge is already installed. Do you want to update it? [y/N] " update_choice
        if [[ "$update_choice" =~ ^[yY]$ ]]; then
            update_arqut_edge
            create_shortcuts
            echo "arqut-edge updated successfully."
        else
            echo "Update cancelled."
        fi
    else
        echo "Performing new installation of arqut-edge."
        download_arqut_edge
        create_config

        local docker_available=false
        if is_docker_installed; then
            echo "Docker is already available for arqut-edge."
            docker_available=true
        else
            read -rp "Docker is not installed. Do you want to install Docker now? [y/N] " docker_choice
            if [[ "$docker_choice" =~ ^[yY]$ ]]; then
                if setup_docker; then
                    docker_available=true
                fi
            else
                echo "Skipping Docker installation. arqut-edge will run without Docker capabilities."
            fi
        fi

        setup_systemd "$docker_available"
        create_shortcuts
        echo "arqut-edge has been installed and configured successfully."
    fi

    echo ""
    echo "========================================"
    echo "  Installation Summary"
    echo "========================================"
    echo "  Service user:    $User"
    echo "  Install dir:     $INSTALL_DIR"
    echo "  Config file:     $CONFIG_FILE"
    echo "  Default port:    3030"
    echo ""
    echo "  Commands:"
    echo "    arqut-edge-start    - Start the service"
    echo "    arqut-edge-stop     - Stop the service"
    echo "    arqut-edge-restart  - Restart the service"
    echo "    arqut-edge-logs     - View service logs"
    echo "    arqut-edge-status   - Check service status"
    echo "    arqut-edge-uninstall - Remove arqut-edge"
    echo "========================================"
}

# Pass all script arguments to the main function.
main "$@"
