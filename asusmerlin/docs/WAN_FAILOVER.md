# WAN Failover Documentation

## Overview

`wan-failover.sh` manages dual WAN connectivity on ASUS Merlin routers with intelligent failover and load balancing capabilities.

## Features

- **Failover Mode**: Automatic switching to secondary WAN when primary fails
- **Load Balancing Mode**: Traffic distribution across both WAN interfaces
- **Automatic Failback**: Return to primary WAN after recovery
- **QoS Support**: Per-WAN bandwidth limiting
- **OpenVPN Integration**: Reconfigure tunnels on interface change
- **Email Notifications**: Alerts on failover/failback events

## Operation Modes

### Failover Mode (Default)

In this mode, one WAN is active at a time:
- Primary WAN handles all traffic when available
- Secondary takes over when primary fails
- Automatic return to primary after recovery

### Load Balancing Mode

Traffic is distributed across both interfaces:
- Uses FWMark-based routing for even distribution
- Configurable per-interface priorities

## Configuration

Edit `/jffs/configs/wan-failover.conf`:

```bash
# Health check settings
WAN0TARGET=8.8.8.8          # DNS server to ping for WAN0
WAN1TARGET=8.8.4.4          # DNS server to ping for WAN1
PINGCOUNT=3                 # Pings per check
PINGTIMEOUT=1               # Timeout in seconds

# Operation mode: failover or lb (load balancing)
RUNMODE=failover

# QoS settings (optional)
WAN0_QOS_ENABLE=1
WAN0_QOS_IBW=102400         # Inbound Kbps
WAN0_QOS_OBW=102400         # Outbound Kbps

# Email notifications
SENDEMAIL=1                 # Enable email alerts
```

## Commands

```bash
wan-failover menu       # Interactive menu interface
wan-failover status     # Display current status
wan-failover run        # Single execution cycle
wan-failover manual     # Run monitoring loop (Ctrl+C to stop)
wan-failover init       # Initialize routing rules only
```

## Menu Options

1. **Status Information** - Show WAN status and current routing
2. **Readme** - Display documentation
3. **Install** - Install/upgrade script
4. **Uninstall** - Remove script (config preserved)
5. **Configuration** - Interactive config wizard
6. **Check for Updates** - Check repository for new versions
7. **Run** - Schedule via cron job
8. **Manual Execution** - Run monitoring session
9. **Initiate Routing Only** - Setup routing rules without monitoring
10. **Monitor System Logs** - View script logs in real-time
11. **Capture System Logs** - Save logs to file
12. **Restart Script** - Gracefully restart running instance
13. **Kill All Instances** - Stop all script processes
14. **Switch Primary WAN** - Manually change active interface

## Routing Tables

The script uses custom routing tables:

| Table ID | Name | Purpose |
|----------|------|---------|
| 100 | wan0_route | Custom routes for primary WAN |
| 101 | wan1_route | Custom routes for secondary WAN |
| 200 | vpn_wan0 | OpenVPN via primary |
| 201 | vpn_wan1 | OpenVPN via secondary |

## IPTables Rules

```bash
# Load balancing marks
iptables -t mangle -A PREROUTING -m mark --mark $WAN0_MASK/$WAN0_MASK \
    -j MARK --set-xmark $WAN0_MARK

# Policy rules for OpenVPN
iptables -t mangle -A PREROUTING -i tun* -j MARK --set-mark $PRIORITY
```

## Troubleshooting

### Debug Mode

Enable debug logging in config:
```bash
DEVMODE=1
```

### Common Issues

| Issue | Solution |
|-------|----------|
| No failover when WAN down | Check WANDTARGET is reachable |
| Incorrect interface selected | Adjust rule priorities |
| Email not sent | Verify SMTP settings |

### Log Locations

- System log: `/var/log/messages`
- Script logs: syslog (tag: `wan-failover`)
- Packet loss stats: `/tmp/wan0packetloss.tmp`, `/tmp/wan1packetloss.tmp`
