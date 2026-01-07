#!/bin/bash
# prepare-ubuntu-image.sh - Download and prepare Ubuntu 22.04 ARM64 base for S32G3
# This script creates a rootfs overlay directory without building full images

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
ROOTFS_DIR="${PROJECT_DIR}/target-rootfs"
CACHE_DIR="${PROJECT_DIR}/.cache"

UBUNTU_VERSION="22.04"
UBUNTU_CODENAME="jammy"
UBUNTU_IMAGE_URL="https://cloud-images.ubuntu.com/jammy/current/jammy-server-cloudimg-arm64-root.tar.xz"
UBUNTU_IMAGE_CHECKSUM_URL="https://cloud-images.ubuntu.com/jammy/current/SHA256SUMS"

REQUIRED_SPACE_MB=800

check_disk_space() {
    local required_mb=$1
    local available
    available=$(df -m "$PROJECT_DIR" | tail -1 | awk '{print $4}')
    if [ "$available" -lt "$required_mb" ]; then
        echo "ERROR: Need ${required_mb}MB, only ${available}MB available"
        echo "Please free up disk space before continuing"
        exit 1
    fi
    echo "Disk space check passed: ${available}MB available (need ${required_mb}MB)"
}

check_dependencies() {
    local deps=("wget" "tar" "xz")
    local missing=()
    
    for dep in "${deps[@]}"; do
        if ! command -v "$dep" &> /dev/null; then
            missing+=("$dep")
        fi
    done
    
    if [ ${#missing[@]} -ne 0 ]; then
        echo "ERROR: Missing required tools: ${missing[*]}"
        echo "Install with: sudo apt-get install ${missing[*]}"
        exit 1
    fi
}

download_ubuntu_image() {
    mkdir -p "$CACHE_DIR"
    
    local image_file="${CACHE_DIR}/ubuntu-${UBUNTU_VERSION}-arm64-root.tar.xz"
    
    if [ -f "$image_file" ]; then
        echo "Ubuntu image already cached at $image_file"
    else
        echo "Downloading Ubuntu ${UBUNTU_VERSION} ARM64 cloud image..."
        wget -O "$image_file" "$UBUNTU_IMAGE_URL"
    fi
    
    echo "$image_file"
}

extract_rootfs() {
    local image_file=$1
    
    if [ -d "$ROOTFS_DIR" ]; then
        echo "WARNING: $ROOTFS_DIR already exists"
        read -p "Remove and recreate? [y/N] " -n 1 -r
        echo
        if [[ $REPLY =~ ^[Yy]$ ]]; then
            rm -rf "$ROOTFS_DIR"
        else
            echo "Aborting"
            exit 1
        fi
    fi
    
    echo "Extracting rootfs to $ROOTFS_DIR..."
    mkdir -p "$ROOTFS_DIR"
    
    # Extract as root if available, otherwise note that permissions may be wrong
    if [ "$(id -u)" -eq 0 ]; then
        tar -xJf "$image_file" -C "$ROOTFS_DIR"
    else
        echo "NOTE: Running as non-root. File permissions may not be preserved."
        echo "For production use, run this script with sudo."
        tar -xJf "$image_file" -C "$ROOTFS_DIR" 2>/dev/null || true
    fi
}

prepare_overlay() {
    echo "Preparing target overlay directories..."
    
    # Copy overlay files
    if [ -d "${PROJECT_DIR}/target-overlay/etc" ]; then
        cp -rv "${PROJECT_DIR}/target-overlay/etc/"* "${ROOTFS_DIR}/etc/" 2>/dev/null || true
    fi
    
    if [ -d "${PROJECT_DIR}/target-overlay/lib/firmware" ]; then
        mkdir -p "${ROOTFS_DIR}/lib/firmware"
        cp -rv "${PROJECT_DIR}/target-overlay/lib/firmware/"* "${ROOTFS_DIR}/lib/firmware/" 2>/dev/null || true
    fi
    
    # Create S32G3-specific directories
    mkdir -p "${ROOTFS_DIR}/etc/ros2"
    mkdir -p "${ROOTFS_DIR}/opt/ros/iron"
}

create_chroot_script() {
    cat > "${ROOTFS_DIR}/setup-chroot.sh" << 'CHROOT_SCRIPT'
#!/bin/bash
# Run this inside chroot to complete configuration
set -e

# Set hostname
echo "s32g3-ros2" > /etc/hostname

# Configure locale
locale-gen en_US.UTF-8
update-locale LANG=en_US.UTF-8

# Update package lists
apt-get update

# Install essential packages
apt-get install -y \
    sudo \
    systemd \
    network-manager \
    openssh-server \
    vim \
    wget \
    curl \
    gnupg \
    lsb-release \
    software-properties-common \
    can-utils \
    iproute2 \
    net-tools \
    i2c-tools \
    usbutils \
    pciutils

echo "Base system configured. Now run install-ros2-iron.sh"
CHROOT_SCRIPT
    chmod +x "${ROOTFS_DIR}/setup-chroot.sh"
}

print_summary() {
    echo ""
    echo "========================================"
    echo "Ubuntu ${UBUNTU_VERSION} ARM64 rootfs prepared"
    echo "========================================"
    echo ""
    echo "Rootfs location: $ROOTFS_DIR"
    echo ""
    echo "Next steps:"
    echo "1. Set up QEMU for ARM64 emulation (if on x86_64 host):"
    echo "   sudo apt-get install qemu-user-static"
    echo ""
    echo "2. Enter chroot:"
    echo "   sudo chroot $ROOTFS_DIR /bin/bash"
    echo ""
    echo "3. Run setup script inside chroot:"
    echo "   /setup-chroot.sh"
    echo ""
    echo "4. Then run the ROS2 installation script:"
    echo "   ${SCRIPT_DIR}/install-ros2-iron.sh --chroot $ROOTFS_DIR"
    echo ""
    echo "Disk usage:"
    du -sh "$ROOTFS_DIR"
}

main() {
    echo "S32G3 Ubuntu 22.04 ARM64 Image Preparation"
    echo "==========================================="
    echo ""
    
    check_dependencies
    check_disk_space $REQUIRED_SPACE_MB
    
    local image_file
    image_file=$(download_ubuntu_image)
    
    extract_rootfs "$image_file"
    prepare_overlay
    create_chroot_script
    print_summary
}

# Parse arguments
SKIP_DOWNLOAD=false
while [[ $# -gt 0 ]]; do
    case $1 in
        --skip-download)
            SKIP_DOWNLOAD=true
            shift
            ;;
        --help|-h)
            echo "Usage: $0 [OPTIONS]"
            echo ""
            echo "Options:"
            echo "  --skip-download    Skip downloading if image is cached"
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
