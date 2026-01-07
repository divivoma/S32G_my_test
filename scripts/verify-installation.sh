#!/bin/bash
# verify-installation.sh - Verify ROS2 and S32G3 hardware configuration
# Run on target system to validate the installation

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

PASS_COUNT=0
FAIL_COUNT=0
WARN_COUNT=0

log_pass() {
    echo -e "${GREEN}[PASS]${NC} $1"
    ((PASS_COUNT++))
}

log_fail() {
    echo -e "${RED}[FAIL]${NC} $1"
    ((FAIL_COUNT++))
}

log_warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
    ((WARN_COUNT++))
}

log_info() {
    echo "[INFO] $1"
}

# ==========================================
# System Checks
# ==========================================

check_architecture() {
    log_info "Checking system architecture..."
    local arch
    arch=$(uname -m)
    
    if [ "$arch" = "aarch64" ]; then
        log_pass "Architecture: $arch (ARM64)"
    else
        log_warn "Architecture: $arch (expected aarch64)"
    fi
}

check_ubuntu_version() {
    log_info "Checking Ubuntu version..."
    
    if [ -f /etc/os-release ]; then
        source /etc/os-release
        if [ "${VERSION_ID:-}" = "22.04" ]; then
            log_pass "Ubuntu version: $VERSION_ID ($VERSION_CODENAME)"
        else
            log_warn "Ubuntu version: ${VERSION_ID:-unknown} (expected 22.04)"
        fi
    else
        log_fail "Cannot determine OS version"
    fi
}

check_disk_space() {
    log_info "Checking disk space..."
    local available
    available=$(df -m / | tail -1 | awk '{print $4}')
    
    if [ "$available" -gt 1000 ]; then
        log_pass "Disk space: ${available}MB available"
    elif [ "$available" -gt 500 ]; then
        log_warn "Disk space: ${available}MB (low)"
    else
        log_fail "Disk space: ${available}MB (critical)"
    fi
}

check_kernel() {
    log_info "Checking kernel..."
    local kernel_ver
    kernel_ver=$(uname -r)
    
    if echo "$kernel_ver" | grep -q "s32"; then
        log_pass "Kernel: $kernel_ver (S32G3)"
    elif echo "$kernel_ver" | grep -q "rt"; then
        log_pass "Kernel: $kernel_ver (PREEMPT_RT)"
    else
        log_warn "Kernel: $kernel_ver (may not be S32G3 optimized)"
    fi
}

# ==========================================
# ROS2 Checks
# ==========================================

check_ros2_installation() {
    log_info "Checking ROS2 installation..."
    
    if [ -d /opt/ros/iron ]; then
        log_pass "ROS2 Iron installed at /opt/ros/iron"
    else
        log_fail "ROS2 Iron not found at /opt/ros/iron"
        return 1
    fi
    
    # Source ROS2 and check CLI
    if source /opt/ros/iron/setup.bash 2>/dev/null; then
        if ros2 --version &>/dev/null; then
            local version
            version=$(ros2 --version 2>&1 | head -1)
            log_pass "ROS2 CLI working: $version"
        else
            log_fail "ROS2 CLI not working"
        fi
    else
        log_fail "Cannot source ROS2 setup.bash"
    fi
}

check_ros2_packages() {
    log_info "Checking ROS2 packages..."
    
    source /opt/ros/iron/setup.bash 2>/dev/null || return 1
    
    local packages=("rclcpp" "rclpy" "std_msgs" "sensor_msgs")
    
    for pkg in "${packages[@]}"; do
        if ros2 pkg list 2>/dev/null | grep -q "^$pkg\$"; then
            log_pass "Package: $pkg"
        else
            log_warn "Package missing: $pkg"
        fi
    done
    
    # Check CAN packages
    if ros2 pkg list 2>/dev/null | grep -q "ros2_socketcan\|can_msgs"; then
        log_pass "CAN packages available"
    else
        log_warn "CAN packages not installed (ros2_socketcan, can_msgs)"
    fi
}

check_ros2_environment() {
    log_info "Checking ROS2 environment..."
    
    if [ -f /etc/ros2/setup.bash ]; then
        log_pass "System-wide ROS2 setup exists"
    else
        log_warn "No system-wide ROS2 setup at /etc/ros2/setup.bash"
    fi
    
    if [ -f /etc/profile.d/ros2.sh ]; then
        log_pass "ROS2 profile script exists"
    else
        log_warn "No ROS2 profile at /etc/profile.d/ros2.sh"
    fi
    
    if [ -n "${RMW_IMPLEMENTATION:-}" ]; then
        log_pass "RMW_IMPLEMENTATION: $RMW_IMPLEMENTATION"
    else
        log_info "RMW_IMPLEMENTATION not set (will use default)"
    fi
}

check_cyclonedds() {
    log_info "Checking CycloneDDS configuration..."
    
    if [ -f /etc/cyclonedds/cyclonedds.xml ]; then
        log_pass "CycloneDDS config exists"
    else
        log_warn "CycloneDDS config not found at /etc/cyclonedds/cyclonedds.xml"
    fi
}

# ==========================================
# CAN Interface Checks
# ==========================================

check_can_modules() {
    log_info "Checking CAN kernel modules..."
    
    local modules=("can" "can_raw" "can_bcm")
    
    for mod in "${modules[@]}"; do
        if lsmod | grep -q "^$mod"; then
            log_pass "Module loaded: $mod"
        else
            # Try to load it
            if modprobe "$mod" 2>/dev/null; then
                log_pass "Module loaded: $mod (just loaded)"
            else
                log_warn "Module not available: $mod"
            fi
        fi
    done
    
    # Check FlexCAN
    if lsmod | grep -q flexcan; then
        log_pass "FlexCAN driver loaded"
    else
        log_info "FlexCAN driver not loaded (may be built-in)"
    fi
    
    # Check LLCE CAN
    if lsmod | grep -q llce_can; then
        log_pass "LLCE CAN driver loaded"
    else
        log_info "LLCE CAN driver not loaded (may need firmware)"
    fi
}

check_can_interfaces() {
    log_info "Checking CAN interfaces..."
    
    local can_count=0
    
    # Check FlexCAN interfaces
    for iface in can0 can1; do
        if ip link show "$iface" &>/dev/null; then
            log_pass "Interface exists: $iface"
            ((can_count++))
            
            # Check if up
            if ip link show "$iface" | grep -q "state UP"; then
                log_pass "Interface UP: $iface"
            else
                log_info "Interface DOWN: $iface (run socketcan-setup.sh)"
            fi
        else
            log_info "Interface not found: $iface (FlexCAN)"
        fi
    done
    
    # Check LLCE CAN interfaces
    for i in $(seq 0 15); do
        if ip link show "llce_can$i" &>/dev/null; then
            ((can_count++))
        fi
    done
    
    if [ $can_count -gt 0 ]; then
        log_pass "Total CAN interfaces found: $can_count"
    else
        log_warn "No CAN interfaces found"
    fi
}

check_can_utils() {
    log_info "Checking CAN utilities..."
    
    local utils=("candump" "cansend" "cangen" "canplayer")
    
    for util in "${utils[@]}"; do
        if command -v "$util" &>/dev/null; then
            log_pass "Utility available: $util"
        else
            log_warn "Utility missing: $util (apt install can-utils)"
        fi
    done
}

# ==========================================
# Network Checks
# ==========================================

check_network_interfaces() {
    log_info "Checking network interfaces..."
    
    # Check GMAC/eth0
    if ip link show eth0 &>/dev/null; then
        log_pass "GMAC interface: eth0"
        if ip addr show eth0 | grep -q "inet "; then
            local ip
            ip=$(ip addr show eth0 | grep "inet " | awk '{print $2}')
            log_pass "eth0 IP: $ip"
        else
            log_warn "eth0 has no IP address"
        fi
    else
        log_info "eth0 not found (may be named differently)"
    fi
    
    # Check PFE interfaces
    for iface in pfe0 pfe1 pfe2; do
        if ip link show "$iface" &>/dev/null; then
            log_pass "PFE interface: $iface"
        else
            log_info "PFE interface not found: $iface"
        fi
    done
    
    # Check DSA switch ports
    local swp_count=0
    for i in $(seq 1 10); do
        if ip link show "swp$i" &>/dev/null; then
            ((swp_count++))
        fi
    done
    if [ $swp_count -gt 0 ]; then
        log_pass "SJA1110 switch ports: $swp_count"
    else
        log_info "No SJA1110 switch ports found (DSA not enabled)"
    fi
}

check_multicast() {
    log_info "Checking multicast support..."
    
    local has_multicast=false
    for iface in eth0 pfe0 pfe1 pfe2; do
        if ip link show "$iface" 2>/dev/null | grep -q "MULTICAST"; then
            has_multicast=true
            break
        fi
    done
    
    if [ "$has_multicast" = "true" ]; then
        log_pass "Multicast supported on network interfaces"
    else
        log_warn "Multicast may not be configured"
    fi
}

# ==========================================
# Hardware Checks
# ==========================================

check_s32g3_hardware() {
    log_info "Checking S32G3 hardware..."
    
    # Check CPU info
    if grep -q "Cortex-A53" /proc/cpuinfo 2>/dev/null; then
        local cpu_count
        cpu_count=$(grep -c "processor" /proc/cpuinfo)
        log_pass "CPU: Cortex-A53 x $cpu_count"
    else
        log_info "CPU info not matching expected S32G3"
    fi
    
    # Check device tree
    if [ -f /proc/device-tree/model ]; then
        local model
        model=$(tr -d '\0' < /proc/device-tree/model)
        log_pass "Device: $model"
    else
        log_info "Device tree model not available"
    fi
    
    # Check compatible
    if [ -f /proc/device-tree/compatible ]; then
        if grep -q "s32g" /proc/device-tree/compatible 2>/dev/null; then
            log_pass "S32G platform detected"
        fi
    fi
}

check_systemd_services() {
    log_info "Checking systemd services..."
    
    local services=("can-interfaces" "pfe-network" "ros2-setup")
    
    for svc in "${services[@]}"; do
        if systemctl list-unit-files | grep -q "${svc}.service"; then
            if systemctl is-enabled "${svc}.service" &>/dev/null; then
                log_pass "Service enabled: ${svc}"
            else
                log_info "Service exists but not enabled: ${svc}"
            fi
        else
            log_info "Service not installed: ${svc}"
        fi
    done
}

# ==========================================
# Main
# ==========================================

print_summary() {
    echo ""
    echo "========================================"
    echo "Verification Summary"
    echo "========================================"
    echo -e "${GREEN}PASS: $PASS_COUNT${NC}"
    echo -e "${YELLOW}WARN: $WARN_COUNT${NC}"
    echo -e "${RED}FAIL: $FAIL_COUNT${NC}"
    echo ""
    
    if [ $FAIL_COUNT -eq 0 ]; then
        echo -e "${GREEN}All critical checks passed!${NC}"
        if [ $WARN_COUNT -gt 0 ]; then
            echo "Some warnings need attention for full functionality."
        fi
        return 0
    else
        echo -e "${RED}Some critical checks failed.${NC}"
        echo "Review the output above and fix the issues."
        return 1
    fi
}

main() {
    echo "========================================"
    echo "S32G3 ROS2 Installation Verification"
    echo "========================================"
    echo ""
    
    # System checks
    echo "=== System ===" 
    check_architecture
    check_ubuntu_version
    check_disk_space
    check_kernel
    echo ""
    
    # ROS2 checks
    echo "=== ROS2 ==="
    check_ros2_installation
    check_ros2_packages
    check_ros2_environment
    check_cyclonedds
    echo ""
    
    # CAN checks
    echo "=== CAN ==="
    check_can_modules
    check_can_interfaces
    check_can_utils
    echo ""
    
    # Network checks
    echo "=== Network ==="
    check_network_interfaces
    check_multicast
    echo ""
    
    # Hardware checks
    echo "=== Hardware ==="
    check_s32g3_hardware
    check_systemd_services
    echo ""
    
    print_summary
}

# Parse arguments
case "${1:-}" in
    --help|-h)
        echo "Usage: $0 [OPTIONS]"
        echo ""
        echo "Verify ROS2 and S32G3 hardware configuration."
        echo ""
        echo "Options:"
        echo "  --help, -h    Show this help"
        echo "  --quick       Run only essential checks"
        exit 0
        ;;
    --quick)
        echo "Quick verification..."
        check_ros2_installation
        check_can_interfaces
        check_network_interfaces
        print_summary
        ;;
    *)
        main
        ;;
esac
