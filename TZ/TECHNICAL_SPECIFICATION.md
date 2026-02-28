# Technical Specification: ASUS Merlin Router Network Management System

## Document Overview

This technical specification document provides a comprehensive analysis of the **asusmerlin** repository (https://github.com/Ranger802004/asusmerlin) and serves as a blueprint for implementing an identical network management system for ASUS Merlin firmware routers.

**Source Repository**: https://github.com/Ranger802004/asusmerlin
**Main Scripts**: `wan-failover.sh` (v2.2.0), `domain_vpn_routing.sh` (v3.2.3)
**Target Platform**: ASUS Merlin Firmware (based on Tomato/DD-WRT)

---

## 1. System Architecture

### 1.1 High-Level Architecture

The system consists of two primary components:

```
┌─────────────────────────────────────────────────────────────────┐
│                    ASUS Merlin Router                           │
│  ┌──────────────────┐         ┌──────────────────────────────┐ │
│  │  wan-failover.sh │         │ domain_vpn_routing.sh        │ │
│  │                  │         │                              │ │
│  │ - Dual WAN Failover│       │ - Domain-Based VPN Routing   │ │
│  │ - Load Balancing │         │ - ASN IP Route Management    │ │
│  │ - WAN Monitoring │         │ - Policy Management          │ │
│  └──────────────────┘         └──────────────────────────────┘ │
│                              ▲                                  │
│                              │                                  │
│  ┌──────────────────┐        │       ┌─────────────────────┐    │
│  │  OpenVPN/WireGuard│───────┼───────┤  AdGuardHome        │    │
│  │  Clients         │       │       │  - Log Parsing      │    │
│  └──────────────────┘       │       └─────────────────────┘    │
│                             │                                   │
│  ┌──────────────────┐       │       ┌─────────────────────┐    │
│  │  IPTables        │───────┼───────┤  IPSets             │    │
│  │  Routing Tables  │       │       │  - Efficient Match  │    │
│  └──────────────────┘       │       └─────────────────────┘    │
│                             │                                   │
│  ┌──────────────────┐       │       ┌─────────────────────┐    │
│  │  NVRAM           │───────┼───────┤  Cron Scheduler     │    │
│  │  Configuration   │               │  - Automation       │    │
│  └──────────────────┘               └─────────────────────┘    │
└─────────────────────────────────────────────────────────────────┘
```

### 1.2 Component Interaction Diagram

```
                    +------------------+
                    |   User SSH Menu  |
                    +--------+---------+
                             |
           +-----------------+-------------------+
           |                                     |
    +------v------+                     +-------v--------+
    | wan-failover|                     |domain_vpn_routing|
    |   cronjob() |                     |   querypolicy()  |
    +------+------+
           |                                     |
    +------v------+                     +-------v--------+
    | wan-event   |                     |  AdGuardHome   |
    | script hook |                     |    Logs        |
    +------+------+
           |                                     |
    +------v------+                     +-------v--------+
    | Failover    |                     | DNS Query      |
    | Detection   |                     | (dig/nslookup) |
    +------+------+
           |                                     |
    +------v------+                     +-------v--------+
    | Routing     |                     | IP Sets        |
    | Table Update|                     | FWMark Rules   |
    +-------------+                     +--------------+
```

### 1.3 Data Flow

1. **Monitoring Phase**: Scripts periodically ping target IPs or query DNS to detect network changes
2. **Detection Phase**: Changes in connectivity trigger failover events
3. **Decision Phase**: System determines which interface should handle traffic
4. **Action Phase**: Routing tables, IP rules, and IPTables rules are updated

---

## 2. Component 1: WAN Failover (wan-failover.sh)

### 2.1 Overview

The `wan-failover.sh` script manages dual WAN connectivity on ASUS Merlin routers. It provides:

- **Failover Mode**: Automatic switching between primary and secondary WAN when the primary fails
- **Load Balancing Mode**: Distributing traffic across both WAN interfaces
- **Failback Mode**: Automatic return to primary WAN after recovery

### 2.2 Key Constants and Paths

| Constant | Value | Description |
|----------|-------|-------------|
| `ALIAS` | "wan-failover" | Script identifier/alias |
| `VERSION` | "v2.2.0" | Current version |
| `CONFIGFILE` | "/jffs/configs/wan-failover.conf" | Main configuration file |
| `LOCKFILE` | "/var/lock/wan-failover.lock" | Process lock file |
| `CRONLOCKFILE` | "/var/lock/wan-failover-cron.lock" | Cron job lock file |
| `PIDFILE` | "/var/run/wan-failover.pid" | PID tracking file |
| `REPO` | "https://raw.githubusercontent.com/Ranger802004/asusmerlin/main/" | Update repository URL |

### 2.3 Configuration Variables

#### Basic Settings
| Variable | Default | Description |
|----------|---------|-------------|
| `WAN0TARGET` | 8.8.8.8 | Primary WAN ping target (DNS server) |
| `WAN1TARGET` | 8.8.4.4 | Secondary WAN ping target (DNS server) |
| `PINGCOUNT` | 3 | Number of pings per check |
| `PINGTIMEOUT` | 1 | Ping timeout in seconds |
| `WANDISABLEDSLEEPTIMER` | 10 | Sleep timer when a WAN is disabled |

#### QoS Configuration
| Variable | Default | Description |
|----------|---------|-------------|
| `WAN0_QOS_ENABLE` | 0/1 | Enable/disable QoS for WAN0 |
| `WAN0_QOS_IBW` | 0 | Inbound bandwidth (Kbps) |
| `WAN0_QOS_OBW` | 0 | Outbound bandwidth (Kbps) |
| `WAN1_QOS_ENABLE` | 0/1 | Enable/disable QoS for WAN1 |
| `WAN1_QOS_IBW` | 0 | Inbound bandwidth (Kbps) |
| `WAN1_QOS_OBW` | 0 | Outbound bandwidth (Kbps) |

#### Routing Configuration
| Variable | Default | Description |
|----------|---------|-------------|
| `WAN0MARK` | 0x80000000 | FWMark for WAN0 load balancing |
| `WAN1MARK` | 0x90000000 | FWMark for WAN1 load balancing |
| `WAN0MASK` | 0xf0000000 | Mask for WAN0 FWMarks |
| `WAN1MASK` | 0xf0000000 | Mask for WAN1 FWMarks |
| `LBRULEPRIORITY` | 150 | Priority for load balancing rules |
| `FROMWAN0PRIORITY` | 200 | Priority for from-WAN0 routing |
| `TOWAN0PRIORITY` | 400 | Priority for to-WAN0 routing |
| `FROMWAN1PRIORITY` | 200 | Priority for from-WAN1 routing |
| `TOWAN1PRIORITY` | 400 | Priority for to-WAN1 routing |

#### OpenVPN Configuration
| Variable | Default | Description |
|----------|---------|-------------|
| `OVPNSPLITTUNNEL` | 1 | Enable/disable split tunneling |
| `OVPNWAN0PRIORITY` | 100 | OpenVPN WAN0 priority |
| `OVPNWAN1PRIORITY` | 200 | OpenVPN WAN1 priority |

#### System Configuration
| Variable | Default | Description |
|----------|---------|-------------|
| `PROCESSPRIORITY` | -5 | Process niceness value |
| `BOOTDELAYTIMER` | 0 | Delay before first check (seconds) |
| `SENDEMAIL` | 1 | Enable email notifications |
| `CHECKNVRAM` | 0/1 | Check NVRAM access (enabled for problematic routers) |

### 2.4 Supported Firmware Versions

The script supports the following ASUS Merlin firmware versions:

- 386.10, 386.11, 386.12
- 388.1, 388.2, 388.4, 388.5, 388.6, 388.7, 388.8, 388.9
- 102.1, 102.2, 102.3, 102.4

### 2.5 Main Functions

#### `scriptmode()`
Entry point dispatcher that handles different execution modes:

| Mode | Description |
|------|-------------|
| `menu` | Interactive SSH menu interface |
| `status` | Display status information to console |
| `config` | Configuration wizard |
| `install` | Install/upgrade script |
| `run` | Single execution from cron job |
| `manual` | Manual interactive execution |
| `initiate` | Create routing rules only (no monitoring) |
| `monitor` | Monitor system logs for events |
| `capture` | Capture and save system logs |
| `restart` | Restart the script |
| `kill` | Terminate all instances |
| `uninstall` | Remove script entirely |
| `cron` | Cron job execution mode |
| `switchwan` | Manually switch primary WAN |
| `update` | Check for and install updates |
| `resetconfig` | Reset configuration to defaults |

#### `menu()`
Interactive menu interface with the following options:
1. Status Information
2. Readme (display documentation)
3. Install
4. Uninstall
5. Configuration
6. Update
7. Run (schedule via cron)
8. Manual execution
9. Initiate routing only
10. Monitor system logs
11. Capture system logs
12. Restart
13. Kill all instances
14. Switch primary WAN (failover mode only)

#### `systemcheck()`
Performs comprehensive pre-execution checks:
- System parameters detection (MODEL, PRODUCTID, FIRMWARE, BUILDNO)
- Firmware version compatibility verification
- IPRoute version check
- JFFS custom scripts enabled check
- Alias creation in profile.add
- Configuration file validation
- Update checking

#### `getsystemparameters()`
Retrieves system-level NVRAM parameters:
- MODEL, PRODUCTID, BUILDNAME
- FIRMWARE (merlin/third-party), BUILDNO, CODEBASE
- LANHOSTNAME, JFFSSCRIPTS, IPVERSION

#### `install()`
Handles complete installation process:
1. Confirms installation with user
2. Detects system and WAN parameters
3. Creates configuration file if not exists
4. Creates/modifies `/jffs/scripts/wan-event` hook
5. Creates alias in `/jffs/configs/profile.add`
6. Sets up initial cron job
7. Warns about conflicting ASUS factory features:
   - Dual WAN Auto Network Detection
   - ASUS Factory Failback
   - DNS Probe

#### `uninstall()`
Handles complete removal:
1. Confirms uninstallation
2. Removes cron jobs
3. Deletes/retains configuration file (user choice)
4. Removes script from wan-event hook
5. Removes alias from profile.add
6. Deletes script file if requested

#### `setvariables()`
Configuration validation and default value setting:
- Checks for missing configuration options
- Sets default values for absent variables
- Validates QoS settings against NVRAM
- Ensures all required routing parameters exist

#### `cronjob [create|delete]`
Manages cron scheduling:
- `create`: Adds entry to crontab for periodic execution
- `delete`: Removes cron entry during uninstall/kill
- Uses lock file to prevent concurrent executions

#### `monitor`
Monitors `/var/log/messages` for script-related events using `logread -f`.

#### `wanstatus()`
Main monitoring loop:
1. Checks system status and NVRAM access
2. Monitors each WAN interface via ping targets
3. Handles failover/failback logic
4. Manages QoS configuration changes
5. Sends email notifications on state changes

#### `pingtargets()`
Performs connectivity checks using:
```bash
ping -c $PINGCOUNT -W $PINGTIMEOUT -s $PACKETSIZE -I $IFNAME $TARGET
```

#### `failover()`
Handles failover logic:
- Detects primary WAN failure via ping failures
- Switches default route to secondary WAN
- Updates routing tables and IP rules
- Configures OpenVPN tunnels for secondary interface
- Sends email notification

#### `lbmonitor()`
Load balancing mode monitor that:
- Maintains equal-weight multipath routing
- Distributes traffic based on FWMark rules
- Handles asymmetric routing scenarios

#### `restartwan0()/restartwan1()`
Reboots WAN interfaces when ping failures persist:
- Attempts multiple restarts (max 10)
- Triggers router reboot if restart fails repeatedly

### 2.6 Routing Table Management

The script manages custom routing tables defined in `/etc/iproute2/rt_tables`:

```
# Custom routing tables for dual WAN
100 wan0_route
101 wan1_route
200 vpn_wan0
201 vpn_wan1
```

#### IP Rules Created
```bash
# Primary WAN route to target
ip rule add from all to $TARGET lookup $TABLE priority 100

# Load balancing rules
ip rule add fwmark $MASK table $TABLE priority 150

# Return routing rules
ip rule add iif $IFNAME lookup $RTABLE priority 200
```

### 2.7 IPTables Rules Management

#### IPv4 Rules
```bash
# Mark traffic for load balancing
iptables -t mangle -A PREROUTING -m mark --mark $MASK/$MASK -j MARK --set-xmark $MARK

# Policy-based routing for OpenVPN
iptables -t mangle -A PREROUTING -i tun* -j MARK --set-mark $PRIORITY
```

#### IPv6 Rules
```bash
# Blackhole IPv6 traffic on disabled interfaces
ip -6 rule add blackhole from all oif $IFNAME priority $PRIORITY
```

---

## 3. Component 2: Domain VPN Routing (domain_vpn_routing.sh)

### 3.1 Overview

The `domain_vpn_routing.sh` script enables intelligent domain-based routing through specific interfaces (WAN or VPN). It:

- Creates policies to route domains through selected interfaces
- Queries domains via DNS and adds resulting IPs to routing rules
- Supports ASN (Autonomous System Number) based routing
- Integrates with AdGuardHome for automatic domain detection from logs
- Uses IPSets for efficient routing performance

### 3.2 Key Constants and Paths

| Constant | Value | Description |
|----------|-------|-------------|
| `ALIAS` | "domain_vpn_routing" | Script identifier/alias |
| `VERSION` | "v3.2.3" | Current version |
| `GLOBALCONFIGFILE` | "/jffs/configs/domain_vpn_routing/global.conf" | Global settings |
| `CONFIGFILE` | "/jFFS/configs/domain_vpn_routing/domain_vpn_routing.conf" | Policy configuration |
| `ASNFILE` | "/jffs/configs/domain_vpn_routing/asn.conf" | ASN cache file |
| `POLICYDIR` | "/jffs/configs/domain_vpn_routing/policies" | Policy storage directory |
| `ADGUARDHOMELOGFILE` | "/tmp/log/adguardhome.json" | AdGuardHome log path |
| `ADGUARDHOMELOGCHECKPOINT` | "/jffs/configs/domain_vpn_routing/checkpoint.txt" | Log checkpoint for incremental processing |

### 3.3 Configuration Structure

Each policy is stored as a line in CONFIGFILE with pipe-delimited format:

```
POLICY_NAME|ENABLED|DOMAINS|INTERFACE|VERBOSE|PRIVATEIPS|ADDCNAMES
```

Example:
```
Netflix|1|netflix.com;cdn.netflix.com|wgc1|1|0|0
```

### 3.4 Policy Components

Each policy consists of:

1. **domainlist**: File containing domains to route (one per line)
2. **domaintoIP**: Mapped IP addresses for each domain
3. **ipset files**: IPv4 and IPv6 IPSets for efficient matching
4. **Backup files**: Policy backups for restoration

### 3.5 Interface Types

| Type | Prefix | Description |
|------|--------|-------------|
| WAN0 | wan0 | Primary WAN interface |
| WAN1 | wan1 | Secondary WAN interface |
| OpenVPN Client | ovpncl | OpenVPN client interface |
| WireGuard Client | wgc | WireGuard client interface |

### 3.6 Main Functions

#### Menu Options
The script provides a comprehensive menu with 22+ options:
- `createpolicy` - Create new routing policy
- `querypolicy` - Query domains and update IPs
- `showpolicy` - Display policy information
- `editpolicy` - Modify existing policy
- `deletepolicy` - Remove policy
- `backuppolicy` / `restorepolicy` - Policy backup/restore
- `createasn` / `queryasn` - ASN-based routing
- `config` - Configuration wizard

#### `checkscriptstatus()`
Verifies script is enabled and system prerequisites are met:
- Checks if script is active in configuration
- Validates required binaries (dig, ipset, iptables)

#### `bootdelaytimer()`
Delays execution until system uptime reaches configured value to ensure network stability.

#### `checkwanstatus()`
Validates all interfaces before policy execution:
- Verifies WAN interfaces are connected (state 2)
- Checks VPN clients are active
- Skips policies with inactive interfaces

#### `dnsdirector()`
Handles DNS override configuration when domains need resolution through specific DNS servers.

#### `querypolicy()`
Core function that queries domains for IP addresses:

1. **Reads policy** from configuration file
2. **Checks DNS logs** (AdGuardHome or dnsmasq) for wildcard domains
3. **Performs dig/nslookup** queries for IPv4 and/or IPv6:
   - Uses DNS-over-TLS if enabled
   - Queries random DoT servers when configured
4. **Parses responses** and extracts IP addresses
5. **Filters private IPs** if disabled for policy
6. **Updates IP list file** if changes detected

#### `routingdirector()`
Updates routing based on detected IPs:

1. **Deletes old routes** for removed IPs
2. **Creates new IPSet entries**
3. **Applies IPTables rules**:
   ```bash
   iptables -t mangle -A PREROUTING -m set --match-set $IPSET dst -j MARK --set-xmark $FWMARK/$MASK
   ```
4. **Configures routing tables** for selected interface

#### `createasn()`
Creates ASN-based routing policy:
1. Queries BGP API for ASN IP ranges
2. Creates policy from ASN number
3. Caches results in asn.conf

#### `queryasn()`
Updates existing ASN policies with new IP ranges.

### 3.7 DNS Query Methods

The script supports multiple DNS query methods:

| Method | Command | Description |
|--------|---------|-------------|
| dig | `/opt/bin/dig @server +tls domain A` | Most feature-rich, DoT support |
| nslookup | `/usr/bin/nslookup domain server` | Fallback when dig unavailable |

#### DNS-over-TLS Configuration
```bash
# Uses random DoT servers from configuration
digdnsconfig="@${SERVER} +tls"
```

### 3.8 Log Parsing

#### AdGuardHome Integration
Parses JSON-formatted logs using jq:
```bash
grep -e ".example.com" ${LOGFILE} | \
jq '. | select (.QH | endswith(".example.com")) | .Answer'
```

#### dnsmasq Integration
Parses standard syslog format:
```bash
awk '($5 == "reply") && ($6 == "domain.com") {print $8}' ${DNSLOGPATH}
```

### 3.9 IPSet Management

IPSets provide efficient matching for large IP lists:

```bash
# Create IPv4 IPSet
ipset create ${PREFIX}-${POLICY} hash:ip family inet maxelem 65536

# Create IPv6 IPSet
ipset create ${PREFIX}-${POLICY}-v6 hash:ip family inet6 maxelem 65536

# Add IPs to set
ipset add ${IPSET} ${IP}

# Save/restore for persistence
ipset save ${IPSET} -file ${BACKUP}
ipset restore -! <${BACKUP}
```

---

## 4. Integration Points

### 4.1 JFFS Custom Scripts

The scripts integrate with ASUS Merlin's JFFS custom script system:

| Hook | Purpose |
|------|---------|
| `/jffs/scripts/wan-event` | Triggered on WAN status changes |
| `/jffs/configs/profile.add` | Contains user aliases |
| `/jffs/configs/crontabs/root` | Cron job scheduling |

### 4.2 OpenVPN Integration

OpenVPN clients are referenced as:
- `ovpncl1`, `ovpncl2`, etc. for client interfaces
- TUN interface names: `tun1`, `tun2`, etc.
- Routing priority configuration via NVRAM variables

### 4.3 WireGuard Integration

WireGuard clients use:
- Interface prefix: `wg`, `wgc` (e.g., `wgc1`)
- Client routing priorities configurable

### 4.4 AdGuardHome Integration

When enabled, the scripts:
- Parse JSON logs for automatic domain detection
- Maintain checkpoint for incremental processing
- Support both IPv4 and IPv6 queries from logs

---

## 5. Installation Requirements

### 5.1 Software Dependencies

| Component | Purpose |
|-----------|---------|
| iproute2 | IP routing and rules management |
| iptables/ip6tables | Packet marking and filtering |
| crond | Scheduled execution |
| dig or nslookup | DNS queries (dig preferred) |
| jq | JSON parsing for AdGuardHome logs |
| python3 | IPv6 formatting, DoT server selection |

### 5.2 NVRAM Prerequisites

The following NVRAM settings should be verified:
- `jffs2_scripts=1` - JFFS custom scripts enabled
- `buildno` - Firmware version supported
- `model` - Router model identified

---

## 6. Data Formats

### 6.1 Configuration File Format

```
# wan-failover.conf
WAN0TARGET=8.8.8.8
WAN1TARGET=8.8.4.4
PINGCOUNT=3
PINGTIMEOUT=1
WAN0_QOS_ENABLE=1
OVPNSPLITTUNNEL=1
```

### 6.2 Policy Configuration Format

```
POLICY_NAME|ENABLED|DOMAINS|INTERFACE|VERBOSELOGGING=1|PRIVATEIPS=0|ADDCNAMES=0
```

### 6.3 Log Checkpoint Format

```
1709123456
```

Unix timestamp of last processed log entry.

---

## 7. Error Handling and Recovery

### 7.1 Lock File Mechanism

Prevents concurrent executions:
```bash
exec 100>"${LOCKFILE}" || exit
flock -x -n 100 || { echo "Already running"; exit; }
```

### 7.2 Cleanup on Exit

Traps ensure cleanup on termination:
```bash
trap 'cleanup && kill -9 "$$"' EXIT HUP INT QUIT TERM
```

Cleanup removes:
- Lock files
- PID files
- Temporary IP list files

---

## 8. Update Mechanism

The scripts check for updates by:
1. Fetching version from repository HEAD
2. Comparing with local VERSION constant
3. Downloading and applying updates if newer
4. Verifying checksum before application

---

## 9. Implementation Checklist

To implement an identical system:

### Core Infrastructure
- [ ] JFFS custom scripts enabled
- [ ] IP routing tables configured (`/etc/iproute2/rt_tables`)
- [ ] Required packages installed (iproute2, iptables)

### WAN Failover Implementation
- [ ] Configuration file parser
- [ ] Ping-based connectivity monitoring
- [ ] Failover/failback logic
- [ ] Routing table management
- [ ] IPTables rule creation/modification
- [ ] Email notification system
- [ ] SSH menu interface
- [ ] Cron job scheduling

### Domain VPN Routing Implementation
- [ ] Policy configuration parser
- [ ] DNS query module (dig/nslookup)
- [ ] IPSet management
- [ ] FWMark rule creation
- [ ] Log parsing (AdGuardHome/dnsmasq)
- [ ] ASN querying and caching
- [ ] Backup/restore functionality

### Integration
- [ ] OpenVPN client interface detection
- [ ] WireGuard client interface detection
- [ ] WAN event hook integration

---

## 10. References

### Related Files in Repository
| File | Purpose |
|------|---------|
| `wan-failover.sh` | Main failover script |
| `domain_vpn_routing/domain_vpn_routing.sh` | Domain routing script |
| `nvramcheck/nvramcheck.sh` | NVRAM access validation utility |
| `wan-failover-readme.txt` | User documentation |
| `domain_vpn_routing/readme.txt` | Domain routing documentation |

### External Resources
- ASUS Merlin Firmware: https://www.snagging.it/
- IPRoute2 Documentation: https://wiki.linuxfoundation.org/networking/iproute2
- IPTables Manual: https://iptables.gitlab.io/

---

*Document Version: 1.0*
*Generated from asusmerlin repository v2.2.0 / v3.2.3*
