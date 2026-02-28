#!/bin/sh
# Common functions library for ASUS Merlin scripts
# Version: 1.0.0

# ============================================================================
# CONSTANTS AND PATHS
# ============================================================================

readonly SCRIPT_NAME="${0##*/}"
readonly SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

# NVRAM-based configuration paths
readonly JFFS_CONFIGS="/jffs/configs"
readonly CRON_TABS="$JFFS_CONFIGS/crontabs"

# Lock files
LOCKFILE=""
CRONLOCKFILE=""
PIDFILE=""

# ============================================================================
# LOGGING FUNCTIONS
# ============================================================================

log_msg() {
    local level="$1"
    shift
    logger -p 5 -t "$SCRIPT_NAME" "[$level] $*"
    if [ "$DEVMODE" = "1" ] || [ "$level" = "ERROR" ]; then
        echo "[$(date '+%Y-%m-%d %H:%M:%S')] [$level] $*" >&2
    fi
}

log_info() { log_msg "INFO" "$@"; }
log_warn() { log_msg "WARN" "$@"; }
log_error() { log_msg "ERROR" "$@"; }

# ============================================================================
# LOCK MANAGEMENT
# ============================================================================

acquire_lock() {
    local lockfile="${1:-$LOCKFILE}"
    [ -z "$lockfile" ] && { log_error "No lock file specified"; return 1; }

    exec 200>"$lockfile"
    if ! flock -x -n 200 2>/dev/null; then
        log_error "Another instance is already running"
        return 1
    fi
    echo $$ >&200
}

release_lock() {
    local lockfile="${1:-$LOCKFILE}"
    [ -z "$lockfile" ] && return 0

    # Kill any background jobs
    if [ -f "${lockfile}.bgpids" ]; then
        while read pid; do
            kill "$pid" 2>/dev/null
        done < "${lockfile}.bgpids"
        rm -f "${lockfile}.bgpids"
    fi

    exec 200>&-
}

# ============================================================================
# SYSTEM INFORMATION FUNCTIONS
# ============================================================================

get_model() {
    nvram get model 2>/dev/null || echo "unknown"
}

get_productid() {
    nvram get productid 2>/dev/null || echo "unknown"
}

get_firmware() {
    nvram get firmware_version 2>/dev/null || nvram get buildno 2>/dev/null || echo "unknown"
}

get_buildno() {
    nvram get buildno 2>/dev/null || echo "0"
}

get_codebase() {
    local fw=$(nvram get firmware 2>/dev/null)
    case "$fw" in
        *merlin*|*Merlin*) echo "merlin" ;;
        *386*) echo "386" ;;
        *102*) echo "102" ;;
        *) echo "unknown" ;;
    esac
}

get_lan_hostname() {
    nvram get lan_hostname 2>/dev/null || echo "router"
}

is_jffs_enabled() {
    [ "$(nvram get jffs2_scripts)" = "1" ]
}

# ============================================================================
# NETWORK INTERFACE FUNCTIONS
# ============================================================================

get_wan_ifname() {
    local wan_num="${1:-0}"
    case "$wan_num" in
        0) nvram get wan0_ifname 2>/dev/null || echo "eth0" ;;
        1) nvram get wan1_ifname 2>/dev/null || echo "eth1" ;;
        *) echo "" ;;
    esac
}

get_wan_gateway() {
    local wan_num="${1:-0}"
    case "$wan_num" in
        0) nvram get wan0_gateway 2>/dev/null || echo "" ;;
        1) nvram get wan1_gateway 2>/dev/null || echo "" ;;
        *) echo "" ;;
    esac
}

get_wan_ip() {
    local wan_num="${1:-0}"
    case "$wan_num" in
        0) nvram get wan0_ipaddr 2>/dev/null || echo "" ;;
        1) nvram get wan1_ipaddr 2>/dev/null || echo "" ;;
        *) echo "" ;;
    esac
}

get_wan_connstatus() {
    local wan_num="${1:-0}"
    nvram get "wan${wan_num}_connstatus" 2>/dev/null || echo "3"
}

is_wan_connected() {
    local status=$(get_wan_connstatus "$1")
    [ "$status" = "2" ]
}

# ============================================================================
# VPN INTERFACE FUNCTIONS
# ============================================================================

get_openvpn_clients() {
    local clients=""
    for i in $(seq 1 5); do
        if nvram get "ovpncl${i}_enable" 2>/dev/null | grep -q "1"; then
            clients="$clients ovpncl$i"
        fi
    done
    echo "$clients"
}

get_wireguard_clients() {
    local clients=""
    for i in $(seq 1 3); do
        if nvram get "wgc${i}_enable" 2>/dev/null | grep -q "1"; then
            clients="$clients wgc$i"
        fi
    done
    echo "$clients"
}

get_vpn_ifname() {
    local client="$1"
    case "$client" in
        ovpncl*)
            local num="${client#ovpncl}"
            nvram get "ovpncl${num}_ifname" 2>/dev/null || echo "tun$num"
            ;;
        wgc*)
            local num="${client#wgc}"
            nvram get "wgc${num}_ifname" 2>/dev/null || echo "wg$i"
            ;;
        *)
            echo ""
            ;;
    esac
}

is_vpn_active() {
    local client="$1"
    case "$client" in
        ovpncl*)
            nvram get "${client}_state" 2>/dev/null | grep -q "2"
            ;;
        wgc*)
            # WireGuard state is typically "up" when active
            nvram get "wgc${client#wgc}_state" 2>/dev/null | grep -qi "up"
            ;;
        *)
            return 1
            ;;
    esac
}

# ============================================================================
# FILE MANAGEMENT FUNCTIONS
# ============================================================================

safe_create_dir() {
    local dir="$1"
    if [ ! -d "$dir" ]; then
        mkdir -p "$dir"
        chmod 755 "$dir"
    fi
}

write_config_line() {
    local file="$1"
    local var="$2"
    local value="$3"

    if grep -q "^${var}=" "$file" 2>/dev/null; then
        sed -i "s|^${var}=.*|${var}=${value}|" "$file"
    else
        echo "${var}=${value}" >> "$file"
    fi
}

read_config_var() {
    local file="$1"
    local var="$2"
    local default="${3:-}"

    if [ -f "$file" ]; then
        local val=$(grep "^${var}=" "$file" 2>/dev/null | cut -d'=' -f2-)
        echo "${val:-$default}"
    else
        echo "$default"
    fi
}

# ============================================================================
# DNS QUERY FUNCTIONS
# ============================================================================

dns_query() {
    local domain="$1"
    local server="${2:-8.8.8.8}"
    local record_type="${3:-A}"

    # Prefer dig if available
    if command -v /opt/bin/dig >/dev/null 2>&1; then
        /opt/bin/dig "@$server" +short "+time=5" "+tries=1" "$domain" "$record_type"
    elif command -v /usr/bin/dig >/dev/null 2>&1; then
        /usr/bin/dig "@$server" +short "+time=5" "+tries=1" "$domain" "$record_type"
    else
        # Fallback to nslookup
        local result=$(nslookup "$domain" "$server" 2>/dev/null)
        case "$record_type" in
            A) echo "$result" | awk '/^Address:/{print $2}' ;;
            AAAA) echo "$result" | awk '/^IPv6 address:/{print $2}' ;;
            *) echo "$result" ;;
        esac
    fi
}

dns_query_dot() {
    local domain="$1"
    local server="${2:-cloudflare-dns.com}"

    if command -v /opt/bin/dig >/dev/null 2>&1; then
        /opt/bin/dig "@$server" +short "+tls" "+time=5" "+tries=1" "$domain"
    else
        dns_query "$domain" "$server"
    fi
}

# ============================================================================
# IPSET MANAGEMENT FUNCTIONS
# ============================================================================

ipset_create() {
    local name="$1"
    local family="${2:-inet}"

    ipset create "policy_${name}" hash:ip family "$family" maxelem 65536 2>/dev/null || true
}

ipset_add() {
    local name="$1"
    local ip="$2"

    ipset add "policy_${name}" "$ip" 2>/dev/null || true
}

ipset_flush() {
    local name="$1"

    ipset flush "policy_${name}" 2>/dev/null || true
}

ipset_destroy() {
    local name="$1"

    ipset destroy "policy_${name}" 2>/dev/null || true
}

ipset_save() {
    local name="$1"
    local file="$2"

    ipset save "policy_${name}" -file "$file" 2>/dev/null || true
}

ipset_restore() {
    local file="$1"

    [ -f "$file" ] && ipset restore -! < "$file" 2>/dev/null || true
}

# ============================================================================
# IPTABLES MANAGEMENT FUNCTIONS
# ============================================================================

iptables_add_mark_rule() {
    local chain="${1:-PREROUTING}"
    local set_name="$2"
    local fwmark="$3"
    local mask="${4:-0xffffffff}"

    iptables -t mangle -A "$chain" \
        -m set --match-set "policy_${set_name}" dst \
        -j MARK --set-xmark "$fwmark/$mask" 2>/dev/null || true
}

iptables_del_chain() {
    local chain="$1"

    iptables -F "$chain" 2>/dev/null || true
    iptables -X "$chain" 2>/dev/null || true
}

# ============================================================================
# ROUTING FUNCTIONS
# ============================================================================

ip_rule_add_fwmark() {
    local fwmark="$1"
    local table="$2"
    local priority="${3:-300}"

    ip rule add fwmark "$fwmark" lookup "$table" priority "$priority" 2>/dev/null || true
}

ip_rule_del_fwmark() {
    local fwmark="$1"
    local table="$2"

    ip rule del fwmark "$fwmark" lookup "$table" 2>/dev/null || true
}

ip_route_add_default() {
    local gw="$1"
    local dev="$2"
    local table="${3:-main}"

    ip route add default via "$gw" dev "$dev" table "$table" 2>/dev/null || true
}

ip_route_del_default() {
    local table="${1:-main}"

    ip route del default table "$table" 2>/dev/null || true
}

# ============================================================================
# EMAIL NOTIFICATION FUNCTIONS
# ============================================================================

send_email() {
    local subject="$1"
    local message="$2"

    [ "${SENDEMAIL:-0}" != "1" ] && return 0

    if command -v amtm >/dev/null 2>&1; then
        amtm -e -s "$subject" -m "$message"
    else
        # Fallback using sendmail or curl for external SMTP
        local smtp_server=$(nvram get smtp_server 2>/dev/null)
        [ -n "$smtp_server" ] && {
            local smtp_user=$(nvram get smtp_user 2>/dev/null)
            local smtp_pass=$(nvram get smtp_pass 2>/dev/null)
            local from_addr=$(nvram get smtp_from_email 2>/dev/null)
            local to_addr=$(nvram get admin_email 2>/dev/null)

            if [ -n "$smtp_user" ] && [ -n "$smtp_pass" ]; then
                # Use curl for authenticated SMTP
                local subject_b64=$(echo -n "$subject" | base64)
                local message_b64=$(echo -n "$message" | base64)

                curl --url "smtp://$smtp_server:587" \
                    --ssl-reqd \
                    --mail-from "$from_addr" \
                    --mail-to "$to_addr" \
                    --user "$smtp_user:$smtp_pass" \
                    -H "Subject: =?UTF-8?B?$subject_b64?" \
                    -H "From: $from_addr" \
                    -H "To: $to_addr" \
                    -H "Content-Type: text/plain; charset=UTF-8" \
                    -H "Content-Transfer-Encoding: base64" \
                    -T <(echo "$message_b64") 2>/dev/null
            fi
        }
    fi
}

# ============================================================================
# UPDATE FUNCTIONS
# ============================================================================

check_update() {
    local repo_url="$1"
    local current_version="$2"

    local latest=$(curl -s "$repo_url" | grep "VERSION=" | head -1 | cut -d'"' -f2)

    if [ -n "$latest" ] && [ "$latest" != "$current_version" ]; then
        log_info "Update available: $current_version -> $latest"
        return 0
    fi

    return 1
}

download_update() {
    local repo_url="$1"
    local script_name="$2"
    local temp_file="/tmp/${script_name}.new"

    curl -s "$repo_url" -o "$temp_file"

    if [ $? -eq 0 ]; then
        # Verify checksum (if available)
        local expected_checksum=$(curl -s "${repo_url}.md5" 2>/dev/null | cut -d' ' -f1)
        if [ -n "$expected_checksum" ]; then
            local actual_checksum=$(md5sum "$temp_file" | cut -d' ' -f1)
            if [ "$actual_checksum" != "$expected_checksum" ]; then
                log_error "Checksum verification failed"
                rm -f "$temp_file"
                return 1
            fi
        fi

        mv "$temp_file" "${SCRIPT_DIR}/${script_name}"
        chmod +x "${SCRIPT_DIR}/${script_name}"
        log_info "Update applied successfully"
        return 0
    else
        rm -f "$temp_file"
        log_error "Failed to download update"
        return 1
    fi
}

# ============================================================================
# TIME FUNCTIONS
# ============================================================================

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

    return 1
}

get_uptime_seconds() {
    awk '{print int($1)}' /proc/uptime 2>/dev/null || echo "0"
}

# ============================================================================
# VALIDATION FUNCTIONS
# ============================================================================

validate_ip() {
    local ip="$1"

    if echo "$ip" | grep -qE '^([0-9]{1,3}\.){3}[0-9]{1,3}$'; then
        return 0
    fi
    return 1
}

validate_domain() {
    local domain="$1"

    if echo "$domain" | grep -qE '^[a-zA-Z0-9]([a-zA-Z0-9\-\.]*[a-zA-Z0-9])?\.[a-zA-Z]{2,}$'; then
        return 0
    fi
    return 1
}

is_private_ip() {
    local ip="$1"

    if echo "$ip" | grep -qE '^10\.'; then return 0; fi
    if echo "$ip" | grep -qE '^172\.(1[6-9]|2[0-9]|3[01])\.'; then return 0; fi
    if echo "$ip" | grep -qE '^192\.168\.'; then return 0; fi
    if echo "$ip" | grep -qE '^127\.'; then return 0; fi

    return 1
}

# ============================================================================
# CLEANUP FUNCTIONS
# ============================================================================

cleanup_temp_files() {
    rm -f /tmp/${SCRIPT_NAME}*.tmp 2>/dev/null
    rm -f /tmp/wan*packetloss.tmp 2>/dev/null
}

trap_cleanup() {
    release_lock
    cleanup_temp_files
}

# Initialize cleanup trap
trap trap_cleanup EXIT HUP INT QUIT TERM
