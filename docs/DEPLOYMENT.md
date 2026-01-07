# S32G3 ROS2 Iron Deployment Guide

This guide describes how to deploy Ubuntu 22.04 with ROS2 Iron on the NXP S32G3 GoldBox 3 platform.

## Overview

The deployment follows this workflow:
1. Prepare Ubuntu 22.04 ARM64 rootfs on host machine
2. Cross-compile kernel (optional, if not using NXP pre-built)
3. Configure the system in chroot/QEMU
4. Install ROS2 Iron packages
5. Flash to S32G3 target
6. Configure hardware on target

## Prerequisites

### Host System Requirements
- Ubuntu 20.04+ or similar Linux distribution
- At least 5GB free disk space (more for kernel build)
- Internet connection for package downloads

### Required Host Packages
```bash
sudo apt-get update
sudo apt-get install -y \
    wget curl gnupg \
    qemu-user-static binfmt-support \
    gcc-aarch64-linux-gnu g++-aarch64-linux-gnu \
    make bc flex bison libssl-dev \
    device-tree-compiler u-boot-tools
```

## Step 1: Prepare Ubuntu Base Image

```bash
cd /path/to/s32g3-ros2-port

# Make scripts executable
chmod +x scripts/*.sh

# Prepare Ubuntu 22.04 ARM64 rootfs
./scripts/prepare-ubuntu-image.sh
```

This creates `target-rootfs/` with the Ubuntu base system (~600MB download, ~2GB extracted).

## Step 2: Cross-Compile Kernel (Optional)

If you need to build the kernel with custom configuration:

```bash
cd kernel-build

# Check dependencies
make check-deps

# Build kernel .deb packages
make deb

# Or build minimal (image + DTBs only)
make build-minimal

# Output in kernel-build/output/
```

**Note:** This requires ~2GB disk space. Skip if using NXP pre-built kernel packages.

## Step 3: Configure Base System in Chroot

Set up QEMU for ARM64 emulation:
```bash
# Enable binfmt for ARM64
sudo update-binfmts --enable qemu-aarch64
```

Enter chroot and configure:
```bash
# Mount required filesystems
sudo mount --bind /dev target-rootfs/dev
sudo mount --bind /proc target-rootfs/proc
sudo mount --bind /sys target-rootfs/sys
sudo mount --bind /run target-rootfs/run

# Copy scripts to rootfs
sudo cp scripts/configure-base-system.sh target-rootfs/
sudo cp scripts/install-ros2-iron.sh target-rootfs/

# Enter chroot
sudo chroot target-rootfs /bin/bash

# Inside chroot:
/configure-base-system.sh
```

## Step 4: Install ROS2 Iron

Still inside chroot:
```bash
# Install ROS2 (base installation - ~1.5GB)
/install-ros2-iron.sh --type base

# Or full desktop (~3GB)
/install-ros2-iron.sh --type desktop
```

Exit chroot and cleanup:
```bash
exit
sudo umount target-rootfs/{dev,proc,sys,run}
```

## Step 5: Install Hardware Configuration

Copy configuration files to rootfs:
```bash
# CAN configuration
sudo cp configs/can/llce-can.conf target-rootfs/etc/modprobe.d/
sudo cp configs/can/socketcan-setup.sh target-rootfs/usr/local/bin/
sudo chmod +x target-rootfs/usr/local/bin/socketcan-setup.sh

# Network configuration
sudo cp configs/network/pfe-setup.sh target-rootfs/usr/local/bin/
sudo chmod +x target-rootfs/usr/local/bin/pfe-setup.sh

# Systemd services
sudo cp configs/systemd/*.service target-rootfs/etc/systemd/system/

# Enable services
sudo chroot target-rootfs systemctl enable can-interfaces.service
sudo chroot target-rootfs systemctl enable pfe-network.service
sudo chroot target-rootfs systemctl enable ros2-setup.service
```

## Step 6: Install Kernel (if custom built)

```bash
# Copy kernel packages
sudo cp kernel-build/output/linux-*.deb target-rootfs/tmp/

# Install in chroot
sudo chroot target-rootfs dpkg -i /tmp/linux-*.deb

# Or copy kernel directly
sudo cp kernel-build/output/boot/Image target-rootfs/boot/
sudo cp kernel-build/output/boot/*.dtb target-rootfs/boot/
```

## Step 7: Create SD Card Image

### Option A: Using dd (manual)
```bash
# Create partitions on SD card (/dev/sdX)
sudo parted /dev/sdX mklabel msdos
sudo parted /dev/sdX mkpart primary fat32 1MiB 256MiB
sudo parted /dev/sdX mkpart primary ext4 256MiB 100%

# Format partitions
sudo mkfs.vfat -F 32 /dev/sdX1
sudo mkfs.ext4 /dev/sdX2

# Mount and copy
sudo mount /dev/sdX2 /mnt
sudo cp -a target-rootfs/* /mnt/
sudo umount /mnt

# Copy boot files (kernel, DTB)
sudo mount /dev/sdX1 /mnt
sudo cp target-rootfs/boot/Image /mnt/
sudo cp target-rootfs/boot/*.dtb /mnt/
sudo umount /mnt
```

### Option B: Let your team create the final image
The `target-rootfs/` directory contains all needed files. Your team can:
1. Create a proper disk image using Yocto/OE tools
2. Use NXP's image creation scripts
3. Use custom imaging process

## Step 8: Boot and Verify

1. Insert SD card into S32G3 GoldBox 3
2. Connect serial console (115200 baud, ttyLF0)
3. Power on the board
4. Login with user `ros2`, password `ros2`

Run verification:
```bash
# On target
sudo /usr/local/bin/verify-installation.sh
```

## Hardware Configuration on Target

### Configure CAN Interfaces
```bash
# Configure all CAN interfaces
sudo /usr/local/bin/socketcan-setup.sh start

# Or with custom bitrate
sudo /usr/local/bin/socketcan-setup.sh start --bitrate 1000000

# Check status
sudo /usr/local/bin/socketcan-setup.sh status
```

### Configure Network
```bash
# Configure PFE and GMAC
sudo /usr/local/bin/pfe-setup.sh start

# Check status
sudo /usr/local/bin/pfe-setup.sh status
```

### Test ROS2
```bash
# Source environment
source /etc/ros2/setup.bash

# Test basic functionality
ros2 topic list
ros2 node list

# Run demo
ros2 run demo_nodes_cpp talker &
ros2 run demo_nodes_cpp listener
```

### Test CAN with ROS2
```bash
# Create virtual CAN for testing (if no hardware)
sudo ip link add dev vcan0 type vcan
sudo ip link set vcan0 up

# Use ros2_socketcan (if installed)
ros2 run ros2_socketcan socket_can_bridge --ros-args -p interface:=can0
```

## Troubleshooting

### ROS2 not found
```bash
source /opt/ros/iron/setup.bash
# Add to ~/.bashrc for persistence
```

### CAN interfaces not available
```bash
# Check kernel modules
lsmod | grep can
lsmod | grep flexcan
lsmod | grep llce

# Load manually
sudo modprobe can
sudo modprobe flexcan
```

### Network not working
```bash
# Check interfaces
ip link show

# Check NetworkManager
sudo systemctl status NetworkManager

# Manual DHCP
sudo dhclient eth0
```

### Kernel panic / boot failure
- Verify correct DTB file for your board (s32g399a-rdb3.dtb)
- Check U-Boot environment variables
- Ensure kernel matches your hardware revision

## File Locations Summary

| Component | Location |
|-----------|----------|
| ROS2 installation | `/opt/ros/iron/` |
| ROS2 environment | `/etc/ros2/setup.bash` |
| CAN setup script | `/usr/local/bin/socketcan-setup.sh` |
| Network setup | `/usr/local/bin/pfe-setup.sh` |
| Kernel modules conf | `/etc/modprobe.d/llce-can.conf` |
| udev rules | `/etc/udev/rules.d/80-*.rules` |
| CycloneDDS config | `/etc/cyclonedds/cyclonedds.xml` |
| Boot config | `/boot/extlinux/extlinux.conf` |

## Support

For issues with:
- **NXP S32G3 BSP**: https://github.com/nxp-auto-linux
- **ROS2 Iron**: https://docs.ros.org/en/iron/
- **SocketCAN**: https://www.kernel.org/doc/Documentation/networking/can.txt
