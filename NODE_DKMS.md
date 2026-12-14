# VCA2 node-side DKMS package

`vca2-vcass-node-modules-dkms` is for the Linux system running inside a VCA2
node. It is not for the Ubuntu host with the PCIe card.

## What it installs

- a separate DKMS source tree: `/usr/src/vca2-vcass-node-<version>`;
- card-side PLX, VOP, CSA, VCA virtio, and BlockIO modules;
- `/usr/sbin/vca_agent.sh` and `vca_agent.service`;
- node-specific modprobe/modules-load configuration;
- an initramfs-tools hook that includes the early VCA transport and BlockIO
  modules.

The DKMS build is explicitly card-side:

```bash
make VCA_BUILD_ROLE=node VCA_CARD_ARCH=l1om \
  KERNEL_VERSION="${kernelver}" \
  KERNEL_SRC="/lib/modules/${kernelver}/build" \
  KERNWARNFLAGS= modules
```

## Installing into a booted node

Install the matching kernel headers first, then the package:

```bash
sudo apt install dkms build-essential initramfs-tools \
  "linux-headers-$(uname -r)"
sudo apt install ./vca2-vcass-node-modules-dkms_2.3.26+ubuntu24.04.15_all.deb
sudo dkms autoinstall -k "$(uname -r)"
sudo depmod -a "$(uname -r)"
sudo update-initramfs -u -k "$(uname -r)"
```

## Image build requirement

A node package alone does not make an arbitrary Ubuntu rootfs bootable on a
VCA2 node. The node image must also have a compatible EFI/GRUB configuration,
a kernel, a matching root device configuration, and the generated initramfs.
For a BlockIO-root image, build the DKMS modules and initramfs *inside the node
root filesystem* before the image is finalized. Ensure `vcablkfe`, `vop`,
`vca_csa`, VCA virtio modules, `plx87xx_dma`, and `plx87xx` are present in the
initramfs.

Do not install this package into the PCIe host: it installs `vca_csa`, whereas
the host uses `vca_csm` and the two drivers compete for the VCA sysfs class.

## Verify the target kernel and initramfs

In a chroot, `uname -r` reports the build host kernel. Select the release actually present under the node's `/lib/modules` and install its headers. The package post-install script invokes DKMS for the running kernel, so check the target explicitly before finalizing the image. Run these commands inside the node root filesystem, replacing the example release.

```bash
kernel=7.0.0-38-generic
test -d "/lib/modules/$kernel/build"
sudo dkms autoinstall -k "$kernel"
dkms status -m vca2-vcass-node -k "$kernel"
sudo depmod -a "$kernel"
sudo update-initramfs -u -k "$kernel"
lsinitramfs "/boot/initrd.img-$kernel" | grep -E '/(plx87xx(_dma)?|vop|vcablkfe|vca_csa|vca_virtio_net)\.ko'
```

Use `update-initramfs -c` when the target has no existing initrd. The hook attempts to include the transport modules. Inspect the output even when the package install finished successfully. For a RAM-only test without a node root filesystem, use the [diagnostic image instructions](README.md#boot-one-node-in-ram).

## Check a running node

The foreground agent handles host requests over CSA. The udev rule starts a separate network service when the VCA virtio interface appears. The network helper waits up to 60 seconds for the host's configuration script. Only use a trusted host, since the node executes that script as root.

```bash
systemctl status vca_agent.service
journalctl -b -u vca_agent.service -u 'vca-node-net@*'
cat /sys/class/vca/vca/state
ip -br addr
ls -l /dev/vcs1 /dev/vcsa1
sudo /usr/sbin/vca-console
```

On a full systemd installation, start the agent with `sudo systemctl enable --now vca_agent.service` if it is inactive. The RAM diagnostic image starts the agent directly and does not run systemd.

### Network and console prerequisites

- The network helper discovers interfaces bound to `vca_virtio_net`. The new host script accepts the discovered name through `VCA_IFACE`. Legacy host scripts expect `eth0`. Update the host first when using predictable interface names.
- Static addresses use iproute2. The DHCP path also requires `dhclient`. Temperature reporting uses `lm-sensors`.
- The node agent reads Linux virtual terminal 1 using `vca-console`. The host command is `sudo vcactl console 0 0` for the first node. Use the same software revision on both ends. A running graphical session may leave tty1 empty.
- If the node reports `os_ready` but no interface appears, check the host daemon and the matching `/dev/vop_virtio00` device. The console can still help when the link has no IP address.
