#!/bin/sh
# =============================================================================
# Installation Script for ASUS Merlin Network Management System
# =============================================================================

set -u

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TARGET_DIR="/jffs/scripts"

log_info() { echo "[INFO] $*"; }
log_warn() { echo "[WARN] $*"; }
log_error() { echo "[ERROR] $*"; }

install_scripts() {
    log_info "Installing ASUS Merlin Network Management System..."

    # Check prerequisites
    if [ "$(nvram get jffs2_scripts)" != "1" ]; then
        log_error "JFFS custom scripts are not enabled!"
        log_error "Please enable in admin GUI: Administration -> Configuration -> Allow JFFS custom scripts"
        return 1
    fi

    # Create target directory
    mkdir -p "$TARGET_DIR"

    # Copy common.sh first (required by other scripts)
    if [ -f "$SCRIPT_DIR/common.sh" ]; then
        cp "$SCRIPT_DIR/common.sh" "$TARGET_DIR/"
        chmod +x "$TARGET_DIR/common.sh"
        log_info "Installed common.sh"
    fi

    # Copy wan-failover.sh
    if [ -f "$SCRIPT_DIR/wan-failover.sh" ]; then
        cp "$SCRIPT_DIR/wan-failover.sh" "$TARGET_DIR/"
        chmod +x "$TARGET_DIR/wan-failover.sh"
        log_info "Installed wan-failover.sh"
    fi

    # Copy domain_vpn_routing.sh
    if [ -f "$SCRIPT_DIR/domain_vpn_routing.sh" ]; then
        cp "$SCRIPT_DIR/domain_vpn_routing.sh" "$TARGET_DIR/"
        chmod +x "$TARGET_DIR/domain_vpn_routing.sh"
        log_info "Installed domain_vpn_routing.sh"
    fi

    # Setup wan-event hook for both scripts
    local hook_file="$TARGET_DIR/wan-event"
    mkdir -p "$(dirname "$hook_file")"

    if [ ! -f "$hook_file" ]; then
        cat > "$hook_file" << 'HOOK'
#!/bin/sh
# ASUS Merlin Network Management System Event Hook

case "$1" in
    start)
        sh /jffs/scripts/wan-failover.sh run &
        sh /jffs/scripts/domain_vpn_routing.sh run &
        ;;
    stop)
        pkill -f "wan-failover.sh" 2>/dev/null || true
        pkill -f "domain_vpn_routing.sh" 2>/dev/null || true
        ;;
    switch|wan-up|wan-down)
        sh /jffs/scripts/wan-failover.sh cron
        ;;
esac
exit 0
HOOK
        chmod +x "$hook_file"
        log_info "Created wan-event hook"
    fi

    # Setup aliases in profile.add
    local profile_file="$JFFS_CONFIGS/profile.add"
    mkdir -p "$(dirname "$profile_file")"

    local aliases_added=0

    if ! grep -q "^alias wan-failover=" "$profile_file" 2>/dev/null; then
        echo 'alias wan-failover="sh /jffs/scripts/wan-failover.sh"' >> "$profile_file"
        log_info "Added wan-failover alias"
        aliases_added=1
    fi

    if ! grep -q "^alias domain-vpn=" "$profile_file" 2>/dev/null; then
        echo 'alias domain-vpn="sh /jffs/scripts/domain_vpn_routing.sh"' >> "$profile_file"
        log_info "Added domain-vpn alias"
        aliases_added=1
    fi

    if [ $aliases_added -eq 0 ]; then
        log_info "Aliases already exist in profile.add"
    fi

    # Source profile to apply aliases immediately
    . /jffs/configs/profile.add 2>/dev/null || true

    log_info ""
    log_info "Installation complete!"
    log_info ""
    log_info "Available commands:"
    log_info "  wan-failover      - Manage dual WAN failover"
    log_info "  domain-vpn        - Manage domain-based VPN routing"
    log_info ""
    log_info "Usage examples:"
    log_info "  wan-failover menu     # Interactive menu"
    log_info "  domain-vpn status     # Show current status"
}

uninstall_scripts() {
    log_info "Uninstalling ASUS Merlin Network Management System..."

    # Remove scripts from target directory
    rm -f "$TARGET_DIR/common.sh" 2>/dev/null || true
    rm -f "$TARGET_DIR/wan-failover.sh" 2>/dev/null || true
    rm -f "$TARGET_DIR/domain_vpn_routing.sh" 2>/dev/null || true

    # Remove from wan-event hook
    if [ -f "$hook_file" ]; then
        sed -i '/wan-failover/d; /domain_vpn_routing/d' "$hook_file" 2>/dev/null || true
    fi

    # Remove aliases from profile.add
    local profile_file="$JFFS_CONFIGS/profile.add"
    if [ -f "$profile_file" ]; then
        sed -i '/^alias wan-failover=/d; /^alias domain-vpn=/d' "$profile_file" 2>/dev/null || true
    fi

    log_info "Uninstallation complete!"
    log_info ""
    log_info "Note: Configuration files are preserved at:"
    log_info "  /jffs/configs/wan-failover.conf"
    log_info "  /jffs/configs/domain_vpn_routing/"
}

# Main
case "${1:-install}" in
    install)   install_scripts ;;
    uninstall) uninstall_scripts ;;
    *)         echo "Usage: $0 {install|uninstall}"; exit 1 ;;
esac
