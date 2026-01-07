# S32G3 ROS2 Port

ROS2 Iron Irwini on Ubuntu 22.04 LTS for NXP S32G3 GoldBox 3 platform.

## Overview

This project provides scripts and configurations to deploy ROS2 Iron on the NXP S32G3 automotive platform, using Ubuntu 22.04 ARM64 instead of a custom Yocto build.

### Key Features

- **ROS2 Iron** with CycloneDDS for automotive-grade DDS communication
- **18 CAN interfaces** (2 FlexCAN + 16 LLCE CAN with CAN-FD support)
- **PFE network acceleration** (3x up to 2.5Gbps interfaces)
- **SJA1110 Ethernet switch** support (10-port TSN-capable switch)
- **PREEMPT_RT kernel** for real-time performance

## Hardware

- **Platform**: NXP S32G399A (S32G3 family)
- **Board**: S32G-VNP-RDB3 (GoldBox 3) or compatible
- **CPU**: 8x ARM Cortex-A53 (2 clusters)
- **Target OS**: Ubuntu 22.04 LTS ARM64

## Quick Start

```bash
# 1. Prepare Ubuntu rootfs
./scripts/prepare-ubuntu-image.sh

# 2. Configure in chroot (with QEMU)
sudo chroot target-rootfs /configure-base-system.sh

# 3. Install ROS2
sudo chroot target-rootfs /install-ros2-iron.sh --type base

# 4. Flash to SD card and boot on S32G3

# 5. Verify on target
sudo /usr/local/bin/verify-installation.sh
```

## Project Structure

```
s32g3-ros2-port/
├── scripts/                    # Main deployment scripts
│   ├── prepare-ubuntu-image.sh # Download Ubuntu 22.04 ARM64
│   ├── configure-base-system.sh# Configure for S32G3
│   ├── install-ros2-iron.sh    # Install ROS2 packages
│   └── verify-installation.sh  # Validate installation
├── kernel-build/               # Kernel cross-compilation
│   ├── Makefile               # Build kernel .deb packages
│   └── cross-compile.env      # Environment setup
├── configs/
│   ├── can/                   # CAN interface configuration
│   ├── network/               # PFE/Ethernet configuration
│   └── systemd/               # Boot-time services
├── linux/                     # NXP S32G Linux BSP (kernel source)
├── docs/
│   └── DEPLOYMENT.md          # Full deployment guide
└── README.md
```

## Documentation

See [docs/DEPLOYMENT.md](docs/DEPLOYMENT.md) for complete deployment instructions.

## Hardware Support

| Component | Driver | Interfaces |
|-----------|--------|------------|
| FlexCAN | flexcan | can0, can1 |
| LLCE CAN | llce_can | llce_can0-15 |
| GMAC | dwmac-s32cc | eth0 |
| PFE | pfeng | pfe0, pfe1, pfe2 |
| SJA1110 | sja1105 (DSA) | swp1-swp10 |

## Requirements

- Host: Ubuntu 20.04+ with ARM64 cross-compiler
- Target: NXP S32G3 board with SD card
- Disk space: ~5GB on host (more for kernel build)

## License

Scripts and configurations are provided under MIT license.
NXP BSP components are subject to NXP licensing terms.
ROS2 is licensed under Apache 2.0.

## Contributing

1. Fork this repository
2. Create a feature branch
3. Test on S32G3 hardware
4. Submit a pull request
1. Verifying on Real Hardware

## To validate the port on actual S32G3 hardware, your team should:

## Pre-flash checklist:
   1. Build the complete image (your team handles this)
   2. Prepare SD card with Ubuntu rootfs + NXP kernel
   3. Ensure LLCE firmware (llce_fw.bin) and PFE firmware (s32g_pfe_class.fw, s32g_pfe_util.fw)
       are in /lib/firmware/

## On-target verification steps:
bash
# 1. Boot and login (user: ros2, password: ros2)

# 2. Run the verification script
sudo /usr/local/bin/verify-installation.sh

# 3. Test ROS2
source /etc/ros2/setup.bash
ros2 topic list
ros2 run demo_nodes_cpp talker &
ros2 run demo_nodes_cpp listener

# 4. Test CAN interfaces
sudo socketcan-setup.sh start
candump can0 &
cansend can0 123#DEADBEEF

# 5. Test network
ping -c 3 8.8.8.8
ros2 multicast receive  # Test DDS multicast
