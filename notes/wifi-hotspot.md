# Wi-Fi 热点（Phonewave 0028）离线验证与真机清单

日期：2026-12-25

范围：纯离线，不推送、不接触真机；只在「WSL 的临时副本 + 本工作树」
内修改 `phonewave` 的 0028 补丁。基线 `phonewave`：`eb8a16e45bdb31b9ed2b04bc607d8cf63891a3ee`
（`infiniti: include VPU firmware in boot tail`）。内核树未改动；`qcom,no-dbs` 仅作为
真机后续项记录。

## 1. 结论摘要

| 项 | 结果 | 说明 |
| --- | --- | --- |
| `image/packages/base` | ✅ 增加 `dnsmasq`、`iptables-nft` | 附注释：NetworkManager shared（热点）模式的 DHCP/DNS 与 NAT；此前 base 只有 `wpa_supplicant`/`iw`/`wireless-regdb` |
| `tools/phone-hotspot` | ✅ 新增 POSIX sh 工具 | `status`/`on`/`off`；生成 `phone-hotspot.nmconnection`（AP、WPA2-PSK、`ipv4.method=shared`、`autoconnect=false`、0600）；`nmcli reload/up/down`；密码不回显、不进 argv；信号中断恢复到旧 profile |
| `image/tests/phonewave-hotspot` | ✅ 新增静态 + 假 root/fake nmcli 测试 | 参数/SSID/密码校验、band/channel、全部 fail-closed 分支、回滚、信号恢复、status、off、SSH argv 不含密码 |
| `README.md` | ✅ 注册工具 | 在 Layout 表末尾新增 `tools/phone-hotspot` 行，不碰 0021 的 `tools/` 行和 0026 的 `phone-wls` 段落 |
| 补丁应用 | ✅ 单独 / 组合均 rc=0 | 单独应用于 `eb8a16e`；在 `0019+0021+0024+0025+0026+0027` 之后也通过；见 §3 关于 0003 的说明 |
| 已有测试 | ✅ 全部通过 | 单独：4 项 `image/tests/*`；组合：6 项均通过 |
| 真机 | ⏳ 未验证 | 需重建镜像安装新 base 包后按 §4 验证 AP/DFS/AP+STA 等 |

## 2. ath12k AP 支持与配置事实

基线：`linux-perpetua` HEAD `e82798fd6`（与 `notes/wireless.md` 同一份源码），WCN7860
为 `ath12k` + `ath12k_wifi7`。

- **驱动声明 AP 模式**：`drivers/net/wireless/ath/ath12k/wifi7/hw.c:717` 的
  `wcn7860 hw2.0` 配置在 `:750-754` 声明
  `interface_modes = BIT(STATION) | BIT(AP) | BIT(P2P_DEVICE) | BIT(P2P_CLIENT) | BIT(P2P_GO)`，
  `supports_monitor = true`；同时 `single_pdev_only = true`（`:729`）。
  因此 `iw phy` 应能看到 `AP`；工具也是以
  `nmcli -t -f WIFI-PROPERTIES.AP device show IFACE` 作为 fail-closed 检查。
- **接口组合（AP + STA / DFS）**：`drivers/net/wireless/ath/ath12k/mac.c:14604-14663`
  为有 AP 的硬件生成 limits：STATION 最多 1 个，AP/P2P 最多 16 个；第一组组合
  `num_different_channels = 1`，`radar_detect_widths` 覆盖 20_NOHT/20/40/80/160
  （`:14658-14663`）。`single_pdev_only` 时复制出第二组组合，把
  `num_different_channels = 2` 且 `radar_detect_widths = 0`（`:14753-14771`）。
  即：
  - 同信道 AP+STA 可以，且该组合支持雷达检测（DFS 信道需 CAC）；
  - 不同信道 AP+STA 可以，但该组合不支持雷达检测，不能放在 DFS 信道；
  - AP 自身启动时驱动把 `chan_radar` 和 `radar_enabled` 下发固件并处理 CAC
    （`:11577-11581`、`:11627-11633`）。
- **`qcom,no-dbs` 风险**：`drivers/net/wireless/ath/ath12k/core.c:1055-1064` 先把硬件置为
  DBS（`WMI_HOST_HW_MODE_DBS`），仅当 DT 有 `qcom,no-dbs` 才调用
  `ath12k_wmi_disable_dbs()`。`notes/wireless.md` 记录同芯片的 `iceland`（Pad 4）
  为让 2.4 GHz MAC 扫到 5180–5320 MHz 加了该属性；当前 `infiniti` 的 `wifi@0`
  没有该属性，stock PLK110 也没有等价配置。若真机 AP/扫描在 5 GHz 低段缺信道，
  后续可在内核 DT 加 `qcom,no-dbs` 重测（本任务不改内核树）。
- **法规 / 固件**：`image/packages/base` 已有 `wireless-regdb`，且内核
  `CONFIG_CFG80211_REQUIRE_SIGNED_REGDB=y`；ath12k 自己的 `regdb.bin` 通过 QMI 下发，
  不经过 cfg80211 签名校验。国家由 `wifi-country` / `/etc/conf.d/wireless-regdom`
  设置（`iw reg get` 可验证）。DFS/CAC 行为跟着 regdb 走；5 GHz 的 UNII-1/3 与 DFS
  信道是否可用要以 `iw list` 和实际 `iw reg get` 为准。`board.bin` 为通用 BDF、
  `board-2.bin` 缺失的既有风险见 `notes/wireless.md`；若 AP 射频功率/校准异常，先在
  真机核对 BDF。
- **AP 用户态**：镜像已含 `wpa_supplicant`、`networkmanager-denial`、`iw`、
  `wireless-regdb`；`networkmanager-denial/PKGBUILD:98,100,101` 配置了
  `-Diptables=/usr/bin/iptables`、`-Dnft=/usr/bin/nft`、`-Ddnsmasq=/usr/bin/dnsmasq`。
  `hostapd` 不在基础镜像中，NetworkManager 的 AP 走 wpa_supplicant 的 AP 模式。

## 3. 用户态改动与缺口

### 3.1 `image/packages/base`

在 `wireless-regdb` 后新增：

```
# DHCP/DNS and NAT for NetworkManager's shared (hotspot) connections.
dnsmasq
iptables-nft
```

- 此前 base 没有 `dnsmasq` 和 `iptables-nft`，NetworkManager 的
  `ipv4.method=shared` 无法完成 DHCP/DNS 与 NAT，热点只能写出 profile 但客户端拿不到
  地址或无法上网。
- `iptables-nft` 提供 `/usr/bin/iptables`（或 `iptables-nft`）；工具在真实 root 下检查
  `$root/usr/bin/dnsmasq` 与 `$root/usr/bin/iptables`/`iptables-nft` 至少一个可执行。
- **尚未覆盖的缺口（真机核对）**：PKGBUILD 同时传了 `-Dnft=/usr/bin/nft`，但 base 未列
  `nftables`，工具也未要求 `/usr/bin/nft`。真机需确认 NetworkManager 的 shared 模式在
  当前构建里走 iptables（`iptables-save`/`iptables -t nat -L`）还是 nft（`nft list ruleset`）；
  若日志/行为显示需要 nft，应另行把 `nftables` 加入 base 或调整 recipe。
- 这些包只影响**新构建的镜像**；已在手机上的旧 root 需 `pacman -S dnsmasq iptables-nft`
  或重刷/重打镜像。`tools/phone-hotspot` 是仓库里的宿主机工具（经 SSH 在手机上执行），
  不安装进手机 rootfs。

### 3.2 `tools/phone-hotspot`

用法（`--help`/无参数/用法错误均退出 2）：

```
phone-hotspot HOST [status]
phone-hotspot HOST on --ssid SSID --password PASS [--band bg|a] [--channel N]
phone-hotspot HOST off
phone-hotspot --local [ACTION_OR_OPTIONS...]
```

- `--local` 在本机执行；`PHONE_HOTSPOT_ROOT` 覆盖 `/`，`PHONE_HOTSPOT_NMCLI` 覆盖
  `nmcli`（供离线测试）。远程模式经 `ssh HOST sh -s`，动作/参数/密码写在 stdin
  脚本里，**不进入 SSH 命令行参数**。
- `on` 生成 `<root>/etc/NetworkManager/system-connections/phone-hotspot.nmconnection`：
  - `[connection] id=phone-hotspot uuid=... type=wifi autoconnect=false`
  - `[wifi] mode=ap ssid=...`，可选 `band=bg|a`、`channel=N`
  - `[wifi-security] key-mgmt=wpa-psk psk=...`（WPA2-PSK；反斜杠转义）
  - `[ipv4] method=shared`
  - 目录 `mkdir -p` + `chmod 700`；临时文件 `umask 077`、写后 `chmod 600`，再 `mv`
    原子替换；`stat -c %a` 应为 600。
- 校验（退出 2）：SSID 1..32 字节、不含控制字符、首尾不能是空格；密码 8..63 个可打印
  ASCII（`0x20..0x7e`）、不含控制字符、首尾不能是空格；`--band` 只能是 `bg`/`a`；
  `--channel` 必须同时给 `--band`，`bg` 为 1..14，`a` 为常用 5 GHz 信道
  （36..177 列表）；`status`/`off` 不接受这些参数。
- fail-closed 检查（`on`）：
  1. root（真实 root 为空或 `/` 时要求 `id -u`=0；假 root 用于离线测试）；
  2. `nmcli` 存在且 `nmcli -t -f RUNNING general` 为 `running`；
  3. 有 `wifi` 设备（取 `nmcli -t -f DEVICE,TYPE device` 的第一个 wifi），且
     `WIFI-PROPERTIES.AP` 为 `yes`；
  4. `$root/usr/bin/dnsmasq` 可执行，且 `$root/usr/bin/iptables` 或
     `$root/usr/bin/iptables-nft` 可执行；
  5. 当前没有已激活的 `phone-hotspot`（有则要求先 `off`，避免覆盖正在使用的 profile）；
  6. profile 路径若是符号链接或非普通文件则拒绝。
- 流程：备份旧 profile（如有）→ 写新文件（0600）→ `installed=1` → `nmcli connection reload`
  → `nmcli connection up phone-hotspot`。若 reload/up 失败，恢复旧 profile（原来没有则删除）
  并再次 reload，不留下 `.tmp`/`.bak`；成功后清除 `installed` 并删除备份。
- 信号与清理：`cleanup` 只在 `installed=1` 时把备份 `mv` 回 profile（无旧 profile 则删除新
  profile），不会先删备份；`HUP`/`INT`/`TERM` 处理为恢复/清理后以 `128+n`
  （129/130/143）退出，不会继续落到后续 `rollback`。若恢复用的 `mv` 失败，保留 `backup`
  变量和备份文件，让退出清理再重试，避免旧 keyfile 变成无人管理的 `.bak`。
- `off`：若 `phone-hotspot` 活跃则 `nmcli connection down phone-hotspot`；删除 keyfile；
  有变化时 `nmcli connection reload`；重复执行成功且不重复 down。
- `status`：只显示 profile 路径/权限、SSID、band、channel、IPv4 方法、autoconnect，以及
  NetworkManager 状态、wifi 设备、AP 支持、是否 active；**从不打印 `psk=` 或密码**。
- 其他安全细节：密码不写到 stdout/stderr/argv；错误信息不带密码；keyfile 内容需要
  明文 psk 是 NetworkManager 的要求，因此依赖目录 0700 + 文件 0600。

### 3.3 `image/tests/phonewave-hotspot`

静态检查（base 包、README、可执行、`sh -n`）+ 假 root/fake nmcli 测试：
- `--help`/无参数/未知动作/缺参数/各类非法 SSID、密码、band、channel 的退出码 2；
- 成功写 keyfile 并检查 0600、目录 0700、关键行、reload 在 up 之前、无残留文件；
- 无 band/channel、带单引号/反斜杠的密码（转义与不回显）、5 GHz `a`/36；
- fail-closed：NM 未运行、无 AP 支持、无 Wi-Fi 设备、缺 `dnsmasq`、缺 `iptables-nft`、
  profile 已活跃、profile 为符号链接；
- reload/up 失败：无旧 profile 时不留文件；有旧 profile 时恢复旧 SSID/密码且无残留；
- 信号中断：旧 profile 存在时 fake nmcli 在 `connection reload` 里 `kill -INT 0`（用
  `setsid` 隔离进程组），断言工具退出 130、旧 SSID/密码被恢复且无 `.bak`/`.tmp`；
- `status` 显示摘要且不出现密码；`off` 调 down+reload、删文件、第二次 off 不重复 down；
  down 失败保留 profile；
- 假 `ssh` 检查 SSH argv 只有 `HOST sh -s`，密码不在 argv。

## 4. 离线验证记录（2026-12-25）

环境：WSL，`sh`（dash）、`git 2.34.1`、核心工具。测试全部在临时副本进行，
未修改共享 `$WORKSPACE/phonewave` 工作树（其 13 项 WIP 保持原样），未 push。

补丁：`Project/PLK110-denial/patches/0028-phonewave-wifi-hotspot.patch`
sha256 `d3f342d5710e4f140eed11798a45bcead21cce0785ad0625e13f898fa3c5a559`

### 4.1 应用性

```sh
# 干净副本：git clone --no-hardlinks --branch main $WORKSPACE/phonewave base
git -C only0028 apply --check 0028-phonewave-wifi-hotspot.patch   # rc=0
git -C only0028 apply       0028-phonewave-wifi-hotspot.patch   # rc=0

# 组合：先应用 0019 0021 0024 0025 0026 0027（均 rc=0）
# 再：
git -C stack apply --check 0028-phonewave-wifi-hotspot.patch      # rc=0
git -C stack apply       0028-phonewave-wifi-hotspot.patch      # rc=0
```

关于任务里列出的 **0003**：仓库中的 `0003-phonewave-infiniti-include-vpu-firmware-in-boot-tail.patch`
是旧格式 diff（仍是改前单行 `find ... ath12k qca` 的上下文，改成多行），对 `eb8a16e`
执行 `git apply --check` 会失败：

```
error: patch failed: devices/infiniti/boot/build-boot.sh:38
error: devices/infiniti/boot/build-boot.sh: patch does not apply
```

原因是 `eb8a16e` 本身就是该 VPU 固件提交，且当前内容为**单行**版本
（`find qcom/gen80200_* qcom/kaanapali/OnePlus/Infiniti qcom/kaanapali/oneplus/infiniti-vendor ath12k qca ...`），
与 0003 的旧上下文不同。因此不能把 0003 叠到 `eb8a16e` 上；实际有效组合是
`0019+0021+0024+0025+0026+0027`（0027 的 `build-boot.sh` hunk 已能直接应用到当前内容），
0028 在该组合前后均通过；反向顺序（先 0028，再 0019+0021+0024+0025+0026+0027）
`git apply --check`/`apply` 也均 rc=0，且 `phonewave-hotspot`/`phonewave-wls`/
`phonewave-usb-gadget` 三项测试通过。`0028` 的 README hunk 以 `services/...` 行和下面的
`Programs go under` 段落为上下文，组合后仍能看到 0021 的 `phone-charge` 行与 0026 的
`phone-wls` 段落，互不冲突。

### 4.2 语法、帮助和测试

```sh
sh -n tools/phone-hotspot          # rc=0
sh -n image/tests/phonewave-hotspot # rc=0
sh tools/phone-hotspot --help      # rc=2，9 行注释用法，无 set -eu 泄漏
```

| 副本 | `phonewave-hotspot` | `phonewave-system-programs` | `phonewave-tail` | `phonewave-usb-gadget` | `phonewave-wls` | `stock-firmware-lp` |
| --- | --- | --- | --- | --- | --- | --- |
| `only0028` | rc=0 `all checks pass` | rc=0 | rc=0 | — | — | rc=0 `all passed` |
| `stack` | rc=0 `all checks pass` | rc=0 | rc=0 | rc=0 `all checks pass` | rc=0 `all checks pass` | rc=0 `all passed` |

工具级假 root/fake nmcli 测试的详细覆盖见 §3.3；测试脚本自身用 `mktemp -d` 并在退出时
`rm -rf` 清理，不向家目录或仓库写临时文件。

### 4.3 清理

临时副本（`$WORKSPACE/tmp-m46`）在验证结束后删除；共享 phonewave 树、
`linux-perpetua` 树和真机均未改动。

## 5. 真机验证清单（未执行）

前置：重新构建/安装带新 base 包的镜像（或手机 root 上手动安装 `dnsmasq`、`iptables-nft`）。

```sh
# 包、服务、驱动
pacman -Q dnsmasq iptables-nft networkmanager-denial wpa_supplicant
command -v dnsmasq iptables iptables-nft nmcli wpa_supplicant
systemctl status NetworkManager --no-pager
nmcli -t -f RUNNING general
nmcli -t -f DEVICE,TYPE device
iw dev
iw phy | sed -n '/Supported interface modes/,/Band /p'   # 期望看到 AP
nmcli -f WIFI-PROPERTIES device show wlan0 | grep -E 'AP|WPA|RSN'
iw reg get
iw list | grep -E 'DFS|radar|5180|5200|5240|5260|5280|5320'
rfkill list
```

启动/观察：

```sh
phone-hotspot HOST on --ssid TestNet --password 'secret1234' --band bg --channel 6
stat -c '%a %n' /etc/NetworkManager/system-connections/phone-hotspot.nmconnection
sed '/^psk=/d' /etc/NetworkManager/system-connections/phone-hotspot.nmconnection
nmcli -f NAME,TYPE,DEVICE connection show --active
nmcli connection show phone-hotspot
ip addr show wlan0            # shared 模式默认 10.42.0.1/24 附近
ip route
pgrep -a dnsmasq              # NM 启动的 shared dnsmasq
iptables -t nat -L -n -v      # 或 nft list ruleset（见 §3.1 nft 缺口）
journalctl -u NetworkManager -b --no-pager | tail -50
dmesg | grep -iE 'ath12k|wcn7860|AP|radar|regdb|board'
```

客户端检查：手机热点 SSID 可见，WPA2 密码可连，DHCP 获得地址、网关与 DNS，
能访问热点手机及外网；`phone-hotspot HOST status` 应显示 `active: yes`、`ap: yes`，
且任何输出都不含密码。

DFS / regdb / 风险项：

- 设置正确国家（`wifi-country`/`iw reg set`）后，用 `--band a --channel 36`
  与一个 DFS 信道（如 52）测试；DFS 信道需等待 CAC，观察
  `journalctl -u NetworkManager` / `iw dev wlan0 info` 和 `iw reg get`。
- AP+STA：先让 `wlan0` 连接上游 Wi-Fi，再在同一信道启动热点，确认两者同时 active
  （驱动组合允许同信道 AP+STA 带雷达检测；不同信道组合不允许雷达检测，DFS 信道不要
  用于不同信道 AP+STA）。
- 若 2.4 GHz 能扫描但 5180–5320 MHz 缺信道，记录为 `qcom,no-dbs` 风险，按
  `notes/wireless.md` 在 `wifi@0` 后续加 `qcom,no-dbs` 再测（本轮不改内核）。
- 若 AP 射频功率/速率异常，核对 `board-2.bin`/通用 `board.bin` BDF（`notes/wireless.md`）。

关闭/清理：

```sh
phone-hotspot HOST off
[ ! -e /etc/NetworkManager/system-connections/phone-hotspot.nmconnection ] && echo gone
nmcli connection show | grep phone-hotspot || echo no-profile
ip addr show wlan0
pgrep -a dnsmasq || true
iptables -t nat -L -n -v      # shared NAT 规则应已移除
```

异常路径也应验证：无 AP 支持/`NetworkManager` 未运行/缺 `dnsmasq`/`iptables-nft` 时
`on` 拒绝且不写 profile；`nmcli connection up` 失败时旧 profile 被保留（无旧 profile
则不留文件）。

## 6. 后续

1. 重建镜像或给现有 root 安装 `dnsmasq`、`iptables-nft`，再按 §5 真机验证；
   同时确认 `/usr/bin/nft`/`nftables` 是否为 NM shared 所必需。
2. 真机确认 `iw phy` 的 AP、DFS/CAC、AP+STA 同/不同信道；需要时再按
   `notes/wireless.md` 处理 `qcom,no-dbs` 与 BDF（仅内核/固件后续项）。
3. 仓库中的 0003 补丁与当前 `eb8a16e` 内容不一致（本节 §4.1），如后续还要使用 0003，
   应单独更新该补丁；本轮只交付 0028 与本笔记。
