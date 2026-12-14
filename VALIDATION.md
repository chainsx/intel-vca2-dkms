# VCA2 validation record

## 2026-12-14 · 2.3.26+ubuntu24.04.15

Hardware tests used a Dell PowerEdge R730 running Ubuntu 24.04.5, one Intel VCA2 GEN 2 FAB 3 and three Xeon E3-1585L v5 nodes. The two EEPROM CRCs passed and all three nodes reported BIOS 0ACIE204. The host used translated IOMMU mappings and Secure Boot was disabled. The RAM diagnostic image used `intel_iommu=off` on the nodes.

| Kernel | Host | Node |
| --- | --- | --- |
| 6.8.0-151-generic | 18 modules built | 15 modules built |
| 6.17.0-35-generic | 18 modules built | 15 modules built |
| 7.0.0-34-generic | 18 modules built | 15 modules built |
| 7.0.0-38-generic | DKMS installed, drivers loaded | Three nodes booted with the diagnostic initramfs |

The host build produces 18 modules. The [host DKMS manifest](debian/vca2-vcass.dkms.conf) installs 17 and excludes the node agent driver `vca_csa`. The [node manifest](debian/vca2-vcass-node.dkms.conf) installs 15. The package build and the node image build are separate checks.

### Hardware results

- **PCIe and DMA.** The main link negotiated Gen3 ×16. Each node reported ×8. Earlier builds triggered an IRQ affinity warning on unload and a DMAR read fault after ring reallocation. The IRQ fix passed three DMA module load/unload cycles. On a subsequent full reload, all three previously used DMA functions reset before ring setup and all nodes booted. The final three hang flags were zero. This test covered Intel 8086:2952 functions advertising FLR.
- **Agent and networking.** The three agents returned tty1 snapshots and IP addresses. Automatic host network setup succeeded even when the device enumeration order changed. All 90 ICMP probes returned, using ten probes per payload size and node. Reapplying `vca-net` preserved the management default route.
- **BlockIO.** A temporary node image read 1 MiB from a disposable 32 MiB file-backed disk, verified its SHA-256, copied the data to offset 2 MiB and issued fsync. The host verified that the destination hash changed to match the source. The disk was detached after the test. A 32 MiB RAM disk was also attached and detached. The final run did not reproduce the earlier sync warning or incorrect close-state error. The distributed diagnostic builder omits the write test.
- **Display and serial.** Each node exposed i915 `card0` and `renderD128`. The diagnostic environment found no active framebuffer, DRM connector status entries or usable 8250 UART. See the [hardware report](VCA2_REVIEW.zh-CN.md) for the limits of this observation.

### Repeat the checks

From a clean checkout, run the following for each installed kernel header version. Separate copies keep host and node build products independent.

```bash
set -e
python3 tests/test_network.py
dpkg-buildpackage -us -uc -b
kernel=7.0.0-34-generic
work=$(mktemp -d)
for role in host node; do
    cp -a modules "$work/$role"
    make -C "/lib/modules/$kernel/build" M="$work/$role" \
        VCA_BUILD_ROLE="$role" VCA_CARD_ARCH=l1om modules
    find "$work/$role" -name '*.ko' | wc -l
done
```

After booting all three nodes with the default card 0 addresses, run on the host as root.

```bash
vcactl status
vca-net --dry-run
for cpu in 0 1 2; do
    vcactl console 0 "$cpu"
    vcactl network ip 0 "$cpu"
    for size in 56 9000 64000; do
        ping -q -c 10 -i 0.03 -M do -W 1 -s "$size" "172.31.$((cpu + 1)).1"
    done
done
grep . /sys/class/vca/vca*/device/dma_device/plx_dma_hang
```

### Remaining coverage

The tests did not cover multi-card systems, bridged links, DHCP, Secure Boot, full node distribution startup, BlockIO root boot, sustained storage load, power-loss durability, forced removal during I/O or GPU media processing. In particular, the frontend still contains a `BUG_ON` for outstanding contexts during shutdown. Quiesce storage before detaching disks or resetting nodes.

## 2026-08-08 · historical build

Linux 7.0.0-28-generic headers produced 18 host and 15 node modules in the earlier compatibility port. That run covered compilation and packaging only.
