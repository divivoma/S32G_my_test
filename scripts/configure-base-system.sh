#!/bin/bash
# configure-base-system.sh - Configure Ubuntu 22.04 for S32G3 GoldBox 3
# Run this on target or in chroot environment

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Detect if running in chroot or on target
if [ -f /etc/s32g3-configured ]; then
    echo "System already configured. To reconfigure, remove /etc/s32g3-configured"
    exit 0
fi

check_root() {
    if [ "$(id -u)" -ne 0 ]; then
        echo "ERROR: This script must be run as root"
        exit 1
    fi
}

configure_locale() {
    echo "Configuring locale..."
    
    # Ensure UTF-8 locale is available
    if ! locale -a | grep -q "en_US.utf8"; then
        locale-gen en_US.UTF-8
    fi
    
    update-locale LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8
    
    cat > /etc/default/locale << EOF
LANG=en_US.UTF-8
LC_ALL=en_US.UTF-8
EOF
}

configure_hostname() {
    echo "Configuring hostname..."
    
    local hostname="${1:-s32g3-ros2}"
    echo "$hostname" > /etc/hostname
    
    # Update /etc/hosts
    if ! grep -q "$hostname" /etc/hosts; then
        sed -i "s/127.0.0.1.*/127.0.0.1\tlocalhost $hostname/" /etc/hosts
    fi
}

configure_apt_sources() {
    echo "Configuring apt sources for ARM64..."
    
    cat > /etc/apt/sources.list << 'EOF'
deb http://ports.ubuntu.com/ubuntu-ports jammy main restricted universe multiverse
deb http://ports.ubuntu.com/ubuntu-ports jammy-updates main restricted universe multiverse
deb http://ports.ubuntu.com/ubuntu-ports jammy-security main restricted universe multiverse
deb http://ports.ubuntu.com/ubuntu-ports jammy-backports main restricted universe multiverse
EOF
    
    apt-get update
}

install_base_packages() {
    echo "Installing base packages..."
    
    apt-get install -y --no-install-recommends \
        sudo \
        systemd \
        systemd-sysv \
        dbus \
        network-manager \
        openssh-server \
        vim-tiny \
        wget \
        curl \
        gnupg \
        lsb-release \
        software-properties-common \
        ca-certificates \
        can-utils \
        iproute2 \
        net-tools \
        i2c-tools \
        usbutils \
        pciutils \
        ethtool \
        iptables \
        bridge-utils \
        linux-firmware \
        device-tree-compiler \
        u-boot-tools \
        kmod \
        udev
}

configure_kernel_modules() {
    echo "Configuring kernel modules for S32G3..."
    
    # Create modules load configuration
    cat > /etc/modules-load.d/s32g3.conf << 'EOF'
# S32G3 GoldBox 3 kernel modules

# CAN modules
can
can_raw
can_bcm
can_gw
vcan

# FlexCAN driver
flexcan

# LLCE CAN modules (loaded after LLCE firmware)
# llce_can
# llce_can_logger

# Ethernet
stmmac
dwmac-s32cc

# SJA1105/1110 DSA switch
sja1105

# USB
ci_hdrc_imx
chipidea

# I2C
i2c-imx

# SPI
spi-fsl-dspi
spi-fsl-lpspi
spi-fsl-qspi

# GPIO
gpio-siul2-s32cc

# Watchdog
s32cc_wdt
EOF

    # Create module parameters
    cat > /etc/modprobe.d/s32g3.conf << 'EOF'
# S32G3 module parameters

# CAN bus termination and bitrate defaults handled by socketcan-setup.sh
EOF
}

configure_udev_rules() {
    echo "Configuring udev rules..."
    
    # CAN interface naming rules
    cat > /etc/udev/rules.d/80-can.rules << 'EOF'
# Consistent naming for CAN interfaces on S32G3

# FlexCAN interfaces
SUBSYSTEM=="net", ACTION=="add", DRIVERS=="flexcan", ATTR{dev_id}=="0x0", NAME="can0"
SUBSYSTEM=="net", ACTION=="add", DRIVERS=="flexcan", ATTR{dev_id}=="0x1", NAME="can1"

# Set CAN interface permissions
SUBSYSTEM=="net", ACTION=="add", KERNEL=="can*", MODE="0660", GROUP="dialout"
SUBSYSTEM=="net", ACTION=="add", KERNEL=="llce_can*", MODE="0660", GROUP="dialout"
SUBSYSTEM=="net", ACTION=="add", KERNEL=="vcan*", MODE="0660", GROUP="dialout"
EOF

    # Serial/UART rules for S32G3
    cat > /etc/udev/rules.d/80-serial.rules << 'EOF'
# S32G3 LINFlexD UART
SUBSYSTEM=="tty", KERNEL=="ttyLF*", MODE="0660", GROUP="dialout"
EOF

    # PFE and network interface rules
    cat > /etc/udev/rules.d/80-network.rules << 'EOF'
# S32G3 PFE network interfaces
SUBSYSTEM=="net", ACTION=="add", DRIVERS=="pfeng", MODE="0660"

# SJA1110 switch ports
SUBSYSTEM=="net", ACTION=="add", ATTR{phys_switch_id}!="", MODE="0660"
EOF
}

configure_network() {
    echo "Configuring network..."
    
    # Create NetworkManager configuration for Ethernet
    mkdir -p /etc/NetworkManager/system-connections
    
    cat > /etc/NetworkManager/conf.d/10-s32g3.conf << 'EOF'
[main]
plugins=keyfile

[keyfile]
unmanaged-devices=interface-name:can*;interface-name:llce_can*;interface-name:vcan*
EOF

    # Default DHCP configuration for gmac0/eth0
    cat > /etc/NetworkManager/system-connections/eth0.nmconnection << 'EOF'
[connection]
id=Wired connection 1
uuid=12345678-1234-1234-1234-123456789abc
type=ethernet
autoconnect=true
interface-name=eth0

[ethernet]

[ipv4]
method=auto

[ipv6]
method=auto
EOF
    chmod 600 /etc/NetworkManager/system-connections/eth0.nmconnection
}

configure_systemd_services() {
    echo "Configuring systemd services..."
    
    # Enable essential services
    systemctl enable NetworkManager 2>/dev/null || true
    systemctl enable ssh 2>/dev/null || true
    systemctl enable systemd-timesyncd 2>/dev/null || true
    
    # Disable unnecessary services
    systemctl disable apt-daily.timer 2>/dev/null || true
    systemctl disable apt-daily-upgrade.timer 2>/dev/null || true
}

create_default_user() {
    echo "Creating default user..."
    
    local username="${1:-ros2}"
    local password="${2:-ros2}"
    
    if ! id "$username" &>/dev/null; then
        useradd -m -s /bin/bash -G sudo,dialout,plugdev "$username"
        echo "${username}:${password}" | chpasswd
        echo "Created user: $username (password: $password)"
    else
        echo "User $username already exists"
    fi
    
    # Allow passwordless sudo for ros2 user (development convenience)
    echo "${username} ALL=(ALL) NOPASSWD:ALL" > "/etc/sudoers.d/${username}"
    chmod 440 "/etc/sudoers.d/${username}"
}

configure_kernel_cmdline() {
    echo "Preparing kernel command line configuration..."
    
    # Create extlinux configuration for U-Boot
    mkdir -p /boot/extlinux
    
    cat > /boot/extlinux/extlinux.conf << 'EOF'
# S32G3 GoldBox 3 boot configuration
# Adjust kernel and DTB paths as needed after kernel installation

TIMEOUT 30
DEFAULT s32g3-ros2

LABEL s32g3-ros2
    MENU LABEL Ubuntu 22.04 with ROS2 Iron
    LINUX /boot/Image
    FDT /boot/s32g399a-rdb3.dtb
    APPEND root=/dev/mmcblk0p2 rootwait rw console=ttyLF0,115200 earlycon
EOF
}

mark_configured() {
    date > /etc/s32g3-configured
    echo "S32G3 configuration completed on $(cat /etc/s32g3-configured)"
}

print_summary() {
    echo ""
    echo "========================================"
    echo "S32G3 Base System Configuration Complete"
    echo "========================================"
    echo ""
    echo "Configured:"
    echo "  - Locale: en_US.UTF-8"
    echo "  - Hostname: $(cat /etc/hostname)"
    echo "  - User: ros2 (password: ros2)"
    echo "  - Kernel modules for S32G3 hardware"
    echo "  - udev rules for CAN/serial/network"
    echo "  - NetworkManager with DHCP on eth0"
    echo ""
    echo "Next steps:"
    echo "  1. Install ROS2: ./install-ros2-iron.sh"
    echo "  2. Install S32G3 kernel packages"
    echo "  3. Configure CAN interfaces: configs/can/socketcan-setup.sh"
    echo ""
}

main() {
    echo "S32G3 Ubuntu 22.04 Base System Configuration"
    echo "============================================="
    echo ""
    
    check_root
    
    configure_locale
    configure_hostname "${HOSTNAME:-s32g3-ros2}"
    configure_apt_sources
    install_base_packages
    configure_kernel_modules
    configure_udev_rules
    configure_network
    configure_systemd_services
    create_default_user "ros2" "ros2"
    configure_kernel_cmdline
    mark_configured
    print_summary
}

# Parse arguments
while [[ $# -gt 0 ]]; do
    case $1 in
        --hostname)
            HOSTNAME="$2"
            shift 2
            ;;
        --help|-h)
            echo "Usage: $0 [OPTIONS]"
            echo ""
            echo "Options:"
            echo "  --hostname NAME    Set system hostname (default: s32g3-ros2)"
            echo "  --help, -h         Show this help"
            exit 0
            ;;
        *)
            echo "Unknown option: $1"
            exit 1
            ;;
    esac
done

main
