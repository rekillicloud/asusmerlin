#!/bin/sh
# =============================================================================
# ASUS Merlin Domain VPN Routing Script v3.2.3
# =============================================================================
# Enables intelligent domain-based routing through specific interfaces
# =============================================================================

set -u

# =============================================================================
# CONSTANTS AND PATHS
# =============================================================================

readonly ALIAS="domain_vpn_routing"
readonly VERSION="v3.2.3"
readonly GLOBALCONFIGFILE="/jffs/configs/domain_vpn_routing/global.conf"
readonly CONFIGFILE="/jffs/configs/domain_vpn_routing/domain_vpn_routing.conf"
readonly ASNFILE="/jffs/configs/domain_vpn_routing/asn.conf"
readonly POLICYDIR="/jffs/configs/domain_vpn_routing/policies"

# AdGuardHome integration
readonly ADGUARDHOMELOGFILE="/tmp/log/adguardhome.json"
readonly CHECKPOINTFILE="/jffs/configs/domain_vpn_routing/checkpoint.txt"

# Default configuration values
DEFAULT_CHECKINTERVAL=5
DEFAULT_BOOTDELAYTIMER=0

# Routing table IDs
readonly VPN_WAN0_TABLE=200
readonly VPN_WAN1_TABLE=201

# =============================================================================
# SCRIPT INITIALIZATION
# =============================================================================

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

# Try to source common functions
if [ -f "$SCRIPT_DIR/common.sh" ]; then
    . "$SCRIPT_DIR/common.sh"
else
    log_info() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] [INFO] $*" >&2; }
    log_warn() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] [WARN] $*" >&2; }
    log_error() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] [ERROR] $*" >&2; }
fi

# =============================================================================
# CONFIGURATION FUNCTIONS
# =============================================================================

load_global_config() {
    if [ ! -f "$GLOBALCONFIGFILE" ]; then
        create_global_config
        return
    fi
    . "$GLOBALCONFIGFILE"
}

create_global_config() {
    mkdir -p "$(dirname "$GLOBALCONFIGFILE")"
    cat > "$GLOBALCONFIGFILE" << 'EOF'
# Global Domain VPN Routing Configuration

CHECKINTERVAL=5
BOOTDELAYTIMER=0
DNS_SERVER=8.8.8.8
ENABLE_ADGUARDHOME_LOGGING=1
EOF
}

load_policy_config() {
    if [ ! -f "$CONFIGFILE" ]; then
        touch "$CONFIGFILE"
        chmod 666 "$CONFIGFILE"
    fi
}

# =============================================================================
# POLICY MANAGEMENT FUNCTIONS
# =============================================================================

create_policy() {
    local policy_name="$1"

    # Remove invalid characters from name
    policy_name=$(echo "$policy_name" | tr -cd 'a-zA-Z0-9_-')

    if [ -z "$policy_name" ]; then
        log_error "Invalid policy name"
        return 1
    fi

    local policy_file="$POLICYDIR/policy_${policy_name}_domainlist"

    if [ -f "$policy_file" ]; then
        log_error "Policy '$policy_name' already exists"
        return 1
    fi

    # Create directories if needed
    mkdir -p "$POLICYDIR"

    # Collect domains from user
    echo "Enter domains (one per line, empty line to finish):"
    local domain_list=""
    while true; do
        read -r domain
        [ -z "$domain" ] && break
        domain_list="${domain_list}${domain}"$'\n'
    done

    # Save domain list
    echo -n "$domain_list" > "$policy_file"

    # Select interface
    echo ""
    echo "Select interface for routing:"
    echo "1. wan0 (Primary WAN)"
    echo "2. wan1 (Secondary WAN)"
    local wgc_count=$(nvram get wgc_enable 2>/dev/null | tr -cd '0-9' || echo "0")
    for i in $(seq 1 $wgc_count); do
        if nvram get "wgc${i}_enable" 2>/dev/null | grep -q "1"; then
            echo "$((i+2)). wgc$i (WireGuard Client)"
        fi
    done
    local ovpn_count=$(nvram get ovpncl_enable 2>/dev/null | tr -cd '0-9' || echo "0")
    for i in $(seq 1 $ovpn_count); do
        if nvram get "ovpncl${i}_enable" 2>/dev/null | grep -q "1"; then
            echo "$((i+wgc_count+3)). ovpncl$i (OpenVPN Client)"
        fi
    done

    read -r choice
    local interface=""
    case "$choice" in
        1) interface="wan0" ;;
        2) interface="wan1" ;;
        *) interface="wgc$((choice-2))" ;;
    esac

    # Add to config file
    echo "${policy_name}|1||${interface}|1|0|0" >> "$CONFIGFILE"

    log_info "Policy '$policy_name' created with interface $interface"
}

delete_policy() {
    local policy_name="$1"
    local policy_file="$POLICYDIR/policy_${policy_name}_domainlist"

    if [ ! -f "$policy_file" ]; then
        log_error "Policy '$policy_name' not found"
        return 1
    fi

    # Remove from config
    sed -i "/^${policy_name}|/d" "$CONFIGFILE"

    # Remove policy files
    rm -f "$policy_file" "${policy_file}.bak"
    rm -f "$POLICYDIR/policy_${policy_name}_domaintoIP"
    rm -f "$POLICYDIR/policy_${policy_name}.ipset"
    rm -f "$POLICYDIR/policy_${policy_name}-v6.ipset"

    # Clean up iptables rules
    iptables_del_chain "policy_${policy_name}"

    log_info "Policy '$policy_name' deleted"
}

backup_policy() {
    local backup_dir="/tmp/policy_backup_$(date +%s)"
    mkdir -p "$backup_dir"

    cp -r "$POLICYDIR"/* "$backup_dir/" 2>/dev/null || true
    cp "$CONFIGFILE" "$backup_dir/" 2>/dev/null || true
    cp "$GLOBALCONFIGFILE" "$backup_dir/" 2>/dev/null || true

    echo "Backup created at: $backup_dir"
}

restore_policy() {
    local backup_dir="$1"

    if [ ! -d "$backup_dir" ]; then
        log_error "Backup directory not found: $backup_dir"
        return 1
    fi

    # Stop script if running
    if [ -f "/var/lock/domain_vpn_routing.lock" ]; then
        log_warn "Stopping script for restore..."
        kill_script 2>/dev/null || true
    fi

    # Restore files
    cp -r "$backup_dir/"* "$POLICYDIR/" 2>/dev/null || true
    cp "$backup_dir/domain_vpn_routing.conf" "$CONFIGFILE" 2>/dev/null || true
    cp "$backup_dir/global.conf" "$GLOBALCONFIGFILE" 2>/dev/null || true

    # Re-create IPTables rules
    reapply_all_rules

    log_info "Policy restored from: $backup_dir"
}

reapply_all_rules() {
    # Flush all policy chains
    for chain in $(iptables -t mangle -L PREROUTING -n 2>/dev/null | grep "^policy_" | awk '{print $1}'); do
        iptables_del_chain "$chain" 2>/dev/null || true
    done

    # Recreate rules for all policies
    while IFS='|' read -r name enabled domains interface verbose private add_cnames; do
        [ "$enabled" != "1" ] && continue
        update_routing "$name"
    done < "$CONFIGFILE"
}

# =============================================================================
# DNS QUERY FUNCTIONS
# =============================================================================

query_domain() {
    local domain="$1"
    local dns_server="${2:-8.8.8.8}"

    # Use dig with DoT if available
    if command -v /opt/bin/dig >/dev/null 2>&1; then
        /opt/bin/dig "@$dns_server" +short "+time=5" "+tries=1" "$domain" A 2>/dev/null
    elif command -v /usr/bin/dig >/dev/null 2>&1; then
        /usr/bin/dig "@$dns_server" +short "+time=5" "+tries=1" "$domain" A 2>/dev/null
    else
        nslookup "$domain" "$dns_server" 2>/dev/null | awk '/^Address:/{print $2}'
    fi
}

query_domain_aaaa() {
    local domain="$1"
    local dns_server="${2:-2001:4860:4860::8888}"

    if command -v /opt/bin/dig >/dev/null 2>&1; then
        /opt/bin/dig "@$dns_server" +short "+time=5" "+tries=1" "$domain" AAAA 2>/dev/null
    elif command -v /usr/bin/dig >/dev/null 2>&1; then
        /usr/bin/dig "@$dns_server" +short "+time=5" "+tries=1" "$domain" AAAA 2>/dev/null
    else
        nslookup "$domain" "$dns_server" 2>/dev/null | awk '/^IPv6 address:/{print $2}'
    fi
}

query_domain_with_dot() {
    local domain="$1"
    local dot_servers="cloudflare-dns.com dns.google"

    # Try each DoT server
    for server in $dot_servers; do
        if result=$(/opt/bin/dig "@$server" +short "+tls" "+time=5" "+tries=1" "$domain" A 2>/dev/null) && [ -n "$result" ]; then
            echo "$result"
            return 0
        fi
    done

    # Fallback to regular DNS
    query_domain "$domain"
}

# =============================================================================
# ADGUARDHOME LOG PARSING
# =============================================================================

parse_adguardhome_logs() {
    local start_checkpoint="${1:-0}"
    local end_checkpoint=$(date +%s)

    if [ ! -f "$ADGUARDHOMELOGFILE" ]; then
        return 0
    fi

    # Get checkpoint, default to 0 if not exists
    [ -z "$start_checkpoint" ] && start_checkpoint=0

    # Parse logs since last checkpoint using jq
    if command -v jq >/dev/null 2>&1; then
        grep -E '"Type":1|"QT":"A"' "$ADGUARDHOMELOGFILE" | \
            while read -r line; do
                local timestamp=$(echo "$line" | jq -r '.T // empty' 2>/dev/null)
                local qtype=$(echo "$line" | jq -r '.QT // empty' 2>/dev/null)
                [ "$qtype" = "A" ] && echo "$line"
            done
    fi

    # Update checkpoint
    echo "$end_checkpoint" > "$CHECKPOINTFILE"
}

# =============================================================================
# IPSET MANAGEMENT FUNCTIONS
# =============================================================================

create_ipset() {
    local policy_name="$1"
    local ip_list_file="$POLICYDIR/policy_${policy_name}_domaintoIP"

    [ ! -f "$ip_list_file" ] && return 0

    # Create IPv4 IPSet
    ipset create "policy_${policy_name}" hash:ip family inet maxelem 65536 2>/dev/null || true
    ipset flush "policy_${policy_name}"

    # Add IPs to set
    while read -r line; do
        local ip=$(echo "$line" | cut -d'>' -f3)
        [ -n "$ip" ] && validate_ip "$ip" && ipset add "policy_${policy_name}" "$ip"
    done < "$ip_list_file"

    # Save backup
    ipset_save "policy_${policy_name}" "$POLICYDIR/policy_${policy_name}.ipset"

    # Create IPv6 IPSet if needed
    local has_ipv6=0
    while read -r line; do
        if echo "$line" | grep -qE ':|::'; then
            has_ipv6=1
            break
        fi
    done < "$ip_list_file"

    if [ "$has_ipv6" = "1" ]; then
        ipset create "policy_${policy_name}-v6" hash:ip family inet6 maxelem 65536 2>/dev/null || true
        ipset flush "policy_${policy_name}-v6"

        while read -r line; do
            local ip=$(echo "$line" | cut -d'>' -f3)
            if echo "$ip" | grep -qE ':|::'; then
                ipset add "policy_${policy_name}-v6" "$ip"
            fi
        done < "$ip_list_file"

        ipset_save "policy_${policy_name}-v6" "$POLICYDIR/policy_${policy_name}-v6.ipset"
    fi
}

destroy_ipset() {
    local policy_name="$1"

    ipset destroy "policy_${policy_name}" 2>/dev/null || true
    ipset destroy "policy_${policy_name}-v6" 2>/dev/null || true
}

# =============================================================================
# ROUTING DIRECTOR FUNCTIONS
# =============================================================================

update_routing() {
    local policy_name="$1"
    local config_line=""
    local interface="wan0"
    local fwmark=0x10000000

    # Get policy configuration
    while IFS='|' read -r name enabled domains ifname verbose private add_cnames; do
        [ "$name" = "$policy_name" ] && config_line="$line" && interface="${ifname:-wan0}"
    done < "$CONFIGFILE"

    # Determine FWMark based on interface
    case "$interface" in
        wan0) fwmark=$WAN0_MARK ;;
        wan1) fwmark=$WAN1_MARK ;;
        wgc*)
            local num=$(echo "$interface" | tr -cd '0-9')
            fwmark=$((0x20000000 + num * 0x1000000))
            ;;
        ovpncl*)
            local num=$(echo "$interface" | tr -cd '0-9')
            fwmark=$((0x30000000 + num * 0x1000000))
            ;;
    esac

    # Get policy file path
    local ip_list_file="$POLICYDIR/policy_${policy_name}_domaintoIP"

    if [ ! -f "$ip_list_file" ]; then
        log_warn "No IP list found for policy '$policy_name'"
        return 1
    fi

    # Create/update IPSet
    create_ipset "$policy_name"

    # Update IPTables rules
    iptables_del_chain "policy_${policy_name}"
    iptables -t mangle -A PREROUTING \
        -m set --match-set "policy_${policy_name}" dst \
        -j MARK --set-xmark "${fwmark}/0xffffffff" 2>/dev/null || true

    # Update routing table
    local table=$VPN_WAN0_TABLE
    case "$interface" in
        wan1) table=$VPN_WAN1_TABLE ;;
    esac

    ip_rule_del_fwmark "$fwmark" "$table" 2>/dev/null || true
    ip_rule_add_fwmark "$fwmark" "$table" 300

    log_info "Updated routing for policy '$policy_name' via $interface"
}

# =============================================================================
# QUERY POLICY FUNCTIONS
# =============================================================================

query_policy() {
    local policy_name="$1"

    # Check if script is enabled
    check_script_status || return 1

    # Wait for network stability
    wait_for_network 60 || {
        log_warn "Network not ready, skipping policy query"
        return 0
    }

    local domain_list_file="$POLICYDIR/policy_${policy_name}_domainlist"
    [ ! -f "$domain_list_file" ] && {
        log_error "Domain list not found for '$policy_name'"
        return 1
    }

    # Check interface status
    check_wan_status || return 0

    # Read domains and query IPs
    local temp_file="/tmp/policy_${policy_name}_temp"
    > "$temp_file"

    while read -r domain; do
        [ -z "$domain" ] && continue

        # Query IPv4
        local ipv4=$(query_domain "$domain")
        for ip in $ipv4; do
            echo "${domain}>>${ip}" >> "$temp_file"
        done

        # Query IPv6
        local ipv6=$(query_domain_aaaa "$domain")
        for ip in $ipv6; do
            echo "${domain}>>${ip}" >> "$temp_file"
        done

    done < "$domain_list_file"

    # Compare with existing and update if changed
    local current_ips="$POLICYDIR/policy_${policy_name}_domaintoIP"

    if [ -f "$current_ips" ]; then
        if diff "$temp_file" "$current_ips" >/dev/null 2>&1; then
            rm -f "$temp_file"
            log_info "No changes for policy '$policy_name'"
            return 0
        fi
    fi

    # Update IP list file
    mv "$temp_file" "$current_ips"

    # Update IPSet and routing
    update_routing "$policy_name"

    log_info "Policy '$policy_name' updated with $(wc -l < "$current_ips") IPs"
}

# =============================================================================
# ASN-BASED ROUTING FUNCTIONS
# =============================================================================

create_asn_policy() {
    local asn="$1"
    local policy_name="asn_${asn}"

    # Query BGP API for ASN IP ranges
    log_info "Querying BGP data for ASN $asn..."

    local temp_ips="/tmp/asn_${asn}_ips"

    if command -v jq >/dev/null 2>&1; then
        curl -s "https://api.bgpview.io/asn/${asn}/prefixes" | \
            jq -r '.data.ipv4_prefixes[].ip_prefix // empty' > "$temp_ips"
    else
        log_error "jq required for ASN queries"
        return 1
    fi

    if [ ! -s "$temp_ips" ]; then
        log_error "No prefixes found for ASN $asn"
        rm -f "$temp_ips"
        return 1
    fi

    # Create policy directory and files
    mkdir -p "$POLICYDIR"

    local domain_list="$POLICYDIR/policy_${policy_name}_domainlist"
    local ip_file="$POLICYDIR/policy_${policy_name}_domaintoIP"

    # Create empty domain list (ASNs use IPs directly)
    > "$domain_list"

    # Convert IP prefixes to individual IPs for routing
    > "$ip_file"
    while read -r prefix; do
        echo "asn_${asn}>>${prefix}" >> "$ip_file"
    done < "$temp_ips"

    rm -f "$temp_ips"

    # Add to config
    echo "${policy_name}|1||wan0|1|0|0" >> "$CONFIGFILE"

    log_info "ASN policy '$policy_name' created with $(wc -l < "$ip_file") IP ranges"
}

query_asn_policy() {
    local asn="$1"
    create_asn_policy "$asn"
}

# =============================================================================
# CHECK FUNCTIONS
# =============================================================================

check_script_status() {
    # Check required binaries
    for cmd in dig ipset iptables; do
        if ! command -v "$cmd" >/dev/null 2>&1; then
            log_error "Required binary not found: $cmd"
            return 1
        fi
    done

    return 0
}

check_wan_status() {
    local wan_connected=0

    # Check WAN0
    if is_wan_connected 0; then
        wan_connected=1
    fi

    # Check WAN1
    if is_wan_connected 1; then
        wan_connected=1
    fi

    # Check VPN clients
    for client in $(get_openvpn_clients); do
        if is_vpn_active "$client"; then
            wan_connected=1
            break
        fi
    done

    if [ "$wan_connected" = "0" ]; then
        log_warn "No WAN or VPN interfaces are connected"
        return 1
    fi

    return 0
}

wait_for_network() {
    local timeout="${1:-60}"
    local elapsed=0

    while [ $elapsed -lt $timeout ]; do
        if ip route show default 2>/dev/null | grep -q "via"; then
            return 0
        fi
        sleep 5
        elapsed=$((elapsed + 5))
    done

    log_error "Timeout waiting for network"
    return 1
}

# =============================================================================
# CRON JOB FUNCTIONS
# =============================================================================

setup_cron_job() {
    local action="${1:-create}"
    local cron_file="$JFFS_CONFIGS/crontabs/root"

    mkdir -p "$(dirname "$cron_file")"

    if [ "$action" = "delete" ]; then
        grep -v "domain_vpn_routing.sh" "$cron_file" > "${cron_file}.tmp" 2>/dev/null || true
        mv "${cron_file}.tmp" "$cron_file" 2>/dev/null || true
        crontab "$cron_file" 2>/dev/null || true
        return
    fi

    if ! grep -q "domain_vpn_routing.sh" "$cron_file" 2>/dev/null; then
        echo "*/${CHECKINTERVAL:-5} * * * * sh /jffs/scripts/domain_vpn_routing.sh cron" >> "$cron_file"
        crontab "$cron_file" 2>/dev/null || true
    fi
}

# =============================================================================
# MENU INTERFACE FUNCTIONS
# =============================================================================

show_menu() {
    cat << 'EOF'
========================================
  Domain VPN Routing v3.2.3
========================================
1. Create Policy
2. Query Policy (Update IPs)
3. Show Policy Status
4. Edit Policy
5. Delete Policy
6. Backup Policies
7. Restore Policies
8. Configure Global Settings
9. Create ASN Policy
10. Query ASN Policy
11. Reapply All Rules
12. Install Script
13. Uninstall Script
14. Status Information
15. Run (Schedule via Cron)
16. Manual Execution
17. Monitor Logs
0. Exit
========================================
EOF
}

show_status() {
    echo ""
    echo "=== Domain VPN Routing Status ==="
    echo ""

    # System info
    get_system_parameters
    echo "Firmware: $FIRMWARE"
    echo "Build: $BUILDNO"
    echo ""

    # Check if script is enabled
    local enabled=$(read_config_var "$GLOBALCONFIGFILE" "ENABLE_SCRIPT" "1")
    echo "Script Enabled: $enabled"

    # Policy count
    local policy_count=$(wc -l < "$CONFIGFILE" 2>/dev/null || echo 0)
    echo "Active Policies: $policy_count"
    echo ""

    # Show policies
    if [ -f "$CONFIGFILE" ]; then
        echo "Policies:"
        while IFS='|' read -r name enabled domains interface verbose private add_cnames; do
            local status="enabled"
            [ "$enabled" != "1" ] && status="disabled"
            echo "  $name [$status] -> $interface"
        done < "$CONFIGFILE"
    fi

    echo ""
}

# =============================================================================
# MAIN FUNCTIONS
# =============================================================================

run_query_policy() {
    # Load configuration
    load_global_config
    load_policy_config

    # Wait for boot delay
    local uptime=$(get_uptime_seconds)
    if [ $uptime -lt "${BOOTDELAYTIMER:-0}" ]; then
        sleep $((${BOOTDELAYTIMER:-0} - uptime))
    fi

    log_info "Starting domain query loop (interval: ${CHECKINTERVAL:-5}m)"

    while true; do
        # Query all enabled policies
        while IFS='|' read -r name enabled domains interface verbose private add_cnames; do
            [ "$enabled" != "1" ] && continue
            query_policy "$name"
        done < "$CONFIGFILE"

        # Check AdGuardHome logs if enabled
        if [ "${ENABLE_ADGUARDHOME_LOGGING:-0}" = "1" ]; then
            parse_adguardhome_logs
        fi

        sleep $((${CHECKINTERVAL:-5} * 60))
    done
}

install_script() {
    log_info "Installing Domain VPN Routing..."

    # Create directories
    mkdir -p "$POLICYDIR"
    mkdir -p "$(dirname "$CONFIGFILE")"

    # Create config files if not exist
    load_global_config
    load_policy_config

    # Setup cron job
    setup_cron_job "create"
    log_info "Cron job installed (every ${CHECKINTERVAL:-5} minutes)"

    # Setup alias in profile.add
    local profile_file="$JFFS_CONFIGS/profile.add"
    mkdir -p "$(dirname "$profile_file")"

    if ! grep -q "domain_vpn_routing" "$profile_file" 2>/dev/null; then
        echo 'alias domain-vpn="sh /jffs/scripts/domain_vpn_routing.sh"' >> "$profile_file"
        log_info "Added alias to profile.add"
    fi

    # Setup wan-event hook integration
    local hook_file="/jffs/scripts/wan-event"
    if [ -f "$hook_file" ]; then
        if ! grep -q "domain_vpn_routing" "$hook_file" 2>/dev/null; then
            cat >> "$hook_file" << 'HOOK'

# Domain VPN Routing integration
case "$1" in
    start|stop)
        sh /jffs/scripts/domain_vpn_routing.sh run &
        ;;
esac
HOOK
        fi
    fi

    log_info "Installation complete!"
}

uninstall_script() {
    log_info "Uninstalling Domain VPN Routing..."

    # Remove cron job
    setup_cron_job "delete"

    # Remove from profile.add
    local profile_file="$JFFS_CONFIGS/profile.add"
    if [ -f "$profile_file" ]; then
        sed -i '/domain_vpn_routing/d' "$profile_file" 2>/dev/null || true
    fi

    log_info "Uninstallation complete!"
}

kill_script() {
    # Kill all domain_vpn_routing processes except this one
    local pids=$(pgrep -f "domain_vpn_routing.sh" | grep -v $$)
    if [ -n "$pids" ]; then
        echo "$pids" | xargs kill 2>/dev/null || true
        log_info "Killed running instances"
    else
        log_info "No running instances found"
    fi
}

# =============================================================================
# MAIN ENTRY POINT
# =============================================================================

script_mode() {
    local mode="${1:-menu}"
    shift 2>/dev/null || true

    case "$mode" in
        menu)
            while true; do
                show_menu
                read -r choice
                case "$choice" in
                    1)
                        read -p "Policy name: " pname
                        create_policy "$pname"
                        ;;
                    2)
                        read -p "Policy name: " pname
                        query_policy "$pname"
                        ;;
                    3)
                        show_status
                        ;;
                    4) echo "Edit policy not yet implemented" ;;
                    5)
                        read -p "Policy name: " pname
                        delete_policy "$pname"
                        ;;
                    6) backup_policy ;;
                    7)
                        read -p "Backup directory: " bdir
                        restore_policy "$bdir"
                        ;;
                    8) echo "Global config not yet implemented" ;;
                    9)
                        read -p "ASN number: " asn
                        create_asn_policy "$asn"
                        ;;
                    10)
                        read -p "ASN number: " asn
                        query_asn_policy "$asn"
                        ;;
                    11) reapply_all_rules ;;
                    12) install_script ;;
                    13) uninstall_script ;;
                    14) show_status ;;
                    15) setup_cron_job "create" ;;
                    16) run_query_policy ;;
                    17) tail -f /var/log/messages | grep -i "domain_vpn" ;;
                    0) exit 0 ;;
                    *) echo "Invalid choice" ;;
                esac
                [ "$choice" = "0" ] && break
                echo ""
                read -p "Press Enter to continue..."
            done
            ;;
        run|cron)
            load_global_config
            load_policy_config

            # Wait for boot delay
            local uptime=$(get_uptime_seconds)
            if [ $uptime -lt "${BOOTDELAYTIMER:-0}" ]; then
                log_info "Waiting for boot delay (${BOOTDELAYTIMER}s)..."
                sleep $((${BOOTDELAYTIMER:-0} - uptime))
            fi

            run_query_policy
            ;;
        install)
            load_global_config
            install_script
            ;;
        uninstall)
            kill_script 2>/dev/null
            uninstall_script
            ;;
        querypolicy)
            local policy="$1"
            [ -z "$policy" ] && { echo "Usage: $0 querypolicy <policy_name>"; exit 1; }
            load_global_config
            load_policy_config
            query_policy "$policy"
            ;;
        createpolicy)
            local policy="$1"
            [ -z "$policy" ] && { echo "Usage: $0 createpolicy <policy_name>"; exit 1; }
            create_policy "$policy"
            ;;
        deletepolicy)
            local policy="$1"
            [ -z "$policy" ] && { echo "Usage: $0 deletepolicy <policy_name>"; exit 1; }
            delete_policy "$policy"
            ;;
        status)
            show_status
            ;;
        *)
            echo "Usage: $0 {menu|run|install|uninstall|querypolicy|createpolicy|deletepolicy|status}"
            exit 1
            ;;
    esac
}

main() {
    script_mode "$@"
}

main "$@"
