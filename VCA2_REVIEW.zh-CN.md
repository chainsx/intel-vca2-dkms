# Intel VCA2 驱动复核与硬件实测

2026-12-14，基线为 edb3e51，测试机为 Dell PowerEdge R730，Ubuntu 24.04.5，宿主和诊断节点均为 7.0.0-38-generic。测试使用一张卡，所有卡号和节点号从 0 开始。以下 PCI 地址仅对应这台宿主。

## 硬件拓扑

| 功能 | PCI 地址 | 实测标识 |
| --- | --- | --- |
| 主交换芯片 | 82:00.0 | PEX 8749，8 GT/s ×16 |
| 第二级交换芯片 | 87:00.0 | PEX 8717 |
| 节点 0、1、2 非透明桥端点 | 84:00.0、86:00.0、89:00.0 | 8086:2954、2955、2956，子系统 8086:1004，各 ×8 |
| 三个 DMA 功能 | 82:00.2、82:00.4、87:00.1 | 8086:2952，三者均报告支持 FLR |
| 每个节点内部的 GPU | 各自的 00:02.0 | 8086:193a，i915，card0 和 renderD128 |

驱动识别为 MonteVista，vcactl 报告 GEN 2 FAB 3、EEPROM 2.11。三端 EEPROM CRC 校验通过，BIOS 均为 0ACIE204，日期为 2018-10-25。节点 0 的 GPU aperture 为 256 MiB，SGX 关闭。三节点各自报告 E3-1585L v5 和约 3.72 GiB 的 Linux MemTotal。MemTotal 已扣除保留区，不能直接用于判断 DIMM 标称容量或 ECC 状态。

[Intel 硬件指南，修订版 1.7](https://cdrdv2-public.intel.com/840789/VCA2_HW_User_Guide.pdf) 的表 1、处理器规格和 PCIe 检查章节列出了 P580、双通道 DDR4、独立 BIOS SPI Flash 和链路规格。三个节点各自启动一个操作系统，共享宿主上行带宽。宿主看到的 Matrox VGA 属于服务器。PLX 的 4 GiB 映射窗口由 A-LUT 分段映射远端内存，不能把整个窗口当成 GPU 帧缓冲。

## 控制台和图形

- 原有 FAT 镜像的 grub.cfg 含 console=ttyS0,115200n8。实测节点 0 的 /proc/tty/driver/serial 中 0–31 都为 uart:unknown，传统 COM 端口地址只代表驱动预留槽位。三个节点加载 8250_dw 后也没有检测到可用的 8250 UART。宿主侧没有枚举出卡上的串口或 USB 转串口。硬件指南公开了电源引脚，未找到调试串口引脚定义。板上是否存在未引出的调试焊盘仍需 PCB 走线和电气测量确认。
- 源码中 USE_VCONSOLE 和 virtio_console_fd 只有构建标志和占位字段。当前 vcactld 实际添加的是 VIRTIO_ID_NET。新增的 console 命令通过 CSM、PLX doorbell、CSA 和节点代理取回 tty1 文本，无需节点 IP、SSH 或图形桌面。主机和节点都要更新，旧节点不会响应新增命令。仅对可信宿主开放，vcausers 成员可以读取屏幕内容。
- vca-console 从 /dev/vcsa1 读取几何尺寸，再从 /dev/vcs1 读取字符。每次保留最后约 4000 字节以内的完整行，非 ASCII 字符替换成问号。适合文本登录提示、启动后故障和状态查看。不支持键盘输入、历史回滚、BIOS、GRUB 或代理启动前的故障。若要提前捕获 Linux 日志，可以把代理提前至 initramfs，在 CSA 握手后提供内核日志快照。更早的固件阶段需要另一条可验证的传输通道。
- 实测 i915 能创建设备，但 /proc/fb 为空，/sys/class/drm 下没有带 status 的输出连接器。renderD128 可供节点程序尝试硬件渲染和视频处理，尚未测 VA-API 编解码。查看图形桌面可在完整节点系统中创建虚拟桌面，通过 VCA 私网和 SSH 转发访问 VNC 或 RDP。此方案不能捕获固件画面。未发现可直接读取节点图形输出的宿主 PCI 功能。

## 构建和安装

在 Ubuntu 24.04 x86-64 宿主上，从仓库根目录执行以下命令。四个包都会生成在仓库上一级目录。宿主只安装下面三个包，节点系统单独使用 [节点 DKMS 包](NODE_DKMS.md)。两端的模块同名，不能在同一个系统中安装两种角色。

```bash
sudo apt update
sudo apt install build-essential debhelper fakeroot dkms cmake pkg-config python3 \
  rsync bash-completion "linux-headers-$(uname -r)" \
  libboost-filesystem-dev libboost-thread-dev libboost-system-dev \
  libboost-date-time-dev libboost-chrono-dev libboost-atomic-dev
python3 tests/test_network.py
./build_debs.sh
version=$(dpkg-parsechangelog -SVersion)
sudo apt install "../vca2-vcass-modules-dkms_${version}_all.deb" \
  "../daemon-vca_${version}_amd64.deb" "../vca2-host_${version}_all.deb"
dkms status -m vca2-vcass
modinfo -n plx87xx
```

首次手动测试前，检查 /etc/vca_config.d/vca_config.xml。仓库默认 auto-boot 为 1，镜像路径为空。本次测试将 auto-boot 设为 0，手动选择节点和镜像。若需从头制作诊断镜像，按下文的内存诊断环境步骤操作。

升级前先备份配置并安排停机窗口。先停止业务并正常关闭节点，再停止 vcactl.service。服务停止脚本会请求节点关机。安装新包不会替换已加载的内核模块，需在维护窗口重启宿主或有序卸载和加载模块。保留其他内核仍在使用的 DKMS 版本。

## 日常操作

在宿主执行以下命令。正常情况下网卡出现时自动配置，手动命令可预览或重放配置。

```bash
sudo vcactl status
sudo vcactl info hw
sudo vca-net --dry-run
sudo vca-net 0 1
sudo vcactl network ip 0 1
sudo vcactl console 0 1
sudo watch -n 2 vcactl console 0 1
```

不带参数的 vca-net 处理当前所有 VCA 网卡。它按驱动和 MAC 识别端点，只读 /etc/vca_config.d/vca_config.xml。默认节点地址为 172.31.1.1、172.31.2.1 和 172.31.3.1，各自宿主端是同一 /24 的 .254。直连开启对应接口的 proxy_arp，不设置宿主默认路由、NAT 或全局转发。更改子网后旧地址不会被自动删除。桥接模式要求网桥已存在，DHCP 节点另需 dhclient。桥接、DHCP 和多卡未做实机验证。

## 重建内存诊断环境

在匹配的 Ubuntu 宿主，使用可信的原版 VCA FAT 镜像提供 EFI 加载器。需要当前内核头文件、编译工具、busybox-static、cpio、mtools、dosfstools、zstd、iproute2、bash 和 i915 模块。构建脚本拒绝覆盖已有镜像。构建时不需要安装节点包。

```bash
mcopy -i ../blkio.img ::EFI/BOOT/BOOTX64.EFI ./BOOTX64.EFI
sudo mkdir -p /var/lib/vca
sudo tools/diagnostic/build ./BOOTX64.EFI /var/lib/vca/diagnostic.img
```

在已安装宿主包且目标节点空闲时，等待 bios_up 或 bios_ready 再启动。加载 PLX 后板卡可能需要约一分钟进入 BIOS，期间可短暂显示 power_off。不要对运行中的节点重复按电源键。

```bash
sudo vca2-load-modules
sudo systemctl start vcactl
sudo vcactl wait-BIOS 0 0
sudo vcactl boot 0 0 /var/lib/vca/diagnostic.img
sudo vcactl console 0 0
```

诊断镜像在 RAM 中运行，无持久根文件系统，无 SSH 服务。它执行可信宿主提供的网络和系统配置，加载 i915 和 8250_dw，每五秒将探测结果写到 tty1。诊断节点内核参数包含 intel_iommu=off，宿主保持 IOMMU 翻译模式。启动前检查 XML 中是否有自动挂载的块设备和自定义脚本。此镜像用于硬件检查，不能代替业务系统。

## 常见故障定位

| 现象 | 优先检查 |
| --- | --- |
| 没有 /sys/class/vca/vca00 | 检查 lspci -nn、dkms status 和内核日志，确认宿主加载 vca_csm，检查 Secure Boot 对模块签名的要求 |
| 只有 bios_up | 确认镜像路径、EFI 加载器、GRUB、内核和 initramfs 是否配套，检查 /var/log/vca/vcactl.log |
| os_ready 但没有 IP | 检查 vcactl.service、/dev/vop_virtio00、/var/log/vca/vcactld.log 和 vca-net --dry-run。节点侧检查 vca-node-net@ 实例的日志 |
| console 超时或空白 | 验证双方版本、节点代理、/dev/vcs1 和 /dev/vcsa1。代理启动前无法读取快照 |
| dma_hang 或 DMAR 故障 | 暂停新 I/O，保存内核日志和各节点的 plx_dma_hang 值。先确认存储已静止，再考虑重载驱动 |

## 驱动和控制程序复核

| 优先级 | 代码路径和问题 | 本次处理 |
| --- | --- | --- |
| 高 | plx87xx/plx_hw.c 对 32 位 DMA 长度使用 readq，get_order 的实参使用页数，映射失败仍会发布地址 | 改为 32 位读取、限制单页长度、按字节计算分配阶数，映射成功后再替换，释放时清空记录。CSM 读配置与写配置使用同一把锁 |
| 高 | plx87xx_dma 首次卸载时触发 __free_irq 告警。再次装载后 82:00.2 从旧描述符地址 0xffff0000 读取，宿主 DMAR 拒绝访问，节点 0 报 dma_hang | 释放前清理 IRQ 亲和提示，按照实际 NUMA 节点选 CPU。对报告 FLR 能力且保留上一次描述符地址的 Intel DMA 功能，在申请新通道时调用 PCI 功能复位。三路旧地址清零后均恢复。其他型号及不同 PCI 复位策略未覆盖 |
| 高 | BlockIO 的纯同步请求没有数据回调，旧代码可能永远不回 ACK。DMA 完成时后台文件写操作可能还在排队。响应环满时持自旋锁休眠 | 声明写缓存，传递 flush，等待后台写入队列排空，纯同步请求独立应答。响应环等待前释放锁，短读写返回错误，关闭时核对对应 ACK。节点先停止工作线程并处理完成队列，再释放磁盘和标签 |
| 中 | VOP 主机 MAC 第 4 个字节漏写，网卡 MTU 上限与旧驱动期望不一致 | 修正 MAC 下标，声明 MTU 范围，默认两端使用 65521 |
| 中 | 原宿主脚本多次解析 vcactl 输出，Ubuntu ipcalc 格式不符，网桥检查有拼写错误。节点包缺少配置触发器，NetworkManager 在 VCA 链路上启动 DHCP | 直接读取 XML，使用 iproute2 和 udev 触发的 systemd 服务。节点按驱动发现接口，等待 net_config。保留原宿主脚本入口 |
| 中 | Bash 将多行回复拆为多次写入，早期 console 仅返回最后一行。守护程序晚启动时可能错过 VOP 事件 | 利用 dd 缓冲单页应答，vcactl 直接写 sysfs。守护程序增加 os_ready 的首次建网检查，修正未知状态未初始化、C/C++ 配置声明和启动锁检查 |
| 中 | DKMS 的 CLEAN 指向不存在的 make 目标。节点服务依赖 default.target，且缺少角色冲突声明 | 增加 clean 目标、明确构建角色和版本，节点代理前台运行，两端 DKMS 包互斥 |

上述修复以正常启动、正常关闭和可复现故障为重点。未完成的验证包括节点完整发行版中 systemd 与 initramfs 的启动顺序、BlockIO 根盘启动、持久盘掉电一致性、压力和故障注入。旧代码仍有异常路径使用 BUG_ON，例如 vcablk_disk_stop 在存在未清理请求时的处理。不要在有未完成 I/O 时强制拆盘、热卸模块或复位节点。当前没有测试固件更新和恢复流程。

## 实测方法与结果

1. Linux 6.8.0-151、6.17.0-35、7.0.0-34 均分别构建 host 和 node，产物为 18 和 15 个模块。宿主 DKMS 实际安装 17 个模块，排除 vca_csa。7.0.0-38 在服务器上完成宿主 DKMS 安装、节点模块构建和三节点启动。
2. 在旧代码上重现 IRQ 告警、DMA 旧地址故障、BlockIO 同步告警和关闭误报。修复后重复加载 DMA 驱动，重建 PLX 链路并重新启动三个节点。未重启服务器，因此内核历史中仍有旧版本的告警。
3. 三节点分别执行 vcactl console 和 vcactl network ip。对每个节点使用 ping -M do，分别测试 56、9000、64000 字节 ICMP 负载，各发 10 次。测试使用独立 VCA 私网，管理默认路由在 eno1。
4. 在节点 2 临时诊断环境中，用 32 MiB 随机文件作为 vcablk3 后端。节点核对前 1 MiB 的哈希值后将这段数据写至偏移 2 MiB，并执行 fsync。宿主回读得到相同的 SHA-256，写入前该位置的摘要不同。复测关闭文件盘，再打开和关闭 32 MiB RAM 盘。普通诊断镜像中没有自动写盘脚本。
5. 在源码根目录运行 python3 tests/test_network.py，覆盖默认 XML 的 24 份节点配置、网卡识别、离链路路由、网桥和非法配置。构建命令为 dpkg-buildpackage -us -uc -b。

参考资料包括 [Intel 硬件指南发布页](https://www.intel.com/content/www/us/en/support/articles/000024201/server-products/server-accessories.html)、[Intel 软件指南的架构图](https://www.intel.com/content/dam/support/us/en/documents/software/software-applications/VCA_SoftwareUserGuide.pdf#page=12) 和 [Linux 7.0 PCI 功能复位代码](https://github.com/torvalds/linux/blob/v7.0/drivers/pci/pci.c)。本机型号、版本、网络、串口和显示结论来自实际探测。
