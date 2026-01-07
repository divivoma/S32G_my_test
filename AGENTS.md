##Project Overview

This project sets up ROS2 Iron Irwini on Ubuntu 22.04 LTS running on the NXP S32G3 GoldBox 3 platform. Instead of building a custom Yocto/OpenEmbedded distribution, we'll use a standard Ubuntu 22.04 ARM64 base system and install ROS2 via binary packages or source compilation. This approach leverages existing Ubuntu packages and reduces custom layer development.

CRITICAL CONSTRAINT: DO NOT BUILD FULL IMAGES LOCALLY - The host system has only 30GB free space. Focus on creating installation scripts, configuration files, and cross-compilation setups only.
Strategy: Ubuntu 22.04 + ROS2 Iron on S32G3

    -Base System: Use Ubuntu 22.04 ARM64 server/base image instead of custom Yocto build
    -Installation Method: Use ROS2 binary packages (when available) or cross-compile from source
    -Kernel: Use NXP's pre-built kernel or build minimal kernel packages only
    -Hardware Support: Focus on device tree configurations and kernel modules for GoldBox 3 hardware
    
S32G NXP linux auto BSP is available at following link:  https://github.com/nxp-auto-linux

##Required Changes from Yocto Approach:
##1. Base Image Preparation

Instead of Yocto recipes, create:

    -scripts/prepare-ubuntu-image.sh - Script to download/extract Ubuntu 22.04 ARM64 base

    -scripts/configure-base-system.sh - Script to configure base Ubuntu for S32G3

    -scripts/install-ros2-iron.sh - ROS2 installation script for target

##2. Kernel Handling

    -Use NXP's kernel source but build only .deb packages, not full images

    -Create kernel-build/ directory with minimal configuration

    -Cross-compile kernel modules for GoldBox 3 hardware

##3. Hardware Enablement

Focus on these GoldBox 3 components:

    -Ethernet: SJA1110 driver installation and configuration
    -CAN/CAN FD: SocketCAN setup for 18 CAN interfaces
    -Real-time: PREEMPT_RT kernel patches if needed
    -Accelerators: PFE (Packet Forwarding Engine) configuration
