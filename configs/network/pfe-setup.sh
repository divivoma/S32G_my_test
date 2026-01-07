#!/bin/bash
# pfe-setup.sh - Configure PFE (Packet Forwarding Engine) network interfaces
# for S32G3 GoldBox 3

set -euo pipefail

# PFE network interfaces
PFE_INTERFACES=("pfe0" "pfe1" "pfe2")

# GMAC interface
GMAC_INTERFACE="eth0"

# Default IP configuration (DHCP by default)
USE_STATIC_IP=${USE_STATIC_IP:-false}

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] PFE: $*"
}

check_root() {
    if [ "$(id -u)" -ne 0 ]; then
        echo "ERROR: This script must be run as root"
        exit 1
    fi
}

load_pfe_modules() {
    log "Loading PFE kernel modules..."
    
    # Load STMMAC/DWMAC driver for GMAC
    modprobe stmmac || true
    modprobe dwmac-s32cc || log "Note: dwmac-s32cc built-in or not available"
    
    # PFE driver (may be named pfeng or similar)
    modprobe pfeng 2>/dev/null || \
    modprobe pfe 2>/dev/null || \
        log "Note: PFE driver may be built-in or named differently"
    
    # PHY drivers
    modprobe aquantia || true  # For AQR113C on RDB3
    modprobe micrel || true    # For KSZ9031 GMAC PHY
}

wait_for_interface() {
    local interface=$1
    local timeout=${2:-10}
    local count=0
    
    log "Waiting for interface $interface..."
    
    while [ $count -lt $timeout ]; do
        if ip link show "$interface" &>/dev/null; then
            return 0
        fi
        sleep 1
        ((count++))
    done
    
    log "Interface $interface not found after ${timeout}s"
    return 1
}

configure_gmac() {
    log "Configuring GMAC interface ($GMAC_INTERFACE)..."
    
    if ! wait_for_interface "$GMAC_INTERFACE"; then
        log "ERROR: GMAC interface not available"
        return 1
    fi
    
    # Set interface up
    ip link set "$GMAC_INTERFACE" up
    
    if [ "$USE_STATIC_IP" = "true" ]; then
        # Static IP configuration
        ip addr add "${GMAC_IP:-192.168.1.100/24}" dev "$GMAC_INTERFACE" 2>/dev/null || true
        ip route add default via "${GMAC_GATEWAY:-192.168.1.1}" 2>/dev/null || true
    else
        # Use NetworkManager/DHCP
        log "Using NetworkManager for $GMAC_INTERFACE (DHCP)"
    fi
    
    # Set MTU for optimal performance
    ip link set "$GMAC_INTERFACE" mtu 1500
    
    log "$GMAC_INTERFACE configured"
}

configure_pfe_interface() {
    local interface=$1
    local index=${interface#pfe}
    
    if ! wait_for_interface "$interface" 5; then
        log "PFE interface $interface not available"
        return 1
    fi
    
    log "Configuring $interface..."
    
    # Bring interface up
    ip link set "$interface" up
    
    # PFE interfaces can support jumbo frames
    ip link set "$interface" mtu 9000 2>/dev/null || \
        ip link set "$interface" mtu 1500
    
    # Enable multicast
    ip link set "$interface" multicast on
    
    log "$interface configured and UP"
}

configure_pfe_all() {
    log "Configuring all PFE interfaces..."
    
    for interface in "${PFE_INTERFACES[@]}"; do
        configure_pfe_interface "$interface" || true
    done
}

setup_pfe_bridge() {
    local bridge_name=${1:-pfe-br0}
    local interfaces=${2:-"pfe0 pfe1"}
    
    log "Creating PFE bridge: $bridge_name"
    
    # Create bridge
    ip link add name "$bridge_name" type bridge 2>/dev/null || true
    
    # Add interfaces to bridge
    for iface in $interfaces; do
        if ip link show "$iface" &>/dev/null; then
            ip link set "$iface" master "$bridge_name" 2>/dev/null || true
            log "Added $iface to $bridge_name"
        fi
    done
    
    # Bring up bridge
    ip link set "$bridge_name" up
    
    log "Bridge $bridge_name configured"
}

configure_multicast() {
    log "Configuring multicast for ROS2 DDS..."
    
    # Enable multicast routing
    echo 0 > /proc/sys/net/ipv4/icmp_echo_ignore_broadcasts 2>/dev/null || true
    
    # Add multicast route for ROS2 (239.255.0.0/16 is common for DDS)
    for interface in "$GMAC_INTERFACE" "${PFE_INTERFACES[@]}"; do
        if ip link show "$interface" &>/dev/null; then
            ip route add 239.255.0.0/16 dev "$interface" 2>/dev/null || true
        fi
    done
    
    log "Multicast configured for DDS/ROS2"
}

optimize_network() {
    log "Applying network optimizations for low-latency..."
    
    # Increase socket buffer sizes for high-throughput
    sysctl -w net.core.rmem_max=16777216 2>/dev/null || true
    sysctl -w net.core.wmem_max=16777216 2>/dev/null || true
    sysctl -w net.core.rmem_default=1048576 2>/dev/null || true
    sysctl -w net.core.wmem_default=1048576 2>/dev/null || true
    
    # TCP optimizations
    sysctl -w net.ipv4.tcp_rmem="4096 1048576 16777216" 2>/dev/null || true
    sysctl -w net.ipv4.tcp_wmem="4096 1048576 16777216" 2>/dev/null || true
    
    # Reduce latency
    sysctl -w net.core.netdev_budget=600 2>/dev/null || true
    sysctl -w net.core.netdev_max_backlog=10000 2>/dev/null || true
    
    # Enable timestamps for PTP if needed
    sysctl -w net.ipv4.tcp_timestamps=1 2>/dev/null || true
    
    log "Network optimizations applied"
}

show_status() {
    echo ""
    echo "=== Network Interface Status ==="
    echo ""
    
    echo "--- GMAC ($GMAC_INTERFACE) ---"
    if ip link show "$GMAC_INTERFACE" &>/dev/null; then
        ip addr show "$GMAC_INTERFACE"
        ethtool "$GMAC_INTERFACE" 2>/dev/null | grep -E "Speed|Link" || true
    else
        echo "  (not available)"
    fi
    echo ""
    
    echo "--- PFE Interfaces ---"
    for interface in "${PFE_INTERFACES[@]}"; do
        if ip link show "$interface" &>/dev/null; then
            echo "$interface:"
            ip addr show "$interface" | grep -E "state|inet"
            ethtool "$interface" 2>/dev/null | grep -E "Speed|Link" || true
        else
            echo "$interface: (not available)"
        fi
    done
    echo ""
    
    echo "--- Bridges ---"
    brctl show 2>/dev/null || ip link show type bridge
    echo ""
    
    echo "--- Routes ---"
    ip route
}

stop_all() {
    log "Stopping PFE interfaces..."
    
    for interface in "${PFE_INTERFACES[@]}"; do
        if ip link show "$interface" &>/dev/null; then
            ip link set "$interface" down 2>/dev/null || true
        fi
    done
    
    # Remove bridges
    for bridge in $(ip link show type bridge | grep pfe | cut -d: -f2 | tr -d ' '); do
        ip link delete "$bridge" 2>/dev/null || true
    done
}

usage() {
    cat << EOF
Usage: $0 [COMMAND] [OPTIONS]

Commands:
  start       Configure all network interfaces (default)
  stop        Bring down PFE interfaces
  restart     Restart network configuration
  status      Show network interface status
  gmac        Configure only GMAC/eth0
  pfe         Configure only PFE interfaces
  bridge      Create bridge between PFE interfaces
  optimize    Apply network performance optimizations

Options:
  --static    Use static IP (set GMAC_IP and GMAC_GATEWAY env vars)
  --help, -h  Show this help

Environment variables:
  USE_STATIC_IP=true   Enable static IP for GMAC
  GMAC_IP=x.x.x.x/xx   Static IP for GMAC
  GMAC_GATEWAY=x.x.x.x Default gateway

Examples:
  $0 start                              # Start with DHCP
  USE_STATIC_IP=true GMAC_IP=192.168.1.100/24 $0 start
  $0 bridge pfe-br0 "pfe0 pfe1"         # Bridge pfe0 and pfe1
EOF
}

main() {
    local command="${1:-start}"
    shift || true
    
    # Parse options
    while [[ $# -gt 0 ]]; do
        case $1 in
            --static)
                USE_STATIC_IP=true
                shift
                ;;
            --help|-h)
                usage
                exit 0
                ;;
            *)
                break
                ;;
        esac
    done
    
    check_root
    
    case "$command" in
        start)
            load_pfe_modules
            configure_gmac
            configure_pfe_all
            configure_multicast
            optimize_network
            show_status
            ;;
        stop)
            stop_all
            ;;
        restart)
            stop_all
            sleep 2
            load_pfe_modules
            configure_gmac
            configure_pfe_all
            configure_multicast
            show_status
            ;;
        status)
            show_status
            ;;
        gmac)
            configure_gmac
            ;;
        pfe)
            load_pfe_modules
            configure_pfe_all
            ;;
        bridge)
            setup_pfe_bridge "$@"
            ;;
        optimize)
            optimize_network
            ;;
        *)
            echo "Unknown command: $command"
            usage
            exit 1
            ;;
    esac
}

main "$@"
