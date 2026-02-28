# WAN Failover Detailed Technical Specification

## 1. Overview

The `wan-failover.sh` script is the core component for managing dual WAN connectivity on ASUS Merlin firmware routers. It provides intelligent failover and load balancing capabilities that exceed the built-in ASUS Dual WAN functionality.

## 2. Operation Modes

### 2.1 Failover Mode (fo)
In failover mode, one WAN interface is primary and the other is secondary:
- Primary WAN handles all traffic when available
- Secondary WAN takes over when primary fails
- Automatic return to primary when it recovers (unless ASUS Factory Failback is enabled)

### 2.2 Load Balancing Mode (lb)
In load balancing mode:
- Traffic is distributed across both WAN interfaces
- Uses FWMark-based routing for even distribution
- Configurable per-interface priorities

### 2.3 Failback Mode (fb)
When ASUS Factory Failback is enabled:
- Router automatically handles failover/failback
- This script does not modify routing in this mode

## 3. Configuration Parameters

### 3.1 Network Monitoring

| Parameter | Default | Description |
|-----------|---------|-------------|
| `WAN0TARGET` | 8.8.8.8 | DNS server to ping for WAN0 health check |
| `WAN1TARGET` | 8.8.4.4 | DNS server to ping for WAN1 health check |
| `PINGCOUNT` | 3 | Number of pings per health check |
| `PINGTIMEOUT` | 1 | Timeout in seconds per ping |
| `PACKETSIZE` | 56 | ICMP packet size in bytes |

### 3.2 Failover Behavior

| Parameter | Default | Description |
|-----------|---------|-------------|
| `WANDISABLEDSLEEPTIMER` | 10 | Seconds to wait before retrying disabled WAN |
| `RECURSIVEPINGCHECK` | 1 | Number of ping failure iterations before failover |

### 3.3 QoS Configuration

QoS is configured per interface with the following pattern:
- `WAN0_QOS_ENABLE`: Enable/disable (0/1)
- `WAN0_QOS_IBW`: Inbound bandwidth in Kbps
- `WAN0_QOS_OBW`: Outbound bandwidth in Kbps
- `WAN0_QOS_OVERHEAD`: Overhead compensation in bytes
- `WAN0_QOS_ATM`: ATM mode (0/1)

### 3.4 Routing Configuration

| Parameter | Default | Description |
|-----------|---------|-------------|
| `WAN0ROUTETABLE` | 100 | Custom routing table for WAN0 |
| `WAN1ROUTETABLE` | 101 | Custom routing table for WAN1 |
| `WAN0MARK` | 0x80000000 | FWMark value for WAN0 load balancing |
| `WAN1MARK` | 0x90000000 | FWMark value for WAN1 load balancing |
| `WAN0MASK` | 0xf0000000 | Mask for WAN0 FWMarks |
| `WAN1MASK` | 0xf0000000 | Mask for WAN1 FWMarks |

### 3.5 Policy Priorities

Higher priority rules are evaluated first by the kernel:

| Parameter | Default | Purpose |
|-----------|---------|---------|
| `WAN0TARGETRULEPRIORITY` | 100 | Priority for route to target via WAN0 |
| `WAN1TARGETRULEPRIORITY` | 100 | Priority for route to target via WAN1 |
| `LBRULEPRIORITY` | 150 | Priority for load balancing rules |
| `FROMWAN0PRIORITY` | 200 | Return routing from WAN0 |
| `TOWAN0PRIORITY` | 400 | Forward routing to WAN0 |
| `FROMWAN1PRIORITY` | 200 | Return routing from WAN1 |
| `TOWAN1PRIORITY` | 400 | Forward routing to WAN1 |

### 3.6 OpenVPN Configuration

| Parameter | Default | Description |
|-----------|---------|-------------|
| `OVPNSPLITTUNNEL` | 1 | Split tunneling (0=route all, 1=route specific) |
| `OVPNWAN0PRIORITY` | 100 | Priority for OpenVPN via WAN0 |
| `OVPNWAN1PRIORITY` | 200 | Priority for OpenVPN via WAN1 |

### 3.7 System Configuration

| Parameter | Default | Description |
|-----------|---------|-------------|
| `PROCESSPRIORITY` | -5 | Process niceness (lower = higher priority) |
| `BOOTDELAYTIMER` | 0 | Seconds to wait before first check after boot |
| `SENDEMAIL` | 1 | Enable email notifications |
| `SKIPEMAILSYSTEMUPTIME` | 180 | Skip email for system uptime < this value |
| `EMAILTIMEOUT` | 30 | Email operation timeout in seconds |

### 3.8 Development Configuration

| Parameter | Default | Description |
|-----------|---------|-------------|
| `DEVMODE` | 0 | Enable developer features (1=enabled) |
| `CHECKNVRAM` | 0/1 | Check NVRAM access before operations |

## 4. State Machine

### 4.1 WAN Interface States

```
State 0: Initializing
   └─> State 1: Connecting
         └─> State 2: Connected (Active)
         └─> State 3: Disconnected
         └─> State 5: Disabled

State 4: Stopped (manual stop)
State 6: Stopping (transition state)
```

### 4.2 Failover Logic Flow

```
Start Monitoring
     |
     v
Ping Primary WAN Target
     |
     |--- Success --- Continue using Primary
     |
     v
Ping Failed (Iteration 1)
     |
     v
Wait Sleeptimer
     |
     v
Ping Primary WAN Target (Retry)
     |
     |--- Success --- Continue using Primary
     |
     v
Ping Failed (Iteration 2+)
     |
     v
Switch to Secondary WAN
     |
     v
Update Routing Tables
     |
     v
Configure OpenVPN for Secondary
     |
     v
Send Notification Email
```

### 4.3 Failback Logic Flow

```
Secondary WAN is Active
     |
     v
Ping Primary WAN Target
     |
     |--- Success --- Check if failback should occur
     |
     v
Primary Recovery Detected
     |
     v
Switch back to Primary WAN
     |
     v
Update Routing Tables
     |
     v
Configure OpenVPN for Primary
     |
     v
Send Notification Email
```

## 5. Installation Process

### 5.1 Pre-Installation Checks

```bash
# Verify JFFS custom scripts enabled
nvram get jffs2_scripts

# Check firmware compatibility
nvram get buildno

# Detect router model
nvram get model
```

### 5.2 Configuration File Creation

The script creates `/jffs/configs/wan-failover.conf` with all parameters:

```bash
# Create config file
touch ${CONFIGFILE}
chmod 666 ${CONFIGFILE}

# Set default values (if not present)
echo "WAN0TARGET=8.8.8.8" >> ${CONFIGFILE}
echo "WAN1TARGET=8.8.4.4" >> ${CONFIGFILE}
# ... all other defaults
```

### 5.3 System Hooks Setup

#### `/jffs/scripts/wan-event`
This script hook is called on WAN status changes:

```bash
#!/bin/sh
# wan-event hook for WAN Failover

sh /jffs/scripts/wan-failover.sh cron
```

#### `/jffs/configs/profile.add`
Adds convenient alias:

```bash
alias wan-failover="sh /jffs/scripts/wan-failover.sh" # Wan-Failover
```

### 5.4 Cron Job Setup

Cron entry for periodic monitoring:
```
# WAN Failover - Check every 1 minute
* * * * * sh /jffs/scripts/wan-failover.sh cron
```

## 6. Monitoring Operations

### 6.1 Ping Checks

```bash
# Primary WAN ping test
ping -c ${PINGCOUNT} -W ${PINGTIMEOUT} \
     -s ${PACKETSIZE} -I ${WAN0_IFNAME} ${WAN0TARGET}

# Secondary WAN ping test
ping -c ${PINGCOUNT} -W ${PINGTIMEOUT} \
     -s ${PACKETSIZE} -I ${WAN1_IFNAME} ${WAN1TARGET}
```

### 6.2 Packet Loss Logging

```bash
# Log packet loss percentage to temp files
echo "0" > /tmp/wan0packetloss.tmp  # No loss
echo "50" > /tmp/wan0packetloss.tmp # 50% loss
```

### 6.3 WAN Status Detection

The script queries router NVRAM for interface state:
```bash
# Get WAN connection status
nvram get wan0_connstatus  # 2 = Connected, 3 = Disconnected
nvram get wan1_connstatus
```

## 7. Failover Actions

### 7.1 Routing Table Updates

When failover occurs:

```bash
# Delete existing rules for target
ip rule del from all to ${TARGET} lookup ${WAN0_TABLE}

# Add new rule for secondary WAN
ip rule add from all to ${TARGET} lookup ${WAN1_TABLE} priority 100

# Update default route
ip route del default
ip route add default via ${WAN1_GW} dev ${WAN1_IFNAME}
```

### 7.2 OpenVPN Reconfiguration

```bash
# Stop OpenVPN and restart on new interface
killall openvpn
/etc/init.d/S50sshd restart

# Restart with WAN1 configuration
/etc/init.d/S49openvpn start
```

### 7.3 Firewall Rule Updates

```bash
# Remove existing rules
iptables -t mangle -D PREROUTING ... ${OLD_MARK}

# Add new rules for secondary interface
iptables -t mangle -A PREROUTING ... ${NEW_MARK}
```

## 8. Email Notifications

### 8.1 Notification Triggers

| Event | Email Content |
|-------|---------------|
| Failover detected | "WAN Failover: Primary failed, switching to Secondary" |
| Failback detected | "WAN Failover: Primary recovered, switching back" |
| WAN disabled | "WAN Failover: Interface disabled" |
| System boot | "WAN Failover: System started" |

### 8.2 Email Implementation

Uses amtm email or AIProtection integration:
```bash
# Send via amtm
amtm -e -s "WAN Failover Notification" -m "${MESSAGE}"

# Or use curl for external SMTP
curl --url smtp://smtp.server.com:587 ...
```

## 9. Update Mechanism

### 9.1 Version Check

```bash
# Fetch latest version from repository
LATEST=$(curl -s https://raw.githubusercontent.com/... | grep VERSION= | cut -d'"' -f2)

if [[ ${LATEST} != ${VERSION} ]]; then
    # Download update
    curl -o /tmp/wan-failover-new.sh ${REPO}wan-failover.sh

    # Verify checksum
    NEW_CHECKSUM=$(md5sum /tmp/wan-failover-new.sh | cut -d' ' -f1)

    if [[ ${NEW_CHECKSUM} == expected ]]; then
        mv /tmp/wan-failover-new.sh ${0}
        chmod +x ${0}
    fi
fi
```

## 10. Troubleshooting

### 10.1 Debug Mode

Enable debug logging:
```bash
DEVMODE=1
```

Debug output is logged to system log:
```bash
logger -p 5 -t "wan-failover" "Debug message"
```

### 10.2 Common Issues

| Issue | Cause | Solution |
|-------|-------|----------|
| No failover when WAN down | Ping target unreachable | Change WANDOGTARGET |
| Incorrect interface selected | Wrong routing table priority | Adjust rule priorities |
| Email not sent | SMTP configuration | Configure email settings |

### 10.3 Log Locations

```
System log: /var/log/messages
Script logs: syslog (tag: wan-failover)
Packet loss: /tmp/wan0packetloss.tmp, /tmp/wan1packetloss.tmp
```

## 11. Configuration Examples

### 11.1 Basic Failover Setup

```bash
WAN0TARGET=8.8.8.8          # Google DNS primary
WAN1TARGET=8.8.4.4          # Google DNS secondary
PINGCOUNT=3                 # Send 3 pings per check
PINGTIMEOUT=1               # 1 second timeout
WANDISABLEDSLEEPTIMER=10    # Wait 10s before retry
OVPNSPLITTUNNEL=1           # Use split tunneling
```

### 11.2 Load Balancing Setup

```bash
# Both targets should be reachable
WAN0TARGET=8.8.8.8
WAN1TARGET=1.1.1.1          # Cloudflare DNS

# FWMarks for load balancing
WAN0MARK=0x80000000
WAN1MARK=0x90000000
WAN0MASK=0xf0000000
WAN1MASK=0xf0000000

# Equal priority rules for load balancing
LBRULEPRIORITY=150
```

### 11.3 QoS Configuration

```bash
# WAN0 with 100Mbps up/down
WAN0_QOS_ENABLE=1
WAN0_QOS_IBW=102400         # 100 Mbps in Kbps
WAN0_QOS_OBW=102400
WAN0_QOS_OVERHEAD=24

# WAN1 with 50Mbps up/down
WAN1_QOS_ENABLE=1
WAN1_QOS_IBW=51200
WAN1_QOS_OBW=51200
```

## 12. Performance Considerations

### 12.1 Process Priority

Recommended values:
- `-5` to `0`: High priority (recommended)
- `1` to `5`: Normal priority
- `>5`: Low priority (not recommended)

### 12.2 Check Interval

Default: Every minute (cron-based)
For faster failover: Use manual mode with shorter intervals

### 12.3 Memory Usage

Typical memory footprint:
- Script loaded: ~500KB
- Active processes: ~1MB
- Total: < 2MB on most routers
