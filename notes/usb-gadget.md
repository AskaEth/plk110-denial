# USB gadget 预设（可用但默认不自动启动）

最后更新：2026-12-25

适用范围：OnePlus 15（PLK110 / infiniti，Kaanapali / SM8850），Denial Mobile + Linux Perpetua。

基线：

- 内核/DTS：`linux-perpetua/`，`55c180ba5`（本地 `plk110` 分支，含 `0017a`/`0018`/`0020`/`0022`）；USB gadget 相关为 `patches/0007-usb-gadget-acm-serial-console.patch` 与 `patches/0008-usb-gadget-f_ecm-defer-ecm-allocation.patch`。
- 配置：`build-infiniti/.config`（daily）与 `build-infiniti-debug/.config`（debug）。
- Phonewave：`phonewave/`，生成补丁的基准为 `origin/main` `c06e7ea5405cdc186bf553bb2e80a422e4197843`；同时验证可干净应用到本地 `main` `eb8a16e45bdb31b9ed2b04bc607d8cf63891a3ee`（两者只差 `devices/infiniti/boot/build-boot.sh` 一行）。
- 验证方式：临时副本离线验证（`git apply --check`、`git am`、`sh -n`、fake-root 测试、`systemd-analyze verify`）；本环境无 PLK110 真机，**真机枚举与读写尚未验证**。

## 1. 结论摘要

- 新增 `patches/0025-phonewave-usb-gadget-presets.patch`，在 `phonewave-system`（`image/rootfs`）中加入：
  - `/usr/lib/phonewave-system/usb-gadget`：configfs USB gadget 管理器，支持 `list`、`status`、`start [PRESET]`、`stop`。
  - `/usr/lib/phonewave-system/usb-gadget.d/` 四个预设：`default`（ACM + ECM）、`serial`（仅 ACM）、`rndis`（ACM + RNDIS）、`storage`（ACM + ECM + mass storage，需要显式配置后备文件）。
  - `/usr/lib/systemd/system/usb-gadget.service`：按 `/etc/phonewave-system/usb-gadget.conf` 的 `PRESET` 启动/停止一个组合。
  - `/etc/phonewave-system/usb-gadget.conf`：管理员配置（`PRESET`、`STORAGE_FILE`、`STORAGE_RO`、可选 `ACM_CONSOLE` 等），包内 `backup=` 会自动收录。
  - `/usr/lib/systemd/system-preset/50-phonewave.preset` 增加 `disable usb-gadget.service`：**daily 与 debug 都不自动启动**。
  - `image/tests/phonewave-usb-gadget`：fake root 下的离线测试。
  - `image/README.md` 的 USB 小节补充预设说明。
- 默认安全集选为 **CDC ACM serial + CDC ECM network**（`default` 预设），与共享 `init_boot` 已建立的 `phone` gadget 完全一致；`start default` 检测到现有 gadget 的函数与绑定已匹配时直接报告 “already active”，不重枚举、不打断 USB/SSH。
- `mass_storage` 不放进默认集，只在 `storage` 预设中并且必须设置 `STORAGE_FILE`（绝对路径的普通文件或块设备）；默认只读（`STORAGE_RO=1`），避免宿主误写/误格手机数据。
- 早期用户空间的 ACM + ECM gadget、`phonewave-tail`、`devices/infiniti/boot/tail/phone.conf` 与 USB runtime PM 配置均未改动；debug 变体的内核 ACM console + ECM 行为保持不变。
- 未改内核；在核对内核代码时发现 `0007` 的 `CONFIG_USB_F_ACM_CONSOLE` 可能与 `u_serial.c` 的既有行为重复（见 §2.3），已记录为待确认项，需真机确认 daily/debug 的 `console` 属性与串口输出区分。

## 2. 现有启动链路与内核事实

### 2.1 早期用户空间与 systemd（phonewave 现状）

`image/initramfs/init`（共享 `init_boot`）启动时：

1. 挂载 configfs 到 `/sys/kernel/config`。
2. 创建 `/sys/kernel/config/usb_gadget/phone`：
   - `idVendor=0x1d6b`、`idProduct=0x0104`、`bcdUSB=0x0200`、`bcdDevice=0x0200`；
   - `strings/0x409/serialnumber=$(uname -r)`、`manufacturer=Linux`、`product=/proc/device-tree/model`；
   - `configs/c.1/strings/0x409/configuration='ACM serial + ECM network'`、`MaxPower=100`；
   - `functions/acm.usb0` 与 `functions/ecm.usb0`，ECM 的 `host_addr/dev_addr` 由 codename 的 md5 生成（`02:xx:xx:xx:xx:01` / `:02`）；
   - 两个函数软链到 `configs/c.1/`，再写入第一个 `/sys/class/udc/*`（infiniti 为 `a600000.usb`）。
3. 正常启动时 gadget 保持绑定，systemd 接手：
   - `image/rootfs/usr/lib/systemd/network/10-phone-usb.network` 给 `usb0` 配 `10.77.71.2/30` 并作为 DHCP 服务器给主机 `10.77.71.1`；
   - `NetworkManager` 的 `70-phone-usb.conf` 忽略 `usb0`；
   - `sshd` 监听 `10.77.71.2`（`11-phone-usb.conf`）与 Wi-Fi；
   - `devices/infiniti/boot/tail/phone.conf` 的 `runtime-pm-auto=a600000.usb,88e8000.phy` 由 `runtime-pm-auto.service` 将 DWC3/USB3 PHY 设为 runtime auto；
   - rescue 模式会在同一 gadget 上再挂 `ffs.fastboot`，并在 `ttyGS0` 上提供 shell。
4. `devices/pudding` 是例外：它有自己的 `pudding` gadget 和 `pudding-usb.service`；本次通用支持不启用该设备上的服务，用户显式启动 `usb-gadget.service` 时会接管 UDC。

### 2.2 内核配置与补丁 0007/0008

从两份 `.config` 读到的实际配置（daily / debug 一致，除注明项）：

| 配置 | daily | debug | 作用 |
| --- | --- | --- | --- |
| `CONFIG_USB_CONFIGFS` | `y` | `y` | 早期用户空间与 rootfs 都能直接写 configfs（无需模块） |
| `CONFIG_USB_CONFIGFS_ACM/ECM/RNDIS/NCM/MASS_STORAGE` | `y` | `y` | 对应 configfs 函数类型可用 |
| `CONFIG_USB_F_ACM/F_ECM/F_RNDIS/F_NCM/F_MASS_STORAGE` | `y` | `y` | 函数驱动内置 |
| `CONFIG_U_SERIAL_CONSOLE` | `y` | `y` | ACM 可注册为 `ttyGS*` 内核 console（`console=` 属性存在） |
| `CONFIG_USB_F_ACM_CONSOLE` | 未设置 | `y` | patch 0007 新增；在 `acm_alloc_instance()` 中对 port 0 调 `gserial_set_console("1")` |
| `CONFIG_USB_F_ECM_DEFER` | 未设置 | 未设置 | patch 0008 新增；启用时 `ecm_alloc_inst()` 在 `usb_f_ecm_auto_enable=0` 时返回 `-EPERM` |
| `CONFIG_USB_DWC3_QCOM` / `DWC3_DUAL_ROLE` / `USB_ROLE_SWITCH` | `y` | `y` | `a600000.usb` UDC 与角色切换 |
| `CONFIG_DEBUG_FS` | `y` | `y` | patch 0008 的 `usb_f_ecm_auto_enable` 在 `/sys/kernel/debug/`；daily/debug 的 `F_ECM_DEFER` 都未启用，节点值为 1（若启用 DEFER 则为 0，需写 1） |

- patch 0007 同时把 `console=ttyGS0` 加进 infiniti DTS 的 `bootargs`（对两个变体都生效）。
- debug fragment（`scripts/infiniti-debug.config`）开启 `CONFIG_USB_F_ACM_CONSOLE=y`，未开启 `CONFIG_USB_F_ECM_DEFER`；因此 debug 变体在早期用户空间创建 `acm.usb0` 后内核自动注册 `ttyGS0` console，ECM 正常分配。daily 未设置 `CONFIG_USB_F_ACM_CONSOLE`，ECM 同样正常分配。
- 预设脚本不修改内核配置：`acm.usb0` 一旦创建，是否成为内核 console 由内核配置与 `console` 属性决定；`ACM_CONSOLE` 配置默认留空（不写 `functions/acm.usb0/console`），因此 debug 的内核自动行为与 daily 的默认行为都保持原样。
- 脚本在创建 `ecm.usb0` 前检查 `/sys/kernel/debug/usb_f_ecm_auto_enable`：若存在且为 `0`（即构建启用了 `CONFIG_USB_F_ECM_DEFER=y`），先写 `1`；debugfs 未挂载时仅在真实 root 下尝试挂载 `/sys/kernel/debug`。当前 daily/debug 都未启用 `F_ECM_DEFER`，节点读数为 1，脚本不写；这样即使以后把 debug 的 ECM_DEFER 打开，显式启动的预设也能创建 ECM。

### 2.3 观察：daily/debug 的 ACM console 区分需真机确认（未改内核）

核对 `linux-perpetua` 源码时看到：

- `drivers/usb/gadget/function/u_serial.c:1446` 的 `gserial_alloc_line()` 在成功分配 port 0 后直接调用 `gs_console_init()`；`gs_console_init()` 在 `CONFIG_U_SERIAL_CONSOLE=y` 时 `register_console()` 注册 `ttyGS0`。
- `f_acm.c:891` 的 `acm_alloc_instance()` 调用的是 `gserial_alloc_line()`（不是 `gserial_alloc_line_no_console()`）。
- daily 与 debug 的 `.config` 都有 `CONFIG_U_SERIAL_CONSOLE=y`（`arch/arm64/configs/mobile.config` 设置），且 DTS `bootargs` 在两个变体中都有 `console=ttyGS0`。

因此 patch 0007 在 `acm_alloc_instance()` 里额外调的 `gserial_set_console("1")` 可能在 `port->console` 已存在时直接返回 0（`gs_console_init()` 提前返回），**daily 也可能已经在创建 `acm.usb0` 时注册了 `ttyGS0` console**，与“debug 才自动开启 ACM console、daily 保持关闭”的目标不完全一致。本任务范围只包含 phonewave 用户态补丁与记录，未改内核；已用 `tower.finding` 上报，建议在真机上按 §7 对比 `functions/acm.usb0/console`、`/proc/console`/`dmesg` 与主机 `/dev/ttyACM0` 输出，再决定是否把 `acm_alloc_instance()` 改用 `gserial_alloc_line_no_console()`（仅在 `CONFIG_USB_F_ACM_CONSOLE` 下注册）或只在 debug DTB 中加 `console=ttyGS0`。

## 3. 预设与安全默认集

预设文件位于 `/usr/lib/phonewave-system/usb-gadget.d/NAME.conf`；管理员可在 `/etc/phonewave-system/usb-gadget.d/NAME.conf` 覆盖同名预设，或在 `/etc/phonewave-system/usb-gadget.conf` 覆盖任意键。格式为每行 `KEY=VALUE`，整行 `#` 注释，键名固定（未知键报错）。

| 预设 | FUNCTIONS | 网络接口 | 用途 / 风险评估 |
| --- | --- | --- | --- |
| `default` | `acm ecm` | `usb0`（ECM） | **安全默认集**：与 `init_boot` 现有 `phone` gadget 完全一致；保留 `10.77.71.2` SSH 与 DHCP，无新增风险；匹配时启动为空操作，不重枚举 USB |
| `serial` | `acm` | 无 | 仅 `ttyGS0` 串口（rescue/调试/无网络场景）；绑定后 `usb0` 消失，USB SSH 断开；debug 内核下 `ttyGS0` 为 kernel console |
| `rndis` | `acm rndis` | `usb0`（RNDIS） | 给没有 CDC ECM 驱动的宿主（旧版 Windows）；Linux 需 `rndis_host`，Windows 用自带 RNDIS 驱动；`ifname=usb0` 仍由 `10-phone-usb.network` 配 `10.77.71.2` |
| `storage` | `acm ecm mass_storage` | `usb0`（ECM） | ACM + ECM + 一个 mass-storage LUN（`mass_storage.usb0/lun.0`）；**必须设置 `STORAGE_FILE`**，否则启动前报错且不拆除现有 gadget |

评估过的其他组合：

- **NCM**：内核有 `CONFIG_USB_F_NCM=y`，脚本支持 `ncm` 函数（`ncm.usb0`，属性 `host_addr/dev_addr/ifname/qmult`），但未内置预设文件；需要时可在 `/etc/phonewave-system/usb-gadget.d/ncm.conf` 自定义。
- **RNDIS + ECM 同时**：脚本校验最多一个网络函数（`ecm`/`rndis`/`ncm`），因为 `usb0` 只有一个、`10-phone-usb.network` 只按 `Name=usb0` 配置，第二个网口会变成未配置接口；Windows 请改用 `rndis` 预设。
- **mass storage 默认开启**：不安全，不采用。`f_mass_storage` 会把后备文件/块设备直接暴露给宿主读写；默认 `STORAGE_RO=1`（只读）、`STORAGE_REMOVABLE=1`、`STORAGE_FILE` 留空。脚本拒绝目录、拒绝不存在的路径，并在真实 root 下用 `/proc/mounts` 拒绝 `STORAGE_FILE` 本身已挂载的块设备（注意：若块设备的分区已挂载而导出整盘，仍可能冲突，文档要求只用专用镜像文件或未挂载设备）。
- **USB gadget 默认关闭**：`50-phonewave.preset` 显式写了 `disable usb-gadget.service`（该 preset 文件只列出默认开启项，这条 disable 明确默认不启动该 unit）；`phone.conf`/`devices/infiniti/boot/tail/` 不增加任何规则；daily 与 debug 构建都不自动启动。

## 4. phonewave 改动（`patches/0025-phonewave-usb-gadget-presets.patch`）

补丁以 `git format-patch` 生成，基准 `origin/main` `c06e7ea5405cdc186bf553bb2e80a422e4197843`；作者/签名为 `AskaEth <i@yeij.top>`。新增/修改文件：

| 文件 | 作用 |
| --- | --- |
| `image/rootfs/usr/lib/phonewave-system/usb-gadget`（755） | configfs gadget 管理脚本；支持 `--root DIR` 供离线 fake-root 测试 |
| `image/rootfs/usr/lib/phonewave-system/usb-gadget.d/default.conf` | ACM + ECM（安全默认） |
| `image/rootfs/usr/lib/phonewave-system/usb-gadget.d/serial.conf` | ACM |
| `image/rootfs/usr/lib/phonewave-system/usb-gadget.d/rndis.conf` | ACM + RNDIS |
| `image/rootfs/usr/lib/phonewave-system/usb-gadget.d/storage.conf` | ACM + ECM + mass storage（`STORAGE_RO=1`、`STORAGE_REMOVABLE=1`） |
| `image/rootfs/etc/phonewave-system/usb-gadget.conf` | 管理员配置（随包 `backup=` 保留用户修改） |
| `image/rootfs/usr/lib/systemd/system/usb-gadget.service` | oneshot 单实例 unit（`usb-gadget.service`，不用 `@` 模板）；`EnvironmentFile=-/etc/phonewave-system/usb-gadget.conf` |
| `image/rootfs/usr/lib/systemd/system-preset/50-phonewave.preset` | 增加 `disable usb-gadget.service`（默认关闭） |
| `image/tests/phonewave-usb-gadget`（755） | fake-root 离线测试 |
| `image/README.md` | USB 小节补充预设说明 |

脚本行为：

- `list`：列出 `usb-gadget.d`（含 `/etc` 覆盖）的预设与 `DESCRIPTION`。
- `status`：读取所有 gadget 的 `UDC`、`/sys/class/udc/<udc>/state`、`configs/c.1` 链接的函数，并匹配预设名；同时显示 `/run/usb-gadget/active` 记录的活跃预设。
- `start [PRESET]`：未给 `PRESET` 时取 `/etc/phonewave-system/usb-gadget.conf` 的 `PRESET`（再默认 `default`）。流程：校验预设名/键值/函数/`STORAGE_FILE` → 自动补默认 `PRODUCT`（DT model）、`SERIAL`（`uname -r`，截 31 字符）、MAC（与 `init_boot` 相同的 codename md5 方案）→ 确保 configfs 已挂载 → 若现有 `phone` gadget 的函数集合与绑定已匹配（`storage` 还会比较 `lun.0/file` 与 `lun.0/ro`）则仅记录状态并报告 `already active` → 否则等待/选择 UDC（`UDC_WAIT=5` 秒，默认取 `/sys/class/udc/*` 第一个）→ 需要 ECM 时处理 ECM debugfs 开关 → 解绑占用目标 UDC 的 gadget、删除并重建 `phone` gadget（按 configfs 清理顺序：解绑、删软链、删 strings/configs、删 functions、删 gadget）→ 写函数属性并链接到 `configs/c.1` → 写 `UDC` 绑定 → 写 `/run/usb-gadget/active`。
- `stop`：按状态文件/配置确定 gadget 名（默认 `phone`），若已绑定则写空 `UDC` 解绑，再按 configfs 顺序删除 gadget，清状态；重复执行安全。
- 预设文件由固定键白名单解析，不 `source` 执行任意 shell；预设名只允许 `[A-Za-z0-9._-]` 且拒绝 `.`/`..`/路径分隔符。
- 支持键：`DESCRIPTION`、`FUNCTIONS`、`GADGET_NAME`、`ID_VENDOR`、`ID_PRODUCT`、`BCD_USB`、`BCD_DEVICE`、`MAX_POWER`、`MANUFACTURER`、`PRODUCT`、`SERIAL`、`NET_HOST_ADDR`、`NET_DEV_ADDR`、`NET_IFNAME`、`NET_QMULT`、`ACM_CONSOLE`、`STORAGE_FILE`、`STORAGE_RO`、`STORAGE_REMOVABLE`、`STORAGE_CDROM`、`STORAGE_NOFUA`、`STORAGE_INQUIRY`、`PRESET`、`UDC`、`UDC_WAIT`。
- 函数 token：`acm`、`ecm`、`rndis`、`ncm`、`mass_storage`；对应 configfs 目录 `acm.usb0`、`ecm.usb0`、`rndis.usb0`、`ncm.usb0`、`mass_storage.usb0`。

为什么这样处理占用 UDC：

- configfs 在 gadget 已绑定 UDC 时禁止新建配置函数软链（`config_usb_cfg_link()` 返回 `-EINVAL`）；改组合必须先写空 `UDC` 再改/删。
- `init_boot` 固定用 `phone` 名称，所以预设沿用 `phone`，`status`/`stop`/`start` 都能找到；启动新组合前会对占用目标 UDC 的其他 gadget（例如 pudding 的 `pudding`）解绑，但不删除其目录。

## 5. configfs 路径、属性与权限

- configfs 挂载点：`/sys/kernel/config`；gadget 目录：`/sys/kernel/config/usb_gadget/phone`（`GADGET_NAME` 可改）。
- 设备描述：
  - `idVendor=0x1d6b`、`idProduct=0x0104`、`bcdUSB=0x0200`、`bcdDevice=0x0200`；
  - `strings/0x409/{serialnumber,manufacturer,product}`；
  - `configs/c.1/strings/0x409/configuration`（取预设 `DESCRIPTION`）、`configs/c.1/MaxPower=100`。
- 函数与属性：
  - `functions/acm.usb0`：`port_num`（只读）、`protocol`、`console`（仅 `CONFIG_U_SERIAL_CONSOLE=y` 时存在；脚本仅在 `ACM_CONSOLE` 非空时写 `0`/`1`）。
  - `functions/ecm.usb0`、`functions/rndis.usb0`、`functions/ncm.usb0`：`host_addr`、`dev_addr`、`ifname`（默认 `usb0`）、`qmult`（可选）。
  - `functions/mass_storage.usb0/lun.0`：`file`、`ro`、`removable`、`cdrom`、`nofua`、`inquiry_string`；`file` 接受普通文件或块设备。
  - 配置链接：`configs/c.1/<function-instance>` 指向 `functions/<function-instance>`。
- UDC：infiniti 的 DWC3 控制器为 `/sys/class/udc/a600000.usb`；状态读 `/sys/class/udc/a600000.usb/state`（如 `configured` / `not attached` / `suspended`）；绑定写 gadget 的 `UDC`（`echo a600000.usb > .../UDC`），解绑写空行（`echo "" > .../UDC`）。
- 网络：`ecm.usb0`/`rndis.usb0`/`ncm.usb0` 的 `ifname=usb0` 让 `image/rootfs/usr/lib/systemd/network/10-phone-usb.network` 继续匹配；地址 `10.77.71.2/30`，主机 DHCP `10.77.71.1`。MAC 与 `init_boot` 相同（`md5(codename)` 前 4 字节 → `02:xx:xx:xx:xx:01/02`；codename 取 `/proc/device-tree/compatible` 逗号后第一项），切换预设不会改变主机侧 DHCP 租约/固定规则。
- 权限：
  - 写 configfs（gadget、函数、`UDC`、`/sys/class/udc`）需要 root；`usb-gadget.service` 以 root 运行，手动使用需 `sudo`。
  - 脚本非 `--root` 时检查 `id -u`，非 root 直接报错。
  - `/etc/phonewave-system/usb-gadget.conf` 与 `/etc/phonewave-system/usb-gadget.d/*.conf` 由 root 管理；`phonewave-system` 的 `backup=` 自动包含所有 `etc/` 文件，`pacman -Syu` 保留管理员修改。
  - `/run/usb-gadget/active` 由 root 写入，仅作状态显示。
  - `STORAGE_FILE` 必须是绝对路径且 root 可读（只读时按 `ro` 打开；`STORAGE_RO=0` 需可写）；建议放在 ext4 root 的 `/var/lib/...`，不要放 `/run`（重启丢失）或未解锁的加密 home。
  - `/dev/ttyGS0` 在 `acm.usb0` 创建后由内核生成；读取/交互用户 shell 的权限按 rootfs 的 udev 规则（未在本补丁修改）；kernel console 输出由内核 console 机制决定。

## 6. 如何启用、切换、停止

默认状态：`50-phonewave.preset` 显式 `disable usb-gadget.service`（未启用）；开机仍是 `init_boot` 的 ACM + ECM，debug 变体仍自动启用内核 ACM console + ECM。

安装本补丁到 phonewave 后（详见 §8），在手机上：

```sh
# 查看可用预设与当前 gadget 状态
/usr/lib/phonewave-system/usb-gadget list
sudo /usr/lib/phonewave-system/usb-gadget status
systemctl is-enabled usb-gadget.service  # 期望 disabled

# 启动/停止 unit 当前 PRESET（/etc/phonewave-system/usb-gadget.conf）
sudo systemctl start usb-gadget.service
sudo systemctl stop usb-gadget.service    # 解绑并删除 gadget，USB 断开

# 临时直接用脚本启动/停止其他组合（不经过 unit 状态）
sudo /usr/lib/phonewave-system/usb-gadget start rndis
sudo /usr/lib/phonewave-system/usb-gadget stop

# 持久化：开机按配置的 PRESET 启动（需要时再执行）
sudo systemctl enable usb-gadget.service
```

切换组合会重枚举 USB，**正在使用的 USB SSH 会话会断开**（带外操作请走 Wi-Fi SSH、串口或本地终端；`usb0` 重新出现后 `10.77.71.2` 恢复）。`stop` 后 USB 保持断开，直到 `sudo /usr/lib/phonewave-system/usb-gadget start default` 或重启（重启会重新执行 `init_boot` 的 ACM + ECM）。修改 `/etc/phonewave-system/usb-gadget.conf` 中 `PRESET`/`STORAGE_FILE`/`STORAGE_RO` 后，运行中的 unit 需 `sudo systemctl restart usb-gadget.service` 才会重建 gadget。

storage 预设示例：

```sh
sudo install -d -m 700 /var/lib/usb-gadget
sudo truncate -s 1G /var/lib/usb-gadget/storage.img   # 或使用未挂载的块设备路径
sudo vi /etc/phonewave-system/usb-gadget.conf
#   PRESET=storage
#   STORAGE_FILE=/var/lib/usb-gadget/storage.img
#   STORAGE_RO=1
sudo systemctl restart usb-gadget.service
# 如需宿主写入空镜像：STORAGE_RO=0 后再 restart；谨慎操作
```

注意：

- 只读镜像需要先在其它机器上做好文件系统（宿主只读挂载可读）；空文件/空盘在 `STORAGE_RO=1` 下宿主只能看到空白盘。
- `STORAGE_FILE` 指向块设备时，不要导出已挂载设备或其分区；脚本只对 `/proc/mounts` 中精确匹配的设备路径做拦截，分区挂载无法完全检测。
- 若 `STORAGE_FILE` 在 `/run/persist` 等晚挂载分区，`usb-gadget.service` 当前只 `After=local-fs.target`，需要管理员自行加 `RequiresMountsFor=` drop-in（例如 `/etc/systemd/system/usb-gadget.service.d/persist.conf`）。

## 7. 真机验证命令与预期

### 7.1 手机侧（Wi-Fi SSH / 本地终端 / 串口）

```sh
# 默认关闭与基线 gadget
systemctl is-enabled usb-gadget.service || true   # disabled
sudo ls -l /sys/kernel/config/usb_gadget/phone
cat /sys/kernel/config/usb_gadget/phone/UDC       # a600000.usb
ls -l /sys/kernel/config/usb_gadget/phone/configs/c.1/
#   acm.usb0 -> .../functions/acm.usb0
#   ecm.usb0 -> .../functions/ecm.usb0
cat /sys/kernel/config/usb_gadget/phone/functions/acm.usb0/console 2>/dev/null
cat /sys/class/udc/a600000.usb/state              # configured（连接主机时）
ls -l /dev/ttyGS0
ip -br link show usb0
ip -4 addr show usb0                              # 10.77.71.2/30
sudo /usr/lib/phonewave-system/usb-gadget status
```

预期：

- `status` 显示 `gadget phone: UDC a600000.usb, state configured`、`functions: acm.usb0 ecm.usb0`、`preset: default`（未启动过 unit 时状态文件不存在也没关系）。
- `start default` 报告 `already active on a600000.usb`，不改变 UDC/不重枚举；`usb0`/SSH 不断。
- debug 构建（内核 `CONFIG_USB_F_ACM_CONSOLE=y`）在 `acm.usb0` 存在时 `console` 属性为 `1`；daily 当前应为 `0`（若实测 daily 也为 `1`，见 §2.3 finding）。

切换/停止验证：

```sh
sudo systemctl start usb-gadget.service            # PRESET=default：already active
# 改 /etc/phonewave-system/usb-gadget.conf: PRESET=storage + STORAGE_FILE=...
sudo systemctl restart usb-gadget.service
ls -l /sys/kernel/config/usb_gadget/phone/configs/c.1/   # 含 mass_storage.usb0
cat /sys/kernel/config/usb_gadget/phone/functions/mass_storage.usb0/lun.0/file
cat /sys/kernel/config/usb_gadget/phone/functions/mass_storage.usb0/lun.0/ro
journalctl -u usb-gadget.service -b --no-pager
dmesg | grep -iE 'usb_gadget|dwc3|configfs|ttyGS|f_ecm|mass_storage|rndis'
sudo systemctl stop usb-gadget.service
[ ! -e /sys/kernel/config/usb_gadget/phone ] && echo stopped
```

### 7.2 主机侧（Linux）

```sh
lsusb | grep -i 1d6b:0104
lsusb -t
dmesg | tail -50
ls -l /dev/ttyACM0                 # acm.usb0 存在时
# 默认 / debug console：
sudo picocom -b 115200 /dev/ttyACM0   # debug 期望看到内核日志；daily 期望无内核日志（见 §2.3）
ip -br link; ip -4 addr show        # 主机 usb 网卡应为 10.77.71.1/30，手机 10.77.71.2 可 ping/ssh
ssh root@10.77.71.2                # 连接仍走 usb0 时验证 ECM
# rndis 预设：
sudo modprobe rndis_host; lsusb -t   # 主机看到 RNDIS 接口，ip 仍是 10.77.71.1/30
# storage 预设：
lsblk                              # 出现新的 SCSI 磁盘（如 sda/sdb）与 1 个 LUN
sudo mkdir -p /mnt/usb && sudo mount -o ro /dev/sdX1 /mnt/usb  # RO 镜像
# 只读验证（STORAGE_RO=1）：主机写入应返回 Read-only file system
# 可写验证（STORAGE_RO=0）：写入文件 -> sync -> 在手机 sha256sum 对比（仅测试盘）
```

Windows 宿主：设备管理器查看 COM 口（ACM）/ RNDIS 网卡（`rndis` 预设；旧系统无 CDC ECM 驱动）；`ipconfig` 查看 `10.77.71.1`；磁盘管理查看 mass-storage LUN（RO 预设只显示只读卷，写入被拒）。

### 7.3 失败/恢复检查

- 无 UDC 或 configfs 未挂载：`start` 报明确错误；脚本会先尝试挂载 configfs；真实手机上 UDC 由 `usb-dwc3-qcom` 提供，若 5 秒内不存在则失败。
- 在 USB SSH 中执行 `stop`/`start storage` 导致会话断开：用 Wi-Fi SSH 执行 `sudo /usr/lib/phonewave-system/usb-gadget start default`，或重启手机恢复 `init_boot` gadget。
- `STORAGE_FILE` 缺失/不存在/相对路径/目录：`start` 在拆除旧 gadget 之前报错退出，现有 `default` gadget 仍绑定（测试覆盖）。
- `journalctl -u usb-gadget.service -b` 应显示 `usb-gadget: started <preset> on a600000.usb`，无 configfs 写入失败。

## 8. 补丁应用与构建

补丁位于 `patches/0025-phonewave-usb-gadget-presets.patch`（sha256 `686b81fb21090fa853c9453066b4d171f2edee3351da0d74a9547691bce840f3`），由 phonewave `origin/main` `c06e7ea5405cdc186bf553bb2e80a422e4197843` 的提交生成。

```sh
# 在工作区根目录（phonewave/ 与 patches/ 都在工作区内）
git -C phonewave apply --check \
    patches/0025-phonewave-usb-gadget-presets.patch
git -C phonewave am \
    patches/0025-phonewave-usb-gadget-presets.patch
# 构建 phonewave-system 包（版本号由 recipe.sh 取 _src 最新提交日期）
phonewave/image/pack phonewave-system
# 已运行手机（Wi-Fi SSH）安装，或重建镜像
phonewave/tools/phone-install HOST phonewave-system
phonewave/image/build --droidloom --dev-access --setup
```

离线验证记录（在临时克隆中完成，共享 `phonewave/` 树未修改，临时目录已清理）：

| 检查 | 结果 |
| --- | --- |
| `git apply --check` on `c06e7ea`（origin/main） | 通过 |
| `git apply --check` on `eb8a16e`（本地 main） | 通过 |
| `git am` on clean `c06e7ea` + `git diff --check HEAD~1 HEAD` | 通过，单提交（10 files, 807 insertions） |
| `sh -n image/rootfs/usr/lib/phonewave-system/usb-gadget`、`sh -n image/tests/phonewave-usb-gadget` | 通过 |
| `sh image/tests/phonewave-usb-gadget`（fake configfs root：default 建 ACM+ECM 并绑定；重复 start 幂等；storage 缺 STORAGE_FILE 失败且不拆除旧 gadget；STORAGE_FILE/RO 重建；ECM debugfs 0→1；rndis/serial 替换；stop 清理；预设名穿越/未知预设拒绝；preset disable 检查） | `phonewave usb-gadget: all checks pass` |
| `systemd-analyze verify …/usb-gadget.service` | 无 unit 语法错误；仅提示命令未安装到宿主机 `/usr/lib/...`（预期） |
| `image/pack` / 真机 `systemctl` / 枚举 | 未运行（本环境无构建/真机条件），留待构建与真机验证 |

## 9. 剩余事项与未验证点

- **真机枚举/读写未验证**：需在 PLK110 上安装 `phonewave-system` 后按 §7 验证 `default` 空操作不重枚举、`rndis`（Windows 宿主）、`storage` 的只读/可写与 `stop`/恢复；同时确认 `usb0` 在重枚举后仍由 `10-phone-usb.network` 拿到 `10.77.71.2`，SSH 可重新连接。
- **debug/daily ACM console 区分**：见 §2.3；patch 0007 的 `CONFIG_USB_F_ACM_CONSOLE` 可能与 `u_serial.c` 的 `gserial_alloc_line()` 自动注册重复，需真机对比 `functions/acm.usb0/console`、`/dev/ttyACM0` 输出后决定是否修正内核补丁 0007 或 DTS bootargs。
- **`storage` 只读/热插拔细节**：`f_mass_storage` 对空镜像、文件系统类型、宿主自动挂载行为、以及写入后是否需要 `forced_eject`/`sync` 需真机确认；默认只读 + 显式 `STORAGE_FILE` 是安全基线。
- **其他机型**：`usb-gadget` 为通用 `phonewave-system` 文件，但 `devices/pudding` 有自己的 `pudding` gadget/`pudding-usb.service`；本补丁未改其配置，pudding 上如显式启用 `usb-gadget.service` 会接管 UDC，需按设备单独评估。
- 内核 patch 0008 的 `CONFIG_USB_F_ECM_DEFER` 在当前离线构建中未启用，脚本对其 debugfs 开关的处理只通过 fake-root 测试验证，未在启用该选项的内核上实测。
