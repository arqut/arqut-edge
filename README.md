# Arqut Edge

**Arqut Edge** is a lightweight edge computing gateway that connects your local services to the Arqut cloud platform. It provides secure remote access and proxy capabilities for self-hosted applications, home automation, and edge computing scenarios.

## Features

- **Secure Remote Access**: Connect to your local services from anywhere via the Arqut cloud
- **Service Proxy**: Route traffic to local services through a secure tunnel
- **Smart Connectivity**: Establishes direct peer-to-peer connections when possible, falls back to relay for CGNAT environments
- **Docker Integration**: Simplify setup for Node-RED, MQTT, and Zigbee2MQTT containers
- **Home Assistant Add-on**: Native integration with Home Assistant
- **Access Sharing**: Easily share and revoke access to specific services with other users

## Installation

Choose the installation method that fits your needs:

| Method | Best For | Guide |
|--------|----------|-------|
| **Install Script** | Quick setup with sensible defaults | See below |
| **Manual Installation** | Full control, custom environments | [installation.md](installation.md) |

### Using the Install Script

Download and review the script before running:

```bash
# Download the script
wget https://raw.githubusercontent.com/arqut/arqut-edge/main/docs/install.sh

# Review it
less install.sh

# Run it
sudo bash install.sh
```

The script will:
- Auto-detect your CPU architecture
- Download the latest arqut-edge binary
- Create the installation directory at `/opt/arqut`
- Set up a systemd service (auto-detects Docker)
- Create convenience commands
- Optionally install Docker (prompts for confirmation)

### Manual Installation

For step-by-step instructions with full control over each step, see the [Manual Installation Guide](installation.md).

### Start the Service

```bash
arqut-edge-start
```

Then open `http://<your-ip>:3030` in your browser.

## System Requirements

- **OS**: Ubuntu, Debian, or Raspberry Pi OS
- **Architecture**: x86_64 (amd64), ARM64 (aarch64), ARMv7, ARMv6, i386
- **Memory**: 256MB RAM minimum (512MB recommended)
- **Storage**: 100MB for application + database storage
- **Optional**: Docker for Node-RED, MQTT, and Zigbee2MQTT integration

## Configuration

Configuration is stored in `/opt/arqut/arqutedge.yaml`:

```yaml
# Server settings
server_addr: ":3030"               # HTTP server listen address
db_path: "/opt/arqut/db/arqut.db"  # SQLite database path
cloud_url: "https://api.arqut.com" # Arqut cloud server
log_level: "info"                  # debug, info, warn, error

# Authentication (set after cloud registration)
api_key: ""

# Edge API key (auto-generated if empty)
edge_api_key: ""

# Integrations (optional)
# integrations:
#   zigbee2mqtt:
#     device: "/dev/ttyUSB0"
```

### Environment Variable Overrides

These environment variables take precedence over YAML configuration:

| Variable | Description |
|----------|-------------|
| `ARQUT_API_KEY` | API key for cloud authentication |
| `ARQUT_CLOUD_URL` | Cloud server URL |
| `ARQUT_LOG_LEVEL` | Logging level |

## Management Commands

After installation, these commands are available:

| Command | Description | Install Script | Manual |
|---------|-------------|:--------------:|:------:|
| `arqut-edge-start` | Start the service and wait for it to be ready | Yes | Yes |
| `arqut-edge-stop` | Stop the service | Yes | Yes |
| `arqut-edge-restart` | Restart the service | Yes | Yes |
| `arqut-edge-logs` | View service logs (live) | Yes | - |
| `arqut-edge-status` | Check service status | Yes | - |
| `arqut-edge-uninstall` | Remove arqut-edge completely | Yes | Yes |

### Manual Service Control

```bash
# Start/stop/restart
sudo systemctl start arqut-edge
sudo systemctl stop arqut-edge
sudo systemctl restart arqut-edge

# View logs
journalctl -u arqut-edge -f

# Check status
sudo systemctl status arqut-edge
```

## Updating

### Using the Install Script

Run the install script again - it will detect the existing installation and prompt to update:

```bash
# Re-download latest script
wget -O install.sh https://raw.githubusercontent.com/arqut/arqut-edge/main/docs/install.sh

# Run it
sudo bash install.sh
```

### Manual Update

```bash
# Stop service
sudo systemctl stop arqut-edge

# Auto-detect architecture and download
case $(uname -m) in
  x86_64)  ARCH="amd64" ;;
  aarch64) ARCH="aarch64" ;;
  armv7l)  ARCH="armv7" ;;
  armv6l)  ARCH="armv6" ;;
  *)       ARCH="amd64" ;;
esac

VERSION="v0.5.1"  # Check releases for latest

wget -O /tmp/arqut-edge \
  "https://github.com/arqut/arqut-edge/releases/download/${VERSION}/arqut-edge_linux-${ARCH}"

sudo mv /tmp/arqut-edge /opt/arqut/arqut-edge
sudo chmod +x /opt/arqut/arqut-edge

# Start service
sudo systemctl start arqut-edge
```

## Troubleshooting

| Issue | Solution |
|-------|----------|
| Service won't start | Check logs: `journalctl -u arqut-edge -b` |
| "group docker not found" | Recreate service file without Docker support (see [installation.md](installation.md#5-create-systemd-service-run-as-non-root-with-scoped-privileges)) |
| Permission denied | Run: `sudo chown -R $USER:$USER /opt/arqut` |
| Port already in use | Change `server_addr` in config or stop conflicting service |
| Docker features not working | Ensure Docker is running and service has `docker` group |
| Can't connect to cloud | Check `cloud_url` and network connectivity |

## Security Considerations

- Configuration file (`arqutedge.yaml`) contains secrets and is set to `0600` permissions
- The service runs as a non-root user with minimal capabilities
- `CAP_NET_ADMIN` capability is granted for network management features
- Docker group membership (if enabled) provides root-equivalent access to containers

## Releases

Download binaries from [GitHub Releases](https://github.com/arqut/arqut-edge/releases).

Available builds:
- `arqut-edge_linux-amd64` - 64-bit Intel/AMD
- `arqut-edge_linux-aarch64` - 64-bit ARM (Raspberry Pi 4/5)
- `arqut-edge_linux-armv7` - 32-bit ARM (Raspberry Pi 2/3)
- `arqut-edge_linux-armv6` - Legacy ARM (Raspberry Pi 1/Zero)
- `arqut-edge_linux-i386` - 32-bit Intel/AMD

## Support

- **Issues**: [GitHub Issues](https://github.com/arqut/arqut-edge/issues)

## License

Proprietary - Enterprise License
