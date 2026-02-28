# Domain VPN Routing Documentation

## Overview

`domain_vpn_routing.sh` enables intelligent domain-based routing through specific interfaces (WAN or VPN) on ASUS Merlin routers.

## Features

- **Policy-Based Routing**: Route domains through selected interfaces
- **DNS Query**: Resolve domains to IP addresses automatically
- **ASN Support**: Route by Autonomous System Number
- **AdGuardHome Integration**: Automatic domain detection from logs
- **IPSet Acceleration**: Efficient kernel-level IP matching
- **IPv6 Support**: Both A and AAAA record queries

## Core Concepts

### Policies

A policy defines:
- Set of domains to route
- Target interface (WAN0, WAN1, or VPN client)
- Configuration options for processing

### Interface Types

| Type | Prefix | Description |
|------|--------|-------------|
| Primary WAN | wan0 | Main internet connection |
| Secondary WAN | wan1 | Backup/failover connection |
| WireGuard | wgc1-wgc3 | WireGuard client interfaces |
| OpenVPN | ovpncl1-ovpncl5 | OpenVPN client interfaces |

## Configuration

### Global Settings

Location: `/jffs/configs/domain_vpn_routing/global.conf`

```bash
CHECKINTERVAL=5             # Minutes between policy queries
BOOTDELAYTIMER=0            # Delay before first query (seconds)
DNS_SERVER=8.8.8.8          # DNS server for queries
ENABLE_ADGUARDHOME_LOGGING=1 # Parse AdGuardHome logs
```

### Policy Configuration

Location: `/jffs/configs/domain_vpn_routing/domain_vpn_routing.conf`

Format (pipe-delimited):
```
POLICY_NAME|ENABLED|DOMAINS|INTERFACE|VERBOSELOGGING|PRIVATEIPS|ADDCNAMES
```

Example:
```
Netflix|1||wgc1|1|0|0
```

### Policy Files

Each policy creates files in `/jffs/configs/domain_vpn_routing/policies/`:

| File | Purpose |
|------|---------|
| `policy_${NAME}_domainlist` | List of domains (one per line) |
| `policy_${NAME}_domaintoIP` | Mapped IPs with domain prefix |
| `policy_${NAME}.ipset` | IPv4 IPSet backup |
| `policy_${NAME}-v6.ipset` | IPv6 IPSet backup |

## Commands

```bash
domain-vpn menu                   # Interactive menu interface
domain-vpn status                 # Display current status
domain-vpn querypolicy <name>     # Query IPs for policy
domain-vpn createpolicy <name>    # Create new policy
domain-vpn deletepolicy <name>    # Remove policy
```

## Menu Options

1. **Create Policy** - Define a new routing policy
2. **Query Policy** - Update IP addresses for a policy
3. **Show Policy Status** - Display all policies
4. **Edit Policy** - Modify existing policy (not implemented)
5. **Delete Policy** - Remove a policy
6. **Backup Policies** - Save current configuration
7. **Restore Policies** - Load backup configuration
8. **Configure Global Settings** - Edit global options
9. **Create ASN Policy** - Route by Autonomous System Number
10. **Query ASN Policy** - Update ASN-based policy
11. **Reapply All Rules** - Recreate all IPTables rules
12. **Install Script** - Setup cron job and hooks
13. **Uninstall Script** - Remove script (config preserved)
14. **Status Information** - Display system status
15. **Run** - Schedule via cron job
16. **Manual Execution** - Run monitoring loop
17. **Monitor Logs** - View logs in real-time

## Domain Resolution Methods

### DNS Query with dig

```bash
# Basic IPv4 query
dig @8.8.8.8 +short example.com A

# With timeout and retries
dig @8.8.8.8 +time=5 +tries=1 example.com A

# DNS-over-TLS
dig @cloudflare-dns.com +tls example.com A
```

### AdGuardHome Log Parsing

JSON logs parsed with jq:
```bash
grep ".example.com" adguardhome.json | \
    jq '. | select(.QT == "A") | .Answer'
```

### dnsmasq Log Parsing

Standard syslog format:
```
Feb 28 10:30:00 dnsmasq[1234]: reply example.com is 93.184.216.34
```

## IPSet Management

```bash
# Create IPv4 IPSet
ipset create policy_netflix hash:ip family inet maxelem 65536

# Add IPs
ipset add policy_netflix 93.184.216.34

# Save for persistence
ipset save policy_netflix -file policy_netflix.ipset

# Restore from backup
ipset restore -! < policy_netflix.ipset
```

## FWMark and Routing Rules

```bash
# Set mark for traffic matching IPSet
iptables -t mangle -A PREROUTING \
    -m set --match-set policy_netflix dst \
    -j MARK --set-xmark 0x1/0xffffffff

# Rule for marked traffic
ip rule add fwmark 0x1 lookup 200 priority 300

# Default route in custom table
ip route add default via 192.168.1.1 dev eth0 table 200
```

## ASN-Based Routing

Query BGP data for autonomous system prefixes:
```bash
curl -s "https://api.bgpview.io/asn/15169/prefixes" | \
    jq '.data.ipv4_prefixes[]?.ip_prefix'
```

Create policy from ASN:
```bash
# ASN 15169 = Google
domain-vpn createasn 15169
```

## Examples

### Route Netflix Through VPN

```bash
domain-vpn menu
# Create Policy > netflix
# Add domains: netflix.com, nflximg.net, nflxvideo.net
# Select interface: wgc1 (WireGuard)
```

### Route Banking Sites Through Primary WAN

```bash
# In config file:
banking|1||wan0|1|0|0

# Add domains to policy_banking_domainlist:
chase.com
bankofamerica.com
citibank.com
```

## Performance Considerations

- Checkpoints prevent re-processing logs
- IPSet provides O(1) lookup time
- Typical memory: ~5-10MB for typical usage
- DNS queries cached between runs
