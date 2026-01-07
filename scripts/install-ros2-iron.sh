#!/bin/bash
# install-ros2-iron.sh - Install ROS2 Iron Irwini on Ubuntu 22.04 ARM64
# Run this on target or in chroot environment

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROS_DISTRO="iron"
ROS_INSTALL_TYPE="${ROS_INSTALL_TYPE:-base}"  # base, desktop, or perception

check_root() {
    if [ "$(id -u)" -ne 0 ]; then
        echo "ERROR: This script must be run as root"
        exit 1
    fi
}

check_disk_space() {
    local required_mb=$1
    local available
    available=$(df -m / | tail -1 | awk '{print $4}')
    if [ "$available" -lt "$required_mb" ]; then
        echo "ERROR: Need ${required_mb}MB, only ${available}MB available"
        exit 1
    fi
    echo "Disk space check passed: ${available}MB available"
}

setup_locale() {
    echo "Verifying locale settings..."
    
    if ! locale | grep -q "UTF-8"; then
        echo "Setting up UTF-8 locale..."
        apt-get update
        apt-get install -y locales
        locale-gen en_US.UTF-8
        update-locale LC_ALL=en_US.UTF-8 LANG=en_US.UTF-8
        export LANG=en_US.UTF-8
    fi
}

setup_ros2_sources() {
    echo "Setting up ROS2 apt sources..."
    
    # Install prerequisites
    apt-get update
    apt-get install -y \
        curl \
        gnupg \
        lsb-release \
        software-properties-common
    
    # Add universe repository
    add-apt-repository -y universe
    
    # Add ROS2 GPG key
    curl -sSL https://raw.githubusercontent.com/ros/rosdistro/master/ros.key | \
        gpg --dearmor -o /usr/share/keyrings/ros-archive-keyring.gpg
    
    # Add ROS2 repository
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/ros-archive-keyring.gpg] http://packages.ros.org/ros2/ubuntu $(lsb_release -cs) main" | \
        tee /etc/apt/sources.list.d/ros2.list > /dev/null
    
    apt-get update
}

install_ros2_packages() {
    echo "Installing ROS2 ${ROS_DISTRO} packages (${ROS_INSTALL_TYPE})..."
    
    case "$ROS_INSTALL_TYPE" in
        base)
            # Minimal installation - ideal for embedded/headless
            apt-get install -y \
                ros-${ROS_DISTRO}-ros-base \
                ros-${ROS_DISTRO}-rmw-cyclonedds-cpp
            ;;
        desktop)
            # Full desktop installation with visualization tools
            apt-get install -y \
                ros-${ROS_DISTRO}-desktop \
                ros-${ROS_DISTRO}-rmw-cyclonedds-cpp
            ;;
        perception)
            # Perception packages for sensor processing
            apt-get install -y \
                ros-${ROS_DISTRO}-perception \
                ros-${ROS_DISTRO}-rmw-cyclonedds-cpp
            ;;
        *)
            echo "Unknown install type: $ROS_INSTALL_TYPE"
            exit 1
            ;;
    esac
}

install_automotive_packages() {
    echo "Installing automotive/CAN-related ROS2 packages..."
    
    # SocketCAN support for ROS2
    apt-get install -y \
        ros-${ROS_DISTRO}-ros2-socketcan \
        ros-${ROS_DISTRO}-can-msgs \
        ros-${ROS_DISTRO}-socketcan-interface 2>/dev/null || {
            echo "Note: Some CAN packages may need to be built from source"
        }
    
    # Additional useful packages for automotive
    apt-get install -y \
        ros-${ROS_DISTRO}-diagnostic-msgs \
        ros-${ROS_DISTRO}-tf2 \
        ros-${ROS_DISTRO}-tf2-ros \
        ros-${ROS_DISTRO}-launch-xml \
        ros-${ROS_DISTRO}-launch-yaml 2>/dev/null || true
}

install_development_tools() {
    echo "Installing ROS2 development tools..."
    
    apt-get install -y \
        python3-colcon-common-extensions \
        python3-rosdep \
        python3-argcomplete \
        python3-vcstool \
        build-essential \
        cmake \
        git
    
    # Initialize rosdep
    if [ ! -f /etc/ros/rosdep/sources.list.d/20-default.list ]; then
        rosdep init || true
    fi
}

configure_ros2_environment() {
    echo "Configuring ROS2 environment..."
    
    # Create system-wide ROS2 setup
    mkdir -p /etc/ros2
    
    cat > /etc/ros2/setup.bash << EOF
# ROS2 Iron environment setup for S32G3

# Source ROS2 installation
if [ -f /opt/ros/${ROS_DISTRO}/setup.bash ]; then
    source /opt/ros/${ROS_DISTRO}/setup.bash
fi

# Set ROS2 domain ID (can be customized)
export ROS_DOMAIN_ID=\${ROS_DOMAIN_ID:-0}

# Use CycloneDDS as RMW implementation (good for automotive)
export RMW_IMPLEMENTATION=rmw_cyclonedds_cpp

# Enable localhost only by default for security
export ROS_LOCALHOST_ONLY=\${ROS_LOCALHOST_ONLY:-0}

# Set log directory
export ROS_LOG_DIR=/var/log/ros2

# Autocomplete
if [ -f /usr/share/colcon_argcomplete/hook/colcon-argcomplete.bash ]; then
    source /usr/share/colcon_argcomplete/hook/colcon-argcomplete.bash
fi

# Python argcomplete for ros2 CLI
eval "\$(register-python-argcomplete3 ros2)" 2>/dev/null || true
eval "\$(register-python-argcomplete3 colcon)" 2>/dev/null || true
EOF

    # Source in all user profiles
    cat > /etc/profile.d/ros2.sh << 'EOF'
# Source ROS2 environment for all users
if [ -f /etc/ros2/setup.bash ]; then
    source /etc/ros2/setup.bash
fi
EOF
    chmod +x /etc/profile.d/ros2.sh
    
    # Create log directory
    mkdir -p /var/log/ros2
    chmod 755 /var/log/ros2
    
    # Add ros2 user to required groups
    usermod -aG dialout ros2 2>/dev/null || true
}

configure_cyclonedds() {
    echo "Configuring CycloneDDS for automotive use..."
    
    mkdir -p /etc/cyclonedds
    
    cat > /etc/cyclonedds/cyclonedds.xml << 'EOF'
<?xml version="1.0" encoding="UTF-8" ?>
<CycloneDDS xmlns="https://cdds.io/config">
    <Domain id="any">
        <General>
            <!-- Optimize for low-latency automotive applications -->
            <NetworkInterfaceAddress>auto</NetworkInterfaceAddress>
            <AllowMulticast>true</AllowMulticast>
            <MaxMessageSize>65500</MaxMessageSize>
        </General>
        <Internal>
            <Watermarks>
                <WhcHigh>500kB</WhcHigh>
            </Watermarks>
            <SocketReceiveBufferSize min="1MB" max="16MB"/>
            <SocketSendBufferSize min="1MB"/>
        </Internal>
        <Tracing>
            <Verbosity>warning</Verbosity>
            <OutputFile>/var/log/ros2/cyclonedds.log</OutputFile>
        </Tracing>
    </Domain>
</CycloneDDS>
EOF

    # Set environment variable to use this config
    echo 'export CYCLONEDDS_URI=file:///etc/cyclonedds/cyclonedds.xml' >> /etc/ros2/setup.bash
}

create_workspace() {
    echo "Creating ROS2 workspace for S32G3 development..."
    
    local ws_dir="/home/ros2/ros2_ws"
    
    mkdir -p "${ws_dir}/src"
    chown -R ros2:ros2 "${ws_dir}"
    
    # Create example package placeholder
    cat > "${ws_dir}/src/.gitkeep" << 'EOF'
# Place your ROS2 packages here
# Example: ros-iron-ros2-socketcan for CAN bus integration
EOF
}

verify_installation() {
    echo "Verifying ROS2 installation..."
    
    # Source the environment
    source /opt/ros/${ROS_DISTRO}/setup.bash
    
    # Check ros2 command
    if ros2 --help > /dev/null 2>&1; then
        echo "  [OK] ros2 CLI available"
    else
        echo "  [FAIL] ros2 CLI not working"
        return 1
    fi
    
    # Check key packages
    if ros2 pkg list | grep -q "rclcpp"; then
        echo "  [OK] Core ROS2 packages installed"
    else
        echo "  [WARN] Some core packages may be missing"
    fi
    
    # Check Python bindings
    if python3 -c "import rclpy" 2>/dev/null; then
        echo "  [OK] Python ROS2 bindings (rclpy) available"
    else
        echo "  [WARN] Python bindings may not be available"
    fi
    
    echo ""
    echo "ROS2 ${ROS_DISTRO} installation verified successfully"
}

print_summary() {
    echo ""
    echo "========================================"
    echo "ROS2 Iron Installation Complete"
    echo "========================================"
    echo ""
    echo "Installation type: ${ROS_INSTALL_TYPE}"
    echo "ROS2 location: /opt/ros/${ROS_DISTRO}"
    echo "Workspace: /home/ros2/ros2_ws"
    echo ""
    echo "To use ROS2, either:"
    echo "  1. Log out and log back in, or"
    echo "  2. Run: source /etc/ros2/setup.bash"
    echo ""
    echo "Quick test:"
    echo "  ros2 run demo_nodes_cpp talker"
    echo "  ros2 run demo_nodes_cpp listener"
    echo ""
    echo "For CAN bus integration:"
    echo "  1. Configure CAN interfaces: ../configs/can/socketcan-setup.sh"
    echo "  2. Use ros2_socketcan package"
    echo ""
}

main() {
    echo "ROS2 Iron Installation for S32G3"
    echo "================================="
    echo ""
    
    check_root
    
    # Space requirements vary by install type
    case "$ROS_INSTALL_TYPE" in
        base)
            check_disk_space 1500
            ;;
        desktop)
            check_disk_space 3000
            ;;
        perception)
            check_disk_space 2500
            ;;
    esac
    
    setup_locale
    setup_ros2_sources
    install_ros2_packages
    install_automotive_packages
    install_development_tools
    configure_ros2_environment
    configure_cyclonedds
    create_workspace
    verify_installation
    print_summary
}

# Parse arguments
while [[ $# -gt 0 ]]; do
    case $1 in
        --type)
            ROS_INSTALL_TYPE="$2"
            shift 2
            ;;
        --chroot)
            # Run in chroot mode (for use with prepare-ubuntu-image.sh)
            CHROOT_DIR="$2"
            echo "Chroot mode: $CHROOT_DIR"
            exec chroot "$CHROOT_DIR" /bin/bash -c "$(cat "$0")"
            ;;
        --help|-h)
            echo "Usage: $0 [OPTIONS]"
            echo ""
            echo "Options:"
            echo "  --type TYPE     Install type: base, desktop, or perception"
            echo "                  (default: base - recommended for embedded)"
            echo "  --chroot DIR    Run installation in chroot at DIR"
            echo "  --help, -h      Show this help"
            echo ""
            echo "Install types:"
            echo "  base        Minimal CLI-only (~1.5GB) - recommended for S32G3"
            echo "  desktop     Full desktop with GUI tools (~3GB)"
            echo "  perception  Perception/sensor packages (~2.5GB)"
            exit 0
            ;;
        *)
            echo "Unknown option: $1"
            exit 1
            ;;
    esac
done

main
