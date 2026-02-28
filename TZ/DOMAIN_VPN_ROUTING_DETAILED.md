# Domain VPN Routing Detailed Technical Specification

## 1. Overview

The `domain_vpn_routing.sh` script enables intelligent domain-based routing through specific network interfaces on ASUS Merlin firmware routers. This allows traffic for specific domains (like Netflix, Spotify, or banking sites) to be routed through designated WAN or VPN connections.

## 2. Core Concepts

### 2.1 Policy-Based Routing

A "policy" defines:
- A set of domains
- The target interface for routing those domains
- Configuration options for processing

### 2.2 IP Address Resolution

Policies resolve domain names to IP addresses using:
- DNS queries (dig/nslookup)
- AdGuardHome log parsing
- dnsmasq log parsing

### 2.3 IPSets

IPSets provide efficient IP matching at kernel level:
- Hash-based storage for fast lookup
- IPv4 and IPv6 support
- Automatic persistence across reboots

## 3. Configuration Structure

### 3.1 Main Configuration File

Location: `/jffs/configs/domain_vpn_routing/domain_vpn_routing.conf`

Format (pipe-delimited):
```
POLICY_NAME|ENABLED|IPS|INTERFACE|VERBOSELOGGING=1|PRIVATEIPS=0|ADDCNAMES=0
```

Example:
```
Netflix|1|23.32.246.56;23.32.246.57|wgc1|1|0|0
Spotify|1|35.186.224.25|ovpncl1|1|1|0
```

### 3.2 Policy Files

Each policy creates files in `/jffs/configs/domain_vpn_routing/policies/`:

| File | Purpose |
|------|---------|
| `policy_${NAME}_domainlist` | List of domains (one per line) |
| `policy_${NAME}_domaintoIP` | Mapped IPs with domain prefix |
| `policy_${NAME}.ipset` | IPv4 IPSet backup |
| `policy_${NAME}-v6.ipset` | IPv6 IPSet backup |

### 3.3 Global Configuration

Location: `/jffs/configs/domain_vpn_routing/global.conf`

| Parameter | Default | Description |
|-----------|---------|-------------|
| `CHECKINTERVAL` | 5 | Minutes between policy queries |
| `BOOTDELAYTIMER` | 0 | Delay before first query (seconds) |

### 3.4 ASN Configuration

Location: `/jffs/configs/domain_vpn_routing/asn.conf`

Format:
```
ASN_NUMBER|IPS|INTERFACE
```

## 4. Interface Types

### 4.1 WAN Interfaces

| Type | Prefix | Description |
|------|--------|-------------|
| Primary WAN | wan0 | Main internet connection |
| Secondary WAN | wan1 | Backup/failover connection |

### 4.2 VPN Interfaces

| Type | Prefix | Description |
|------|--------|-------------|
| OpenVPN Client | ovpncl | OpenVPN client (tun*) |
| WireGuard Client | wgc | WireGuard client (wg*) |

### 4.3 Interface States

```
State 0: Inactive/Stopped
State 1: Connecting
State 2: Connected (Active)
State 3: Disconnected
```

## 5. Domain Resolution Methods

### 5.1 DNS Query with dig

```bash
# Basic IPv4 query
dig @8.8.8.8 +short example.com A

# With timeout and retries
dig @8.8.8.8 +time=5 +tries=1 example.com A

# IPv6 query
dig @2001:4860:4860::8888 example.com AAAA

# DNS-over-TLS
dig @cloudflare-dns.com +tls example.com A
```

### 5.2 DNS Query with nslookup

```bash
# Basic query
nslookup example.com 8.8.8.8

# Extract IP from output
awk '(NR>2)' | grep -oE "((25[0-5]...))"
```

### 5.3 AdGuardHome Log Parsing

JSON log format:
```json
{
  "Type": 1,
  "Query": "example.com",
  "Answer": "AQABAAEAAB",
  "T": "2024-02-28T10:30:00Z"
}
```

Parsing with jq:
```bash
# Parse IPv4 answers
grep -e ".example.com" adguardhome.json | \
jq '. | select(.QT == "A") | .Answer' | \
python3 parse_base64.py

# Parse IPv6 answers
grep -e ".example.com" adguardhome.json | \
jq '. | select(.QT == "AAAA") | .Answer' | \
python3 parse_ipv6.py
```

### 5.4 dnsmasq Log Parsing

Log format:
```
Feb 28 10:30:00 dnsmasq[1234]: reply example.com is 93.184.216.34
```

Parsing:
```bash
awk '($5 == "reply") && ($6 == "example.com") {print $8}'
```

## 6. IPSet Management

### 6.1 Creating IPSets

```bash
# IPv4 IPSet
ipset create policy_netflix hash:ip family inet maxelem 65536

# IPv6 IPSet
ipset create policy_netflix-v6 hash:ip family inet6 maxelem 65536
```

### 6.2 Adding IPs

```bash
# Single IP
ipset add policy_netflix 93.184.216.34

# Batch from file
while read ip; do
    ipset add policy_netflix $ip
done < ips.txt
```

### 6.3 Saving and Restoring

```bash
# Save to file
ipset save policy_netflix -file policy_netflix.ipset

# Restore from file
ipset restore -! < policy_netflix.ipset
```

## 7. FWMark and Routing Rules

### 7.1 FWMark Configuration

```bash
# Set mark for traffic matching IPSet
iptables -t mangle -A PREROUTING \
    -m set --match-set policy_netflix dst \
    -j MARK --set-xmark 0x1/0xffffffff

# IPv6 equivalent
ip6tables -t mangle -A PREROUTING \
    -m set --match-set policy_netflix-v6 dst \
    -j MARK --set-xmark 0x1/0xffffffff
```

### 7.2 Routing Rules

```bash
# Rule for marked traffic
ip rule add fwmark 0x1 lookup 200 priority 300

# Default route in custom table
ip route add default via 192.168.1.1 dev eth0 table 200
```

## 8. Main Functions

### 8.1 `querypolicy()`

Core function that processes a single policy:

```bash
querypolicy() {
    local POLICY=$1

    # 1. Check if interface is active
    checkwanstatus || return

    # 2. Read domain list
    DOMAINS=$(cat "policy_${POLICY}_domainlist")

    # 3. For each domain, resolve IPs
    for DOMAIN in $DOMAINS; do
        # Query DNS
        IPS=$(dig +short $DOMAIN)

        # Add to temp file
        echo "${DOMAIN}>>${IP}" >> policy_temp
    done

    # 4. Update policy file if changed
    if ! diff policy_temp "policy_${POLICY}_domaintoIP"; then
        cp policy_temp "policy_${POLICY}_domaintoIP"

        # 5. Update IPSet and routing
        createipset "${POLICY}"
        updaterouting "${POLICY}"
    fi
}
```

### 8.2 `createipset()`

Creates/updates IPSet for a policy:

```bash
createipset() {
    local POLICY=$1

    # Create IPv4 IPSet if not exists
    ipset create "policy_${POLICY}" hash:ip family inet maxelem 65536 \
        2>/dev/null || true

    # Clear and repopulate
    ipset flush "policy_${POLICY}"

    while read line; do
        IP=$(echo $line | cut -d'>' -f3)
        ipset add "policy_${POLICY}" $IP
    done < "policy_${POLICY}_domaintoIP"
}
```

### 8.3 `updaterouting()`

Updates routing rules:

```bash
updaterouting() {
    local POLICY=$1

    # Delete old IPTables rules
    iptables -t mangle -F "policy_${POLICY}" 2>/dev/null || true

    # Add new rule
    iptables -t mangle -A PREROUTING \
        -m set --match-set "policy_${POLICY}" dst \
        -j MARK --set-xmark "${FWMARK}/${MASK}"

    # Update IP rules if needed
    ip rule add fwmark ${FWMARK} lookup ${TABLE} priority 300 \
        2>/dev/null || true
}
```

### 8.4 `routingdirector()`

Main routing director that handles all updates:

```bash
routingdirector() {
    # Delete old IPs not in current list
    for OLD_IP in $OLD_IPS; do
        ipset del "policy_${POLICY}" $OLD_IP 2>/dev/null || true
    done

    # Add new IPs from current list
    for NEW_IP in $NEW_IPS; do
        ipset add "policy_${POLICY}" $NEW_IP
    done

    # Ensure IPTables rules exist
    iptables -t mangle -A PREROUTING ... 2>/dev/null || true
}
```

## 9. Policy Management Operations

### 9.1 Creating a New Policy

```bash
createpolicy() {
    read -p "Policy name: " POLICY

    # Check if exists
    [ -f "policy_${POLICY}_domainlist" ] && echo "Exists!" && return

    # Create domain list file
    touch "policy_${POLICY}_domainlist"

    # Add domains
    while true; do
        read -p "Domain (empty to finish): " DOMAIN
        [ -z "$DOMAIN" ] && break
        echo "$DOMAIN" >> "policy_${POLICY}_domainlist"
    done

    # Select interface
    select INTERFACE in wan0 wan1 wgc1 ovpncl1; do
        echo "${POLICY}|1||${INTERFACE}..." >> config
        break
    done
}
```

### 9.2 Backing Up Policies

```bash
backuppolicy() {
    local BACKUP_DIR="/tmp/policy_backup_$(date +%s)"

    mkdir -p $BACKUP_DIR

    # Copy all policy files
    cp /jffs/configs/domain_vpn_routing/policies/* $BACKUP_DIR/

    # Save configuration
    cp /jffs/configs/domain_vpn_routing/*.conf $BACKUP_DIR/
}
```

### 9.3 Restoring Policies

```bash
restorepolicy() {
    local RESTORE_FILE=$1

    if [ -f "$RESTORE_FILE" ]; then
        cp "$RESTORE_FILE"/* /jffs/configs/domain_vpn_routing/policies/

        # Re-create IPTables rules
        for POLICY in policy_*; do
            createipset $POLICY
        done
    fi
}
```

## 10. ASN-Based Routing

### 10.1 Querying BGP Data

```bash
# Query BGP API for ASN IP ranges
curl -s "https://api.bgpview.io/asn/${ASN}/prefixes" | \
jq '.data.ipv4_prefixes[]?.ip_prefix' > asn_ips.txt

# Process IPv6 as well
jq '.data.ipv6_prefixes[]?.ip_prefix'
```

### 10.2 Creating ASN Policy

```bash
createasn() {
    read -p "ASN number: " ASN

    # Query BGP API
    curl -s "https://api.bgpview.io/asn/${ASN}/prefixes" | \
        jq '.data.ipv4_prefixes[]?.ip_prefix' > /tmp/asn_ips

    # Create policy from IPs
    POLICY="asn_${ASN}"

    while read prefix; do
        ipcalc -n $prefix 2>/dev/null || echo "$prefix"
    done < /tmp/asn_ips >> "policy_${POLICY}_domaintoIP"
}
```

## 11. Advanced Features

### 11.1 Private IP Filtering

Optionally exclude RFC1918 addresses:
```bash
# Check if IP is private
echo $IP | grep -qE '\b^(((10|127)(\.(25[0-5]|...))'

# Skip if PRIVATEIPS=0 and IP is private
```

### 11.2 Wildcard Domain Support

Handles `*.example.com` patterns:
```bash
if [[ $DOMAIN == *.* ]]; then
    domainwildcard=${DOMAIN:2}  # Remove leading "*."

    # Query logs for matching domains
    grep -e ".${domainwildcard}" logfile
fi
```

### 11.3 CNAME Record Resolution

Follows CNAME chains:
```bash
# Get CNAME target
dig +short example.com CNAME

# Add to domain list
echo $CNAME >> policy_domainlist
```

### 11.4 DNS-over-TLS Support

Uses DoT when configured:
```bash
if [[ $DOT_ENABLED == "1" ]]; then
    dig @cloudflare-dns.com +tls example.com A
fi
```

## 12. Cron Job Scheduling

Default interval: Every 5 minutes

Crontab entry:
```
# Domain VPN Routing - Check every 5 minutes
*/5 * * * * sh /jffs/scripts/domain_vpn_routing.sh cron
```

## 13. Troubleshooting

### 13.1 Debug Output

```bash
# Verbose logging for policy
VERBOSELOGGING=1

# Check script status
sh domain_vpn_routing.sh status
```

### 3.2 Common Issues

| Issue | Cause | Solution |
|-------|-------|----------|
| IPs not resolving | DNS server down | Change DNSSERVER config |
| IPSet full (65536) | Too many IPs | Increase maxelem |
| Routes not working | FWMark mismatch | Verify mark values |

### 13.3 Log Locations

```
System logs: /var/log/messages (tag: domain_vpn_routing)
Policy files: /jffs/configs/domain_vpn_routing/policies/
Checkpoints: /tmp/adguardhome_checkpoint.txt
```

## 14. Configuration Examples

### 14.1 Route Netflix Through VPN

```bash
# Create policy
createpolicy netflix

# Add domains to domainlist:
netflix.com
nflximg.net
nflxso.net
nflxvideo.net

# Select wgc1 (WireGuard client)

# Result config line:
netflix|1||wgc1|1|0|0
```

### 14.2 Route Banking Sites Through Primary WAN

```bash
# Create policy for secure banking
createpolicy banking

# Add domains:
chase.com
bankofamerica.com
citibank.com

# Select wan0 (primary interface)

# Result config line:
banking|1||wan0|1|0|0
```

### 14.3 ASN-Based Blocking

```bash
# Block traffic to specific AS
createasn 15169   # Google
createasn 3356    # Level3

# These create policies that route all IPs from these ASNs
```

## 15. Performance Considerations

### 15.1 Query Optimization

- Checkpoints prevent re-processing logs
- Temporary files enable diff-based updates
- IPSets provide O(1) lookup time

### 15.2 Resource Usage

Typical memory footprint:
- Script: ~300KB
- Per policy (IPSet): ~1MB per 1000 IPs
- Total: ~5-10MB for typical usage

### 15.3 CPU Impact

- DNS queries: ~10-20ms each (cached)
- IPSet updates: <1ms
- Full policy query: ~1-5 seconds
