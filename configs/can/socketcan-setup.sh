#!/bin/bash
# socketcan-setup.sh - Configure SocketCAN interfaces for S32G3 GoldBox 3
# Supports FlexCAN (2 interfaces) and LLCE CAN (16 interfaces)

set -euo pipefail

# Default CAN configuration
DEFAULT_BITRATE=500000        # 500 Kbit/s
DEFAULT_SAMPLE_POINT=0.875    # 87.5%
FD_DBITRATE=2000000           # 2 Mbit/s for CAN-FD data phase
FD_DSAMPLE_POINT=0.75         # 75% for data phase

# Interface lists
FLEXCAN_INTERFACES=("can0" "can1")
LLCE_CAN_INTERFACES=("llce_can0" "llce_can1" "llce_can2" "llce_can3"
                     "llce_can4" "llce_can5" "llce_can6" "llce_can7"
                     "llce_can8" "llce_can9" "llce_can10" "llce_can11"
                     "llce_can12" "llce_can13" "llce_can14" "llce_can15")

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*"
}

check_root() {
    if [ "$(id -u)" -ne 0 ]; then
        echo "ERROR: This script must be run as root"
        exit 1
    fi
}

load_can_modules() {
    log "Loading CAN kernel modules..."
    
    modprobe can || true
    modprobe can_raw || true
    modprobe can_bcm || true
    modprobe can_gw || true
    
    # FlexCAN driver
    modprobe flexcan || log "WARNING: flexcan module not available"
    
    # LLCE CAN requires LLCE firmware and mailbox
    if [ -f /lib/firmware/llce_fw.bin ]; then
        modprobe llce_mailbox || true
        modprobe llce_can || log "WARNING: llce_can module not available"
    else
        log "WARNING: LLCE firmware not found, LLCE CAN interfaces unavailable"
    fi
}

wait_for_interface() {
    local interface=$1
    local timeout=${2:-5}
    local count=0
    
    while [ $count -lt $timeout ]; do
        if ip link show "$interface" &>/dev/null; then
            return 0
        fi
        sleep 1
        ((count++))
    done
    return 1
}

configure_can_interface() {
    local interface=$1
    local bitrate=${2:-$DEFAULT_BITRATE}
    local fd_enabled=${3:-false}
    
    if ! ip link show "$interface" &>/dev/null; then
        log "Interface $interface not found, skipping"
        return 1
    fi
    
    log "Configuring $interface (bitrate: $bitrate)"
    
    # Bring interface down first
    ip link set "$interface" down 2>/dev/null || true
    
    if [ "$fd_enabled" = "true" ]; then
        # CAN-FD configuration
        ip link set "$interface" type can \
            bitrate "$bitrate" \
            sample-point "$DEFAULT_SAMPLE_POINT" \
            dbitrate "$FD_DBITRATE" \
            dsample-point "$FD_DSAMPLE_POINT" \
            fd on \
            restart-ms 100
    else
        # Classic CAN configuration
        ip link set "$interface" type can \
            bitrate "$bitrate" \
            sample-point "$DEFAULT_SAMPLE_POINT" \
            restart-ms 100
    fi
    
    # Bring interface up
    ip link set "$interface" up
    
    log "$interface configured and UP"
}

configure_flexcan() {
    log "Configuring FlexCAN interfaces..."
    
    for interface in "${FLEXCAN_INTERFACES[@]}"; do
        if wait_for_interface "$interface" 2; then
            configure_can_interface "$interface" "$DEFAULT_BITRATE" "true"
        else
            log "FlexCAN interface $interface not available"
        fi
    done
}

configure_llce_can() {
    log "Configuring LLCE CAN interfaces..."
    
    # Check if LLCE driver is loaded
    if ! lsmod | grep -q llce_can; then
        log "LLCE CAN driver not loaded, skipping LLCE interfaces"
        return
    fi
    
    for interface in "${LLCE_CAN_INTERFACES[@]}"; do
        if wait_for_interface "$interface" 2; then
            # LLCE CAN supports CAN-FD
            configure_can_interface "$interface" "$DEFAULT_BITRATE" "true"
        else
            log "LLCE interface $interface not available"
        fi
    done
}

create_virtual_can() {
    local vcan_name=${1:-vcan0}
    
    log "Creating virtual CAN interface: $vcan_name"
    
    modprobe vcan || true
    
    if ! ip link show "$vcan_name" &>/dev/null; then
        ip link add dev "$vcan_name" type vcan
    fi
    
    ip link set "$vcan_name" up
    log "$vcan_name created and UP"
}

setup_can_gateway() {
    log "Setting up CAN gateway for inter-bus routing..."
    
    modprobe can_gw || true
    
    # Example: Route messages from can0 to can1 (disabled by default)
    # Uncomment and modify as needed:
    # cangw -A -s can0 -d can1 -e
    # cangw -A -s can1 -d can0 -e
    
    log "CAN gateway ready (no routes configured by default)"
}

show_status() {
    echo ""
    echo "=== CAN Interface Status ==="
    echo ""
    
    # Show all CAN interfaces
    for interface in "${FLEXCAN_INTERFACES[@]}" "${LLCE_CAN_INTERFACES[@]}"; do
        if ip link show "$interface" &>/dev/null; then
            echo "--- $interface ---"
            ip -details link show "$interface" 2>/dev/null | grep -E "can|state|link"
            echo ""
        fi
    done
    
    # Show virtual CAN if exists
    if ip link show vcan0 &>/dev/null; then
        echo "--- vcan0 (virtual) ---"
        ip link show vcan0
        echo ""
    fi
    
    # Show gateway rules
    echo "=== CAN Gateway Rules ==="
    cangw -L 2>/dev/null || echo "(no gateway rules)"
}

stop_all() {
    log "Stopping all CAN interfaces..."
    
    for interface in "${FLEXCAN_INTERFACES[@]}" "${LLCE_CAN_INTERFACES[@]}"; do
        if ip link show "$interface" &>/dev/null; then
            ip link set "$interface" down 2>/dev/null || true
            log "$interface DOWN"
        fi
    done
    
    # Remove virtual CAN
    if ip link show vcan0 &>/dev/null; then
        ip link delete vcan0 2>/dev/null || true
        log "vcan0 removed"
    fi
    
    # Clear gateway rules
    cangw -F 2>/dev/null || true
}

usage() {
    cat << EOF
Usage: $0 [COMMAND] [OPTIONS]

Commands:
  start       Configure and bring up all CAN interfaces (default)
  stop        Bring down all CAN interfaces
  restart     Restart all CAN interfaces
  status      Show CAN interface status
  flexcan     Configure only FlexCAN interfaces
  llce        Configure only LLCE CAN interfaces
  vcan        Create virtual CAN interface for testing

Options:
  --bitrate RATE    Set bitrate (default: $DEFAULT_BITRATE)
  --fd              Enable CAN-FD mode
  --help, -h        Show this help

Examples:
  $0 start                    # Start all CAN with defaults
  $0 start --bitrate 1000000  # Start with 1Mbit/s
  $0 vcan                     # Create vcan0 for testing
  $0 status                   # Show interface status
EOF
}

main() {
    local command="${1:-start}"
    shift || true
    
    # Parse options
    local bitrate="$DEFAULT_BITRATE"
    local fd_mode="false"
    
    while [[ $# -gt 0 ]]; do
        case $1 in
            --bitrate)
                bitrate="$2"
                shift 2
                ;;
            --fd)
                fd_mode="true"
                shift
                ;;
            --help|-h)
                usage
                exit 0
                ;;
            *)
                echo "Unknown option: $1"
                usage
                exit 1
                ;;
        esac
    done
    
    check_root
    
    case "$command" in
        start)
            load_can_modules
            configure_flexcan
            configure_llce_can
            setup_can_gateway
            show_status
            ;;
        stop)
            stop_all
            ;;
        restart)
            stop_all
            sleep 1
            load_can_modules
            configure_flexcan
            configure_llce_can
            show_status
            ;;
        status)
            show_status
            ;;
        flexcan)
            load_can_modules
            configure_flexcan
            ;;
        llce)
            load_can_modules
            configure_llce_can
            ;;
        vcan)
            create_virtual_can "${2:-vcan0}"
            ;;
        *)
            echo "Unknown command: $command"
            usage
            exit 1
            ;;
    esac
}

main "$@"
