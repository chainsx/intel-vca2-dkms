# Intel VCA2 DKMS for Ubuntu 24.04

This repository packages Intel Visual Compute Accelerator 2 software 2.3.26 for x86-64 Ubuntu hosts and Linux nodes. The host controls three independent computers on each PCIe card. Each node runs its own kernel and needs a compatible boot image.

[中文硬件实测与操作指南](VCA2_REVIEW.zh-CN.md) · [Node installation](NODE_DKMS.md) · [Hardware and build results](VALIDATION.md)

**Version 2.3.26+ubuntu24.04.15** booted all three nodes on a VCA2 FAB 3 with Linux 7.0.0-38-generic. The host and node modules also built against 6.8.0-151, 6.17.0-35 and 7.0.0-34. Other kernel releases, full distribution boot from BlockIO and production storage workloads still need testing.

## Choose the installation target

| Install on | Packages | Role |
| --- | --- | --- |
| PCIe host | `vca2-vcass-modules-dkms`, `daemon-vca`, `vca2-host` | PLX and CSM drivers, `vcactl`, `vcactld`, networking and a metapackage |
| Node OS only | `vca2-vcass-node-modules-dkms` | PLX and CSA drivers, node agent, network configuration and initramfs hook |

Install only one driver role per OS. The modules share names and both CSM and CSA claim `/sys/class/vca`. The RAM diagnostic image below builds its own node modules, so you can test the card with just the host packages installed.

## Build the packages

Run these commands from the repository root. The build places all four packages in the parent directory.

```bash
sudo apt update
sudo apt install build-essential debhelper fakeroot dkms cmake pkg-config python3 \
  rsync bash-completion "linux-headers-$(uname -r)" \
  libboost-filesystem-dev libboost-thread-dev libboost-system-dev \
  libboost-date-time-dev libboost-chrono-dev libboost-atomic-dev
python3 tests/test_network.py
./build_debs.sh
```

## Install or upgrade the host

For an upgrade, back up `/etc/vca_config.d` and check `dkms status -m vca2-vcass`. Schedule downtime, stop workloads and cleanly shut down all nodes before stopping `vcactl.service`. Its stop script requests node shutdown. Avoid unloading modules during I/O. If an earlier DKMS version remains registered, remove that specific version only after confirming that no installed kernel still needs it.

```bash
version=$(dpkg-parsechangelog -SVersion)
sudo apt install "linux-headers-$(uname -r)" \
  "../vca2-vcass-modules-dkms_${version}_all.deb" \
  "../daemon-vca_${version}_amd64.deb" \
  "../vca2-host_${version}_all.deb"
dkms status -m vca2-vcass
modinfo -n plx87xx
```

Installing a new DKMS package leaves already loaded modules in memory. On an upgrade, plan a host reboot or a controlled reload before testing. With Secure Boot enabled, confirm that the kernel trusts the signing key used by DKMS.

The package enables `vcactl.service`. The supplied [XML](apps/vca_config.d/vca_config.xml) sets `auto-boot` to 1 and leaves image paths empty. For manual testing, set `<auto-boot>0</auto-boot>` in `/etc/vca_config.d/vca_config.xml` before starting the service. Inspect any existing boot paths, scripts and enabled block devices. Only trusted administrators should control the XML and membership of `vcausers`. Nodes execute configuration supplied by the host.

```bash
lspci -nn | grep -Ei '10b5:87(49|17)|8086:295[2456]'
sudo vca2-load-modules
sudo systemctl start vcactl
sudo vcactl info hw
sudo vcactl status
```

Allow about a minute for power sequencing and BIOS startup. A freshly initialized card can briefly report `power_off` or `bios_down`. Look for `bios_up` or `bios_ready` before issuing a boot command. Card and CPU numbers start at zero.

## Boot one node in RAM

Use a trusted VCA-compatible FAT image such as `../blkio.img` as the source for the EFI loader. The loader and images are supplied separately. The [builder](tools/diagnostic/build) uses the running host kernel, matching headers, static BusyBox, Bash, iproute2, i915 and 8250_dw. It requires a new output path. The diagnostic kernel disables the node IOMMU. The host IOMMU stayed enabled during validation.

```bash
sudo apt install busybox-static cpio dosfstools mtools zstd iproute2 kmod
mcopy -i ../blkio.img ::EFI/BOOT/BOOTX64.EFI ./BOOTX64.EFI
sudo mkdir -p /var/lib/vca
sudo tools/diagnostic/build ./BOOTX64.EFI /var/lib/vca/diagnostic.img
sudo vcactl wait-BIOS 0 0
sudo vcactl boot 0 0 /var/lib/vca/diagnostic.img
sudo vcactl status
```

The image runs entirely in RAM and displays hardware, network and uptime information on Linux tty1 every five seconds. It has no persistent root filesystem or SSH server. Once the node agent starts, check the text display and network separately.

```bash
sudo vcactl console 0 0
sudo vcactl network ip 0 0
ping -c 3 172.31.1.1
```

Use `sudo watch -n 2 vcactl console 0 0` for periodic snapshots. The command uses the PCIe CSA channel and works without IP connectivity. It reads the last complete lines that fit in about 4 KiB of ASCII text. Both ends need the new protocol, and the node must have a running agent and readable `/dev/vcs1` and `/dev/vcsa1`. Keyboard input, graphics, firmware and early boot output are outside its scope.

## Networking

The udev rules mark VCA interfaces unmanaged by NetworkManager and ask systemd to configure them. Interface names can change with boot order. The host helper identifies each link by its driver and MAC, then reads the matching card and CPU in the XML.

| Card 0 CPU | Default host address | Default node address |
| --- | --- | --- |
| 0 | 172.31.1.254/24 | 172.31.1.1/24 |
| 1 | 172.31.2.254/24 | 172.31.2.1/24 |
| 2 | 172.31.3.254/24 | 172.31.3.1/24 |

```bash
sudo vca-net --dry-run
sudo vca-net 0 1
sudo vca-net
```

The last command reapplies host configuration to all detected VCA links. It does not resend the node boot script or remove old addresses. Direct links use MTU 65521 and per-interface proxy ARP. The helper leaves the host default route, global forwarding and NAT unchanged. Check for subnet overlap before use. For bridging, create the Linux bridge first and set `bridge-interface` in the XML. The helper attaches the link and respects the bridge MTU. Bridge and DHCP modes still require hardware verification.

## Troubleshooting

| Symptom | First checks |
| --- | --- |
| No `/sys/class/vca/vca00` | Check PCI enumeration, `dkms status`, `modinfo -n plx87xx` and `sudo journalctl -k -b`. Confirm the host did not load `vca_csa`. |
| BIOS ready but no OS | Check the EFI loader, GRUB paths and kernel/initramfs pair. Check `/var/log/vca/vcactl.log`. |
| `os_ready` without networking | Check `systemctl status vcactl`, `/var/log/vca/vcactld.log`, `sudo vca-net --dry-run` and `journalctl -b -u 'vca-net@*'`. |
| Console times out | Check the agent and CSA state using the [node guide](NODE_DKMS.md). An older agent may ignore the console request. |
| `dma_hang` or DMAR errors | Stop new I/O. Record `sudo journalctl -k -b` and `grep . /sys/class/vca/vca*/device/dma_device/plx_dma_hang`. See the [validation notes](VALIDATION.md) before reloading drivers. |

## License

GPL-2.0. See [COPYING for the drivers](modules/COPYING), [COPYING for the applications](apps/COPYING) and [Debian copyright](debian/copyright).
