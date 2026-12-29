# 基带与通话适配说明

最后更新：2026-12-29（Part 3 补 0029 已合入 phonewave-main 的时效说明；原审计日期 2026-12-24 / Part 3 2026-12-27）

适用范围：OnePlus 15（PLK110 / infiniti，SM8850 / kaanapali），Denial Mobile + Linux Perpetua。

> 时效提示：Part 1 为 2026-12-24 审计；Part 2（M45）与 Part 3（M50）为离线历史记录；当前 0029 状态与 P1/P2 风险见 Part 3 开头与 [`baseband-offline-prep.md`](baseband-offline-prep.md)。

> 本文件合并原 `notes/baseband.md`（Part 1：Denial 基带/通话适配状态）、`notes/baseband-script-audit.md`（Part 2：外部 Droidspaces 基带切换脚本只读审计，M45）与 `notes/dmail-ims-vonr.md`（Part 3：dmail IMS/VoNR 0029 候选补丁）。原文件内容完整保留。

## 1. 架构

- 固件：ADSP/CDSP/modem/IPA 固件从启动槽的 `modem` 分区只读提供（`stock-firmware`，内核固件路径 `qcom/kaanapali/oneplus/infiniti/`）。
- 内核：`qcom_q6v5_pas`/`qcom_q6v5_mss` remoteproc、`ipa`、`rmnet`、`QRTR`、`MHI` 等；设备树包含 `&remoteproc_mpss`、`&ipa`、ADSP/CDSP 节点。
- 用户态：
  - `dmail`：QMI over QRTR，负责 SIM/PIN、注册/信号/网络类型、rmnet 数据、SMS、Voice、IMS/VoLTE、GNSS；
  - `linux-msm`：`rmtfs` / `tqftpserv`（modem 文件/固件服务）；
  - `calls-manager`：来电通知、铃声、锁屏接听；
  - `callaudio`：通话期间切换声卡到 `Voice Call` UCM verb 并处理通话音量/静音/免提。

## 2. 当前状态

| 能力 | 状态 | 说明 |
| --- | --- | --- |
| modem 固件/remoteproc/IPA/QRTR | 🟡 | 配置与固件准备完成；未真机验证 |
| SIM / PIN | 🟡 | dmail UIM 支持；`dmail/device.toml` 与 `modem=dmail` 已补入 tail；待真机测试 |
| 2G / 3G / 4G / 5G 驻网 | 🟡 | dmail 支持网络类型切换与 SA/NSA 判定；实际频段/运营商/固件未验证 |
| 移动数据 | 🟡 | dmail WDS -> rmnet + IPA；`dmail/device.toml`（IPA/DPM/QMAP）与 `modem=dmail` 已加入 boot tail；未真机验证 |
| 短信 SMS | 🟡 | dmail WMS 已实现；设备配置已加入 tail；OnePlus 15 待真机 |
| 语音通话 | 🟡 | dmail Voice 已实现；通话音频仍缺 voice profile 与 `Voice Call` UCM |
| VoLTE / IMS | 🟡 | dmail 内置 IMS/VoLTE；需要 `[ims]` 设备配置与运营商 profile |
| 通话音路由（听筒/免提/麦克风） | ⬜ | 缺 OnePlus 15 voice profile（`voice.toml`/`OnePlus-15-voice.bin`）与 UCM `Voice Call` verb |
| 双卡 | 🟡 | dmail 一次只启用一张 SIM，可切换卡槽；非双卡双待 |
| eSIM | ⬜ | 未实现/未验证 |

## 3. 离线已补 / 可补的项

已补（待真机验证）：

- `phonewave/devices/infiniti/boot/tail/dmail/device.toml`：Kaanapali IPA/DPM/QMAP/MTU 配置 + `[ims]` 字段（按目标机 stock 的 `ro.product.*`、`ro.build.id`、Android release/SDK 可在 `/etc/dmail/device.toml` 覆盖）。
- `phonewave/devices/infiniti/boot/tail/phone.conf`：增加 `modem=dmail`，确保 tail 生成 `dmail.service`。
- `phonewave/devices/infiniti/boot/tail/dmail/feature-map` + `systemd/system/oplus-feature-map.service` + `dmail.service.d/10-feature-map.conf`：在 dmail 启动 modem 前，从 `oplusreserve1` 读取 XML `<Feature>` 记录并写入 `/sys/devices/platform/project-info/feature_map`，避免 modem 无 IMEI / illegal ME（`oplus-project` 驱动只分配 SMEM item，不负责填充）。
- 同步 `stock-firmware.sha256` 为 PLK110 启动槽基线，并在 `stock-firmware.conf` 的 `required` 中加入 `modem.mdt`、`modem_dtb.mdt`、`ipa_fws.mdt`，缺失时在救援屏提前拦截。
- `scripts/bringup-check.sh` 与 `docs/FLASHING.md` 附录 A 的 modem 检查改为 `dmailctl`/dmail/rmtfs/tqftpserv/`feature_map`，不再以 ModemManager/mmcli 为主。
- 内核/DTS 基带审查：`remoteproc_mpss`、`ipa`、`rmtfs_mem`、QRTR/glink/rpmsg、`CONFIG_QCOM_OPLUS_PROJECT` 与固件路径齐全，无需额外 DTS 修改；memshare/下游 msm-imem 节点不是主线必需。
- 验证：`phonewave-tail: all checks pass`；feature_map XML 提取逻辑在本机只读验证通过；两版 boot tail 已重新打包并包含上述配置。

可继续离线补：

- 音频 topology/UCM 基础与 `Voice Call` verb（与 DP 音频共用音频适配；仍缺 `devices/infiniti/audio/voice.toml`、`OnePlus-15-voice.bin` 与 `VoiceCall.conf`）。

## 4. 无法离线完成、必须真机/外部条件的项

- IMEI / `feature_map` 实际写入与 modem `GeneralError`/illegal ME 行为、PAS 对 PLK110 签名固件的认证：虽有服务写入 feature map，仍必须真机确认。
- 实际射频驻网、2G/3G/4G/5G 频段与载波聚合：取决于天线、modem 固件、SIM、运营商与地区网络。
- VoLTE/IMS 注册与 PDC 载波配置：取决于运营商是否下发/支持以及 modem 固件行为；`[ims]` 字段需与目标机 stock 属性一致。
- 通话双向音频：除基础 topology/UCM 外，还需要 OnePlus 15 stock ACDB/voice profile、`Voice Call` policy PCM/听筒/扬声器/麦克风路由与回声消除调参。
- GNSS/GPS：dmail 的 Location1 在 OnePlus 15 上存在 modem 以 `GeneralError` 拒绝 LOC session 的已知阻塞，需要 QMI/modem 侧适配或上游 PR。
- eSIM/eUICC：需要 eUICC 与用户态 LPA 服务。
- 双卡双待：dmail 设计为单卡激活。
- 基带固件兼容性与 modem crash/重启恢复：需要真机日志。

## 5. 真机验证顺序

1. `systemctl status dmail` / `busctl` 查看 Modem1 是否上总线；
2. `dmesg | grep -iE 'remoteproc|mpss|modem|ipa|qrtr|rmnet'`；
3. SIM PIN 解锁、`dmail` 状态与信号；
4. 2G/3G/4G/5G 网络类型切换、移动数据连通性；
5. SMS 收发；
6. 主叫/被叫、VoLTE 状态、通话音频切到 `Voice Call` verb（`callaudio`）。

---

## Part 2：PLK110 baseband switch script audit（M45，原 notes/baseband-script-audit.md）

### Scope and method

- Read-only inspection on 2026-12-25 via `su -c '/data/local/Droidspaces/bin/droidspaces --name=MeowBuntu run -- sh -c ...'`. Nothing was executed, sourced, chmodded, started/stopped, or changed; no network/modem operation was performed.
- Inspected: `/home/<user>/Desktop/plk110-net-switch.desktop`, `/usr/local/bin/plk110-net-ui`, `/home/<user>/Project/PLK110-drm-takeover/baseband/{plk110-bb.sh,plk110-baseband-try.sh,plk110-takeover-immediate.sh,qmi_wds_hold.c,README.md,RESULTS.md,plk110-android-bridge.sh,plk110-android-ctl.sh,plk110-bb-install-termux.sh,android-helper/*,plk110-status/plk110-statusd.py,plasma/org.plk110.quicksetting.baseband/**}`, and `Project/.summary/baseband-takeover/SESSION_SUMMARY.md` (on Termux side; `~/.summary` does not exist).
- Repo was not modified: worktree wt-45 is clean at snapshot 7515683 with zero commits. `Project/PLK110-denial/notes/baseband-script-audit.md` was therefore NOT created (read-only discipline); its full proposed body is this report.
- Observed live state (read-only): inside container no `qmi_wds_hold` helper, no `last-takeover-state.env`, no `eth0`/`plkbr0` veth, no rule 12001; `plk110-statusd.py` running (PID 368); Termux airplane helper not running; Termux `~/.local/bin/plk110-bb.sh` absent (only `plk110-airplane-helper.py` exists).

### 1. Architecture

Entry points:
- Desktop entry `/home/<user>/Desktop/plk110-net-switch.desktop:7` runs `konsole -e sudo -n /usr/local/bin/plk110-net-ui`; sudoers `/etc/sudoers.d/plk110-net:1` allows `<user> ALL=(root) NOPASSWD: /usr/local/bin/plk110-net-ui`.
- Plasma Mobile QuickSettings tile `plasma/.../contents/ui/main.qml` polls `http://127.0.0.1:17820/status` every 5s (main.qml:34-63), tap runs the same `konsole -e sudo -n /usr/local/bin/plk110-net-ui` (main.qml:53-55), displays status from `plk110-status/plk110-statusd.py`.
- `/usr/local/bin/plk110-net-ui` is byte-identical (sha256 5e847d81...) to `baseband/plk110-net-ui.sh`. It checks for a running helper by substring match on `/proc/*/cmdline` (net-ui:7-15); if found runs `bash /home/<user>/.../plk110-bb.sh off` (net-ui:30), else `bash .../plk110-bb.sh take-now` (net-ui:37), then waits for Enter (net-ui:17-20).

Control chain:
- `plk110-bb.sh` ("bb", symlinked `/usr/local/bin/bb`): dispatcher at bb:491-508; detects container by `/run/droidspaces` or presence of `$CONTAINER_BASE/plk110-baseband-try.sh` (bb:14,22-26). On Termux it re-execs itself with `su -c` (bb:35-48); in container with `sudo`.
- `bb take-now` -> `plk110-takeover-immediate.sh` (immediate): guard + DMS low-power + retry loop; calls `plk110-baseband-try.sh` (try) with `WAIT_SECS=0`.
- `bb take` -> `plk110-baseband-try.sh` directly (try has auto-airplane behavior when Android helper is reachable, otherwise 10s wait).
- `plk110-baseband-try.sh` drives: `qmicli -d qrtr://0` for DMS/NAS queries and mode; `qmi_wds_hold` (C/libqmi/glib/libqrtr binary, built from qmi_wds_hold.c) for a single persistent WDS session: allocate client -> optional bind mux -> start-network -> get-current-settings -> hold connection until SIGTERM/SIGINT, then stop-network + release client; `ip` for rmnet_data1 address/table 1016 routes/rule pref 12001 and IPv6 sysctl/routes; `ping`/`curl` connectivity; `plk110-android-bridge.sh` to give Android network back; writes `last-takeover-state.env` on success.
- Android airplane/data control: `plk110-android-ctl.sh` curls `http://127.0.0.1:17821`; Termux side runs root Python `android-helper/plk110-airplane-helper.py` listening on `127.0.0.1:17821` (shared netns), executing `cmd connectivity airplane-mode enable|disable` / `settings` fallback, plus `svc data enable` / `svc wifi enable` when disabling airplane (helper.py:26-36,48-69). Setup script downloads it over `http://127.0.0.1:18080` and starts it with nohup (setup.sh:4,23); it is not supervised/auto-started after reboot.
- Android virtual ethernet: `plk110-android-bridge.sh` creates veth `eth0` (Android side) <-> `plkbr0` (container side, 192.168.77.1/24), starts dnsmasq DHCP range .50-.100 + DNS upstream 223.5.5.5/114.114.114.114 on plkbr0 (bridge:45-113); Android EthernetTracker picks up eth0 as default network and Android traffic leaves via the container WDS data path using existing rule 12001/table 1016.
- Status exporter: `plk110-status/plk110-statusd.py` (systemd user unit `~/.config/systemd/user/plk110-bb-status.service`, currently running) reads helper via argv0 basename, qmicli DMS/NAS, rmnet_data1 address, ping, serving JSON on 127.0.0.1:17820 (statusd:17-25,48-63,113-174).

Environment facts (from README:7-14, SESSION_SUMMARY:5-15 and live checks):
- MeowBuntu Ubuntu 26.04 runs with shared netns (Android rmnet interfaces and veth visible to both) but separate PID namespace (inside container PID 1 is systemd; Termux cannot see container processes).
- qmicli/libqmi-utils, libmbim-utils, libqrtr1, qrtr-tools, dnsmasq, python3, curl, iproute2, konsole, Plasma Mobile present; ModemManager absent (deliberately); NetworkManager inactive; wpasupplicant/qrtr-ns disabled; Android qcrilNrd/rild/ipacm are NOT stopped.
- Device baseband: PLK110 SM8850; APN 3GNET/profile 1; default mux 2 -> rmnet_data1; route table 1016; temp rule pref 12001 iif lo lookup 1016. Known-success bind combo: mux=2 ep_iface=1 ep_type=4(embedded) client_type=1(tethered), tried first in CANDIDATE_SPECS (try:364, RESULTS:22-31).

### 2. What `take-now` actually does

1. `plk110-net-ui` detects no helper -> runs `plk110-bb.sh take-now` (net-ui:33-38) -> `plk110-takeover-immediate.sh` via exec (bb:206-216).
2. immediate requires root (self-sudo, immediate:16-18); `MAX_ATTEMPTS=2`, `POST_REG_WAIT=0`, `REG_POLL_INTERVAL=0.5`, QMI_DEV=qrtr://0 (immediate:9-12).
3. Loop (immediate:50-87):
   - If any qmi_wds_hold process (argv0 basename) exists, prints already-taken-over and exits 0 (immediate:20-31,51-55).
   - Guard unless `FORCE_TAKEOVER=1`: if current DMS mode is `online` AND `ip -4 route show table all` has a default route on an rmnet device (immediate:56-57):
     - If Android helper is reachable: calls `android_ctl_on` (airplane-mode enable), waits up to 15s for DMS mode != online; if still online, logs "flight mode ineffective, cancel" and exits 3 (immediate:58-68).
     - Otherwise: refuses with exit 3 and instructs user to open Android airplane mode first or set `FORCE_TAKEOVER=1` (immediate:69-74).
   - `take_down_mode`: if DMS mode online, sets `--dms-set-operating-mode=low-power` and sleeps 1s; otherwise logs and continues (immediate:38-48,77).
   - Runs `plk110-baseband-try.sh` with `WAIT_SECS=0`, `POST_REG_WAIT=0`, `REG_POLL_INTERVAL=0.5` (immediate:78). On success exit 0; otherwise retry after 1s; after 2 failures exit 1.
4. Inside `plk110-baseband-try.sh`:
   - Root required; checks qmicli/ip/ping/curl/timeout exist; logs to `baseband/logs/baseband-try-<timestamp>.log` (try:8-32,68,183-190).
   - Auto-airplane block (auto mode default): if `AUTO_AIRPLANE=1` and Android helper available and DMS mode online, calls `android_ctl_on` and waits up to 15s for mode != online; sets `AUTO_AIRPLANE_USED=1` and `WAIT_SECS=0` (try:30,195-211). Otherwise prompts user to enable airplane mode and sleeps 10s (try:212-215).
   - Step [1/4]: reads DMS mode. If mode is still `online`, aborts with "cancel, no modem/route/interface changes", sets `ATTEMPTED=0` and exits 2 (try:220-231) — note it does NOT turn airplane off (defect).
   - Otherwise sets DMS online (try:233-237); reads NAS system selection preference and if no 5gnr tries `--nas-set-system-selection-preference="5gnr,lte,automatic"` (try:239-245); polls NAS serving system up to 12x0.5s for registration=registered and PS=attached, records NR presence (try:247-265); sleeps `POST_REG_WAIT` (0 for take-now); logs WDS packet service status/autoconnect (try:266-271).
   - Step [2/4]: launches `qmi_wds_hold` as detached child (setsid, PLK110_IP_FAMILY optional) over candidate specs `CANDIDATE_SPECS` default "2 1 4 1;2 0 4 1;2 0 4 255;2 0 3 1;2 0 2 1;2 0 5 1;1 0 4 1;3 0 4 1;4 0 4 1;0 0 4 1" (mode bind, profile 1, HELPER_APN empty by default); if all fail, tries nobind profile1 empty APN / profile1 APN 3GNET / profile0 APN 3GNET (try:293-390). Helper does allocate WDS CID, optional bind mux/data port, start-network (default omits IP Family Preference TLV; profile index 1, APN if given), waits 6s, get-current-settings, writes key=value result file and stays resident holding PDH until signal (qmi_wds_hold.c:148-170,185-214,231-326,467-547,761-795). If IPv4 address is missing/0.0.0.0 the candidate is abandoned and helper killed (try:339-356). If no candidate succeeds, logs takeover failure and exits 1 -> trap cleanup (try:392-395).
   - Step [3/4]: with IPv4 ADDR/PREFIX from QMI (or existing iface addr fallback), sets iface up; `ip -4 addr replace NEW_ADDR/PREFIX dev IFACE` (records ORIG_ADDR); derives gateway from QMI/original route/network+1; replaces network route and default via GW in table 1016 (try:397-448).
   - IPv6: sets `disable_ipv6=0` if writable, saving original (try:450-459); optional RA path only with PLK110_USE_RA=1 (try:461-487); if QMI returned IPv6, replaces v6 addr, network route + default in table 1016, adds pref 12001 v6 rule if absent (try:489-521).
   - Ensures route to 223.5.5.5 hits IFACE; if not, adds IPv4 rule pref 12001 iif lo lookup 1016 (try:523-528).
   - Step [4/4]: 5 rounds of ping -4/curl -4 to 223.5.5.5 (1s apart); PASS>=3 required by default; optional ping6 diagnostic (try:530-550).
   - On success: writes last-takeover-state.env (DATE, IFACE, ADDR, PREFIX, GATEWAY, ROUTE_TABLE, WDS_CID, PDH, HELPER_PID, DNS*, MTU, IPV6*, ORIG_MODE), keeps helper running, runs `plk110-android-bridge.sh up` to create veth+dnsmasq so Android regains connectivity (try:552-584). On failure: cleanup_takeover (below) and exit 1 with prompt to close airplane mode (try:585-590).
5. cleanup_takeover / EXIT trap (try:89-181): SIGTERM helper, wait up to 10s, then SIGKILL; delete rule 12001 if added; restore original default/connected routes then delete new route if ROUTE_CHANGED=1; delete new IPv4 addr and restore ORIG_ADDR if ADDR_CHANGED=1; bridge down; delete IPv6 rule/route/addr if tracked; restore disable_ipv6; restore ORIG_MODE unless original low-power and an Android rmnet default route exists (then keep online); if AUTO_AIRPLANE_USED and KEEP_AIRPLANE!=1 and helper available, call android_ctl_off. Trap skips cleanup after success (KEEP_STATE=1) or early exit.

### 3. What `off` actually does

`plk110-net-ui` sees helper -> `plk110-bb.sh off` (net-ui:24-31) -> `cmd_release` (bb:232-350):
1. Loads `last-takeover-state.env` if present into ADDR/PREFIX/GATEWAY/IFACE/ROUTE_TABLE(default 1016)/ORIG_MODE/IPV6ADDR/IPV6PREFIX/IPV6GW (bb:233-248).
2. Finds `qmi_wds_hold` via argv0 basename and sends SIGTERM, waits up to 10s, then SIGKILL if still alive (bb:252-270). Helper SIGTERM handler sends stop-network(PDH) then release client (qmi_wds_hold.c:549-597,791-808; each QMI timeout 20s).
3. Runs `plk110-android-bridge.sh down`: kills dnsmasq matching plkbr0, deletes eth0, removes pid/lease files (bb:272-276; bridge:115-136).
4. Deletes IPv4 and IPv6 rule pref 12001 iif lo lookup TABLE if present; deletes IPv6 default route via state gw, deletes IPv6 addr from state (bb:278-291).
5. Deletes IPv4 default route via state gw, deletes state addr, flushes table 1016; if no state file, skips address/route cleanup to avoid deleting Android config (bb:293-303).
6. If container and qmicli present and ORIG_MODE known, sets DMS mode back to ORIG_MODE (bb:305-309).
7. Unless KEEP_AIRPLANE=1: if Android helper available calls android_ctl_off (airplane off + svc data/wifi enable); else tries android airplane_off via cmd/settings/am; else prints manual instruction (bb:311-325). If helper off succeeded and mode != online, sleeps 2s and sets DMS online (bb:327-336).
8. Removes state file; polls ping 223.5.5.5 up to 30s; prints result/warning (bb:338-349).

Related:
- `bb rescue` (bb:364-489): stronger cleanup loop: kills helpers (10s then SIGKILL), bridge down, deletes pref 12001 rules 5x, state-file driven cleanup WITHOUT state file does not touch rmnet; ensures DMS online; closes airplane via helper or settings/cmd; sets online if helper off; waits up to 30s, prints residual counts (helper / 12001 / eth0). README:125 says 20s, actual 30s.
- `bb switch` (bb:352-362): if helper present -> release, else -> take-now (root via dispatcher).
- `bb status` (bb:138-191): helper, DMS mode, Android helper availability, airplane state, rmnet_data1 addr, table 1016 routes, IPv6 addr/rule, rule 12001, bridge status, ping, state file.
- `bb bridge up|down|status` delegates to plk110-android-bridge.sh (bb:218-230).

### 4. Dependencies and assumptions

- Hardcoded paths/user: container base `/home/<user>/Project/PLK110-drm-takeover/baseband` (bb:14, try:8-13), user `<user>` in sudoers/desktop/user service, `/usr/local/bin/plk110-net-ui`.
- Interface/route constants: `rmnet_data1` default, `mux 2`, `route table 1016`, `rule pref 12001`, `APN 3GNET`, `profile 1`, `ping/HTTP target 223.5.5.5`, veth names `eth0`/`plkbr0`, subnet 192.168.77.0/24, dnsmasq at `/usr/sbin/dnsmasq`, pid/lease in `/run`.
- Binaries/libs: bash, qmicli/libqmi + libqrtr + glib/gio (qmi_wds_hold), iproute2, python3, curl, ping, timeout, setsid, dnsmasq, konsole, systemd user session; Termux side python3 root helper + curl/wget.
- Shared netns with Android and shared QRTR/QMI device; Android RIL stays alive and can reclaim/compete; separate PID namespace means Termux cannot inspect/kill container helper.
- Root required for ip addr/route/rule, qmicli DMS set, helper; sudoers grants narrow NOPASSWD wrapper only.

### 5. Risks and defects (ranked; all filed as tower.finding)

P1 / high:
1. `PLK110_IP_FAMILY=ipv6` is still accepted by qmi_wds_hold.c:236-249 and raw path :394-396, although RESULTS.md:157-162 documents two blackscreen/reboot crashes with explicit unspecified/ipv6 family overrides and claims the guard only allows default/omit/ipv4. A caller can still pass ipv6 via env or CANDIDATE_SPECS 5th field (try:300,370). Fix: restrict to unset/omit/default/ipv4 only, reject ipv6 in both paths, fix docs.
2. Privilege escalation: sudo NOPASSWD wrapper is root-owned, but it executes `plk110-bb.sh` and the chain sources/execs scripts and `qmi_wds_hold` binary all owned/writable by Aska (verified ls: Aska:Aska 775/664). Any Aska process can edit them and gain container root via the wrapper. Fix: move code to root-owned dir / root-owned copies, only exec root-owned files, no sourcing user-writable files as root.
3. Termux-side `bb off/rescue/status/switch` cannot operate on a live container takeover: separate PID namespace (helper invisible), CONTAINER_BASE and STATE_FILE absent, android-ctl/bridge absent, qmicli absent. `bb off` thus finds no helper/state, skips route/addr/mode/bridge cleanup and only deletes rule 12001 and toggles airplane; `bb switch` fails to take over (IN_CONTAINER=0). README:60 overstates Termux capability. Fix: delegate to container via `droidspaces run --` or authenticated endpoint, or reject outside container; update docs/installer.

Medium:
4. Early-abort leaves Android airplane mode ON: with helper online, try.sh opens airplane then if modem stays online >15s exits 2 with ATTEMPTED=0 (cleanup skipped, so android_ctl_off never runs); immediate.sh exits 3 after 15s without turning airplane off (try:195-231; immediate:58-68). User can be left offline with no takeover. Fix: restore airplane on every early exit unless KEEP_AIRPLANE=1.
5. Unauthenticated localhost HTTP control as root: root Python helper on 127.0.0.1:17821 (airplane-helper.py:9-10,48-69) accepts unauthenticated GET /airplane?enable=0|1 and executes shell commands (shell=True, helper.py:13-18,26-36) with svc data/wifi enable. Shared netns exposes 127.0.0.1 to container and local Android processes. Not auto-started after reboot and currently not running. Fix: token/socket auth, avoid shell=True, supervised startup.
6. Bridge/lifecycle edge cases: bridge_up reuses any pre-existing eth0 without verifying plkbr0 peer and bridge_down unconditionally deletes eth0 (bridge:57-65,127-134); helper stop waits only 10s before SIGKILL vs 20s stop-network + 20s release QMI timeouts (try:98-105; bb:259-267; qmi_wds_hold.c:571,592-593); rollback deletes IPv6 network route only if V6_ROUTE_CHANGED and never restores pre-existing IPv6 addr; net-ui helper detection matches substring while bb/statusd use argv0 basename. Fix: unique veth/ownership checks, wait >25s graceful, track/restore all v6 state, unify detection.

Other observations / doc drift (low):
- README:44 and bb help say `bb take` waits 10s after prompt, but when Android helper is online it auto-enables airplane and sets WAIT_SECS=0 (try:195-211); README:68-71 says desktop runs `bb take`, actual net-ui runs take-now (net-ui:37); README:125 says rescue waits 20s, actual 30s; README:60 Termux off claim; RESULTS:160 says family guard only allows omit/ipv4 while code allows ipv6; README:52/59 Termux install claims but `~/.local/bin/plk110-bb.sh` absent and `/sdcard/Download` likely unmounted after reboot (README:128).
- QuickSettings tile sets `enabled: active` (main.qml:32), so when not in takeover the tile may be non-interactive; README says tap opens switch. Needs UI live check.
- `plk110-statusd.py` runs qmicli DMS/NAS read-only every 5s even while Android owns modem (statusd:113-137); observed running PID 368. Low risk but extra concurrent QMI traffic.
- Default takeover path remains IPv4-only; dual-stack was not solved (RESULTS:69-82,84-98,148-155,164-181,183-196). Android uses two Start Network requests + RA/SLAAC; helper currently sends one default-family request. IPv6 override experiments caused crashes and were stopped.
- No lock/flock around take/off/switch/status; rapid double-click or UI/CLI concurrency can race (e.g., two take-now before helper appears, or off during take).
- `plk110-baseband-try.sh`/immediate write logs under baseband/logs; no rotation (logs dir ~2.6MB many files).
- `plk110-android-ctl.sh` client relies on curl and helper; if helper is down, take-now refuses when Android active (safe fallback); current reboot state has helper not running.

### 6. Offline work / improvements that can be done without running baseband

1. Fix safety guard in qmi_wds_hold.c: reject PLK110_IP_FAMILY=ipv6 (and any non-default/omit/ipv4) in both start_network_sync and raw_start_network_sync; update RESULTS/README; static compile/syntax checks only (no execution). Add a unit-style check that parses env strings without opening QRTR.
2. Harden privilege boundary: move baseband scripts + qmi_wds_hold binary into root-owned directory (e.g. /opt/plk110-baseband or root-owned copies), make /usr/local/bin/plk110-net-ui exec only root-owned files, avoid sourcing Aska-writable files as root; update installer/README. Verify ownership/permissions offline.
3. Repair Termux-side commands or make them explicitly refuse: delegate Termux `bb off/rescue/status` to `droidspaces run -- bash .../plk110-bb.sh ...` (read-only status can remain), or add container-detection that rejects destructive commands outside container; fix installer to locate shared script after /storage mount; update README.
4. Fix early-exit airplane restoration in try.sh and immediate.sh: track airplane toggled by script and call android_ctl_off on every non-success exit (unless KEEP_AIRPLANE=1); unify the two scripts' guard/abort logic.
5. Improve cleanup robustness: raise graceful helper stop wait to >25s before SIGKILL; restore/cleanup all IPv6 state (network route, pre-existing addr, disable_ipv6); snapshot/restore both IPv4/IPv6; add flock lockfile around take/off/switch; add explicit dry-run mode that prints commands without executing (useful for future tests).
6. Harden bridge and helper: unique veth name or verify peer before reuse, only delete interfaces created by us; unify helper detection to argv0 basename everywhere; authenticate airplane helper (token/Unix socket/uid check), remove shell=True, add supervised restart/health check and reboot handling.
7. Add docs alignment and offline checks: shellcheck bash scripts, compile qmi_wds_hold.c with warnings, check QML enabled behavior, README/help updates, warning that explicit IP-family overrides are dangerous and IPv6 is unsupported in takeover.
8. Optional: statusd gating (skip qmicli NAS while low-power/Android takeover) and log rotation; no device execution required to implement.

### 7. Requires user's live test

- End-to-end desktop/QuickSettings/sudo flow: take-now from Android online -> helper auto airplane -> low-power -> registration/NR -> IPv4 data -> bridge up -> Android network; then off -> helper stop -> bridge down -> airplane off -> Android data recovery; verify QuickSettings tile tap works given `enabled: active`.
- Airplane helper lifecycle: currently not running after reboot; confirm Termux root helper start, /status, and whether reboot/auto-start is desired; test helper-unavailable path (immediate must refuse with exit 3 and user manually opens airplane mode).
- Early-abort edge case: helper toggles airplane but modem stays online >15s; confirm airplane is restored (after fix) and Android network recovers.
- Termux-side commands after any fix: verify delegated `bb off/rescue` actually tears down helper/bridge and restores Android; test with a real takeover (or controlled state) only after code fixes.
- Helper stop timing: confirm graceful stop-network/release completes and Android recovers; test SIGTERM delay behavior.
- IPv6/dual-stack: must remain untested until explicit safety decision (previous crashes with unspecified/ipv6; any test needs single controlled attempt + reboot/recovery plan). Confirm whether IPv4-only takeover is acceptable or RIL-compatible dual-request approach is researched offline.
- Bridge eth0 ownership scenario if USB ethernet/gadget is used concurrently; test statusd long-running read-only QMI impact if desired.

### 8. Key evidence map

- Desktop/sudo: plk110-net-switch.desktop:7; /etc/sudoers.d/plk110-net:1; net-ui:5,7-15,24-39.
- Entry/guard/retry: bb:193-216,491-508; immediate:9-12,16-18,20-31,38-48,50-87.
- Try takeover flow: try:30-32,68,89-181,183-190,195-231,233-271,293-390,397-448,450-521,523-550,552-590.
- QMI helper: qmi_wds_hold.c:148-170,185-214,231-326,388-449,467-547,549-597,618-810; guard 236-249/394-396.
- Release/rescue/status: bb:138-191,232-350,352-362,364-489.
- Bridge: bridge:45-113,115-136,138-157.
- Android helper: android-ctl.sh:3,5-22; airplane-helper.py:9-10,13-18,21-36,48-69; setup.sh:4,23; observed helper not running.
- Status/UI: statusd.py:17-25,38-63,66-137,159-174; main.qml:8-32,34-63; statusd PID 368 observed.
- Historical evidence: README:7-14,16-34,37-60,62-73,75-88,90-97,99-108,110-114,116-128; RESULTS:14-31,48-53,55-59,61-67,69-82,84-98,100-105,107-119,121-134,136-140,142-146,148-162,164-181,183-196; SESSION_SUMMARY:5-15,17-27,31-34.

### 9. Open questions / caveats

- Mission context said produce `notes/baseband-script-audit.md`, but read-only discipline forbids modifying the repo (zero commits). This report body is the intended note content; tower/human should commit it under Project/PLK110-denial/notes/baseband-script-audit.md if desired.
- Whether `plk110-net-ui` QuickSettings/desktop should confirm before toggling airplane/takeover is a UX decision; currently one tap immediately toggles.
- Whether Termux helper auto-start and authenticated control is in scope; currently security relies on root-only file and loopback.
- IPv6 dual-stack feasibility remains unresolved (RESULTS:183-196); no safe live test recommended without explicit approval.
- No task checkboxes were recorded in M45; no blockers. No unread inbox messages at completion.

---

## Part 3：dmail IMS/VoNR 移植——0029 候选补丁（原 notes/dmail-ims-vonr.md）

日期：2026-12-27

> **时效更新（2026-12-28 M60 / 2026-12-29 M98）**：`0029` 已不再是“候选补丁”。它已在 phonewave `main`（`a111eae`）上干净 `git am` 生成提交 `392bb92`，并已包含在 `phonewave-main` 的 `infiniti-main`（`8b505d8`，含 9 个候选补丁）中；`cargo test` 213 passed / 0 failed，`cargo fmt --check` 通过。评审发现的风险以 [`baseband-offline-prep.md`](baseband-offline-prep.md) §1/§2.2 为准：**P1** IMS 注册期间强制 data-centric 可能卡住 VoLTE 注册（DESIGN 仍称 data-centric 不请求 bearer）；**P1** `PS_ONLY` 移除 CS fallback/CS 语音，影响紧急呼叫与 IMS 失败场景；**P2** 动态 WDS/多 bearer 未真机验证等。下文 Part 3 正文（含基线 `eb8a16e` 与“部署前先应用 0029”的清单）为 M50 时点的离线记录，保留作证据。

范围：纯离线移植与验证，不推送、不改共享 phonewave 树、不接触真机。基线为 WSL
`$WORKSPACE/phonewave` 本地 `main` HEAD
`eb8a16e45bdb31b9ed2b04bc607d8cf63891a3ee`（`infiniti: include VPU firmware in boot tail`），
所有实验在 `$WORKSPACE/tmp-m50/` 的临时克隆与副本中进行；共享工作树
（13 项未提交 WIP）仅作只读 `git apply --check` 兼容性检查。

产物：
- `patches/0029-phonewave-dmail-ims-vonr.patch`
  - sha256：`228304082eaab789e1f34f0b4a5467487f093910e3eb3f2c2c3712b23f4fab2e`
  - 2901 行 / 116046 字节；单提交格式，修改 6 个文件，`2219 insertions(+), 160 deletions(-)`
  - 改动路径仅限 `services/modem/dmail/{DESIGN.md,src/bin/dmailctl.rs,src/daemon.rs,src/data.rs,src/ims.rs,src/network.rs}`
- 来源：`https://gh-proxy.com/https://github.com/Akenari011/phonewave.git`（临时克隆，未改远端）。

### 1. 结论摘要

| 项 | 结果 |
| --- | --- |
| 目标分支获取 | ✅ 通过 gh-proxy 克隆，抓取 `bixi-dmail-{66,68,71,73,74,75,77,83,84,85,86-dsds,87-dsds}` |
| 补丁在干净 `eb8a16e` 上 `git apply --check` | ✅ rc=0（副本 `verify-base`） |
| 补丁在干净 `eb8a16e` 上 `git am` | ✅ rc=0，生成提交 `643eb71`；应用后 `services/modem/dmail` 与临时移植树逐字节一致 |
| 共享 WIP 工作树 `git apply --check` | ✅ rc=0（WIP 未触及 dmail 文件） |
| `cargo test`（WSL，cargo/rustc 1.99.1） | ✅ 199 passed / 0 failed（lib 199；两个 bin 与 doc 各 0 tests） |
| `cargo fmt --check` | ✅ 通过（对 `ims.rs` 运行 rustfmt 后重跑） |
| bixi 专属路径/引用 | ✅ 补丁正文 0 处（已移除原注释中的设备名提及） |
| 真机验证 | ⏳ 未执行，见 §6 清单 |

### 2. 来源提交与取舍

Akenari011 的分支基于上游 `452024e`（2026-12-17），我们的 `eb8a16e`（2026-12-24）在其后包含上游
`31f0e0a`（QMAPv4/v5）、`90e1c00`（锁屏消息库）、`39c3d3b`/`5bc8843`（GNSS）等提交。目标文件的重叠只有
`ims.rs`/`data.rs`/`dmailctl.rs` 的 QMAPv4 参数，以及 `daemon.rs` 的其余上下文；`daemon.rs`/`network.rs`
的语音偏好 API 仍为旧的两元组版本（尚未包含 Akenari 的 `1ba36b0` 网络/NSA 报告重构）。

#### 2.1 已纳入（最终压缩为一个候选提交）

| 原始提交 | 所在分支/位置 | 内容 | 移植处理 |
| --- | --- | --- | --- |
| `0384237` | bixi-dmail-66 及之后（作为祖先） | `configure()` 改用 `VOICE_PS_PREFERRED` | 干净应用 |
| `fce621c` | bixi-dmail-66 及之后 | `hold_voice_preference()` 保留 `VOICE_PS_PREFERRED` | 干净应用（后续被 `a848fbf` 重构） |
| `5cc1f3f` | bixi-dmail-68 | NAS `SERVICE_DOMAIN_PS_ONLY`（TLV 0x18=1）、`VoicePreference`、dmailctl/DESIGN | 手动适配到旧 `network.rs`/`daemon.rs`（见 §3） |
| `3e76986` | bixi-dmail-71 | IMSA 0x0020 状态查询、0x0023 TLV 0x11 注册/回退 TLV 0x01、0x0024 语音/SMS 服务订阅、DCM 日志 | 干净应用 |
| `b8b5eb6` | bixi-dmail-72 | IPv6 拒绝原因/req_id/DCM/IMSA TLV 形状日志，`tlv_shapes()` | 纳入（`9abf71d` 依赖其辅助函数；任务列表未单列） |
| `9abf71d` | bixi-dmail-73 | HELLO_REPLY 1.5s 超时后发送 properties 回退、DCM 0x23 摘要 | 干净应用 |
| `b5534a7` | bixi-dmail-74 | 按 req_id（4 字节 token）多并发 IMS bearer，独立 mux/WDS 客户端 | 干净应用 |
| `cddfbcf` | bixi-dmail-75 | WDS internal 235 时改用显式 APN 重试一次 | 干净应用 |
| `fd73f2a` | bixi-dmail-77 | 复用仍活跃的重复 IMS 激活（token+完整 TLV 相同，忽略 txn） | 干净应用 |
| `ba70e74` | bixi-dmail-83 | WDS internal 236 共享活跃 bearer、引用计数租约、多租约失活广播 | 干净应用 |
| `a848fbf` | bixi-dmail-84 | IMS 注册中保持 `DATA_CENTRIC`、2s 去抖、alias 复用修复、WDA/P-CSCF 日志 | 与 `5cc1f3f` 合并手动适配（见 §3） |
| `c5f4bc4` | bixi-dmail-85 | 动态 WDS 3GPP IMS profile 发现（APN=`ims`），无匹配/235 回退 APN-only | 干净应用 |
| `c7e4870` | bixi-dmail-87-dsds | 注册/bearer 丢失后 20/60/180s 重建 IMS 会话、跨 IP family 236 共享 | 仅 `run()` 中 `Ims::open(..., qmap)` 一处冲突，已保留 qmap |

#### 2.2 部分纳入 / 排除（含原因）

| 提交/分支 | 处理 | 原因 |
| --- | --- | --- |
| `1ba36b0`（bixi-dmail-66 头）`dmail: report serving radios and NSA availability separately` | **部分纳入**：仅移植语音偏好辅助子集（`wanted_voice_preference`、`usage_name`、`voice_domain_name`、`parse_voice_preference`、`voice_preference_request` 等，供 `5cc1f3f` 使用）；其 radio/NSA 报告（`radio_names`、`Nr5g`、`Shown`、`shown_network`、system-info 订阅、dmailctl `network_line` 改动）未纳入 | 属于独立的 Radio/NSA 诊断功能，非本次 IMS/VoNR 任务必需；保留可降低与上游当前 `network.rs` 的冲突面 |
| `23d61cf`（`0384237` 父提交，bixi-dmail-66 祖先）`decode non-UTF-8 PLMN names + NR5G signal TLV 0x17` | 排除 | 与 IMS/VoNR 无关的网络名/信号解析；`0384237`/`fce621c` 在其上仍可干净应用，不需要它 |
| `08ed627`（bixi-dmail-86-dsds）`Phase 1 DSDS` | 排除 | 双卡 DSDS 大幅改动（daemon/bus/sim/sms/voice 等 7 文件 1170+ 行）；`c7e4870` 仅改 `ims.rs`，不依赖它，已验证可独立应用 |
| 远端 `bixi-dmail-88/89/90`、`bixi-dmail-fix`、`upstream-dmail-ims-5gsa` | 排除 | 不在任务指定分支范围；`upstream-dmail-ims-5gsa`（`3823ce0`）是另一条基于更新上游的后续分支，未纳入，避免范围扩大 |

### 3. 冲突与适配

1. **QMAPv4/v5 兼容**：`eb8a16e` 的 `ims::run`/`Ims::open`/`Link::create`、`data::set_format`、`dmailctl data_up`
   带 `Qmap` 参数。`a848fbf` 的 `data.rs` 日志改动保留了 `match qmap` 的聚合选择与 `set_format(..., qmap, ...)`
   签名，仅把 `wda.call` 的返回用于解析 `DataFormat` 并记录 `WDA data format negotiated`；`c7e4870` 与
   `run()` 的唯一冲突按保留 `qmap` 解决。`ims.rs` 的 `Qmap` 导入/`Link::create(parent, qmap)`/`rmnet_flags(qmap)`
   保持原样。
2. **`network.rs` / `daemon.rs` 旧 API 适配**：未拉取 `1ba36b0` 的整份 network 重构，因此在原 `network.rs`
   上新增 `VOICE_CS_ONLY`/`VOICE_PS_ONLY`、`SERVICE_DOMAIN_*`、`VoicePreference`、`wanted_voice_preference`
   （参数语义为 IMS 是否已注册：仅注册后 voice-centric；未注册/注册中 data-centric）、`usage_name`/
   `voice_domain_name`/`service_domain_name`/`voice_preference_text`、`parse_voice_preference`（读取
   TLV 0x18 service domain）、`voice_preference_request`（service domain 未设时默认 PS_ONLY）、
   `set_voice_preference(&VoicePreference)`；并补上对应单元测试。
3. **`daemon.rs`**：`configure()` 用 `wanted_voice_preference(false)` 并记录偏好日志；`Life` 增加
   `voice_pref_sent: Option<(Instant, network::VoicePreference)>`；新增 `VOICE_PREF_DEBOUNCE`、
   `voice_preference_for_ims()`、`should_send_voice_preference()`；`hold_voice_preference()` 改为 `&mut self`，
   在 IMS 注册中保持 data-centric、仅在 `Registration::Registered` 时 voice-centric，并做 2s 去抖；未引入
   `1ba36b0` 的 `shown` 字段与 radio/NSA 测试。补充两项单元测试。
4. **`dmailctl.rs`**：`status` 与 `volte on/off` 改用 `VoicePreference` 文本输出（含 service domain），
   保留原 `shown_technology`/`network_line` 输出不变。
5. **`DESIGN.md`**：Boot 第 4 步与 VoLTE 章节更新为 PS preferred + PS-only service domain、
   DATA_CENTRIC while registering、WDS profile 发现/APN 回退、多 bearer/别名租约、236 共享与 20/60/180s 重建
   行为；代码注释中删去设备名日期标注，保持通用。
6. **格式**：原系列 `ims.rs` 未完全 rustfmt；对 `ims.rs` 运行 `cargo fmt` 后 `cargo fmt --check` 通过。
7. **未改动**：未修改共享 phonewave/repo，未改 `patches/README.md`（超出本任务允许改动的两个文件范围），
   未 push，未触碰真机。

### 4. 行为变更与风险

- **PS_ONLY service domain（TLV 0x18=1）**：每次 `SetSystemSelectionPreference` 都会带 PS only，抑制
  5G SA/NSA 回落到 LTE；代价是**移除 CS fallback/CS 语音能力**。在无 VoLTE/IMS 或 IMS 注册失败时，
  CS 语音、紧急呼叫及依赖 CS 域的网络行为可能失败；若某些 modem 拒绝 TLV 0x18，`configure()` 会把
  `voice preference` 当作错误返回并影响启动。真机必须优先验证开机与呼入/呼出/紧急呼叫路径。
- **IMS 注册中保持 DATA_CENTRIC**：`a848fbf` 基于 bixi 观察将 `Registering` 也设为 data-centric 以阻止
  SA→LTE 回落；旧版 DESIGN 曾记录部分 modem 只有 voice-centric 才会请求 IMS bearer。若 PLK110 的
  modem 在 data-centric 下不请求 bearer，注册可能停滞；需对比验证（必要时把 `voice_preference_for_ims`
  条件改回 `ims != Off`）。
- **动态 WDS IMS profile 发现**：不再硬编码 profile 2；查询 Profile List/Settings（只读）按 APN `ims`
  匹配，找不到或遇到 internal 235 时退到 APN-only。若特定 modem 的 Profile List 响应结构不符预期，
  会退化为 APN-only；可能影响要求 profile TLV 的 modem。日志会打印各 3GPP profile 与最终 mode。
- **多 bearer / mux 池**：mux 池为 3、5..12（避开 data mux 1 与 link-local mux 4），最多 9 个并发；
  按 4 字节 req_id 管理租约。236 共享优先同 IP family，两个 family 均失败后跨 family 兜底；租约释放/
  bearer 掉线会向所有 lease 发送 down indication。若 modem 的 req_id 语义或 236 行为不同，可能出现
  误复用/共享或 bearer 生命周期异常，需用多通话/多 PDN 场景验证。
- **重复激活复用**：要求 4 字节 token、完整请求 TLV 相同（忽略 txn）且 WDS 查询到的地址与启动时一致
  且非 unspecified；否则重新建 bearer。验证 modem 是否在重复激活时改变 TLV。
- **2s 偏好去抖**：同值写入 2s 内被抑制；若 modem 在 2s 内连续载入 carrier profile 并反复改偏好，
  最坏延迟 2s 才纠正。
- **IMS 重建退避**：注册丢失且无 bearer 时按 20→60→180s（封顶）重建，重建前 settle 2s；恢复注册会
  重置退避。可能比旧版 60s 固定重试更频繁或更慢，需观察对 modem/网络注册信令的影响。
- **日志**：新增 IMSA/DCM/WDS/WDA/bearer P-CSCF/DNS/req_id/APN 输出，便于真机排查，但日志量明显增加，
  且包含网络地址（P-CSCF/DNS）与 APN；不包含鉴权密钥。
- **未纳入项**：PLMN 非 UTF-8 名称与 NR5G 信号 TLV、serving radios/NSA 状态日志、DSDS 均不在补丁内；
  真机若观察到 5G 回落，只能依靠本补丁已有的 IMSA/DCM/WDS 日志判断。

### 5. 编译与测试证据

WSL：`cargo 1.99.1` / `rustc 1.99.1`（`$HOME/.cargo/bin`）；
临时克隆 `$WORKSPACE/tmp-m50/akenari-phonewave`，移植分支基于 `eb8a16e`：

```sh
# 首次 cargo test 会从配置的 ustc 镜像拉取缺失 crate，之后编译成功
cargo test                 # lib: 199 passed; 0 failed; bin 0 tests x2; doc 0 tests
cargo fmt --check          # rc=0
```

应用性验证（干净基线副本 `verify-base` 由
`git clone --no-hardlinks --branch main $WORKSPACE/phonewave` 得到，HEAD `eb8a16e`）：

```sh
git -C verify-base apply --check 0029-phonewave-dmail-ims-vonr.patch   # rc=0
git -C verify-am3 am --quiet 0029-phonewave-dmail-ims-vonr.patch       # rc=0, 提交 643eb71
diff -rq --exclude=.git --exclude=target verify-am3/services/modem/dmail <port 树>/services/modem/dmail  # 无差异
git -C wip-check apply --check 0029-phonewave-dmail-ims-vonr.patch     # rc=0（共享树 WIP 副本）
```

`cargo test` 结果确认新增测试均通过：`network` 语音偏好 2 项、`daemon` 语音偏好/去抖 2 项、`data`
WDA 格式 1 项、`ims` 新增 17 项（IMSA/WDS/租约/236/重建等，`ims` 合计 22 项；全套 199 项）。

### 6. 真机验证清单

构建/部署前确认：先将 0029 应用到 phonewave（或用 `git am`），重打包含 dmail 的包/镜像；不做自动应用。（M50 时点；2026-12-28 起 `infiniti-main` 已包含 0029，见上方时效更新。）

1. **启动与偏好**：开机后 `dmailctl status`（或对应命令）显示 `voice preference: ... PS preferred,
   service domain: PS only`；`configure()` 未报 `voice preference` 错误。测试 `dmailctl volte on/off`
   后偏好文本与 modem 返回值正确切换（均为 PS-only）。
2. **5G SA/NSA 稳定性**：驻留 5G SA 网络数分钟，观察是否保持 NR5G（对比旧版是否有 SA→LTE 回落）；
   查看 `dmail: VoLTE: IMSA initial/reg ind/svc ind` 与 `Modem1.Ims` 状态。
3. **IMS bearer 建立**：查看日志 `WDS 3GPP profiles: ...`、`IMS bearer up (... mode=profile(N)|apn ... mux=...
   req_id=... handle=...)`、`IMS bearer ... settings: pcscf4... dns4...`；确认 rmnet_ims0 与地址正常，
   IPv6/IPv4 拒绝路径日志符合网络情况。
4. **235/236/重复激活路径**：若设备触发 WDS internal 235，确认记录 `retrying with APN` 且 bearer 仍建立；
   触发 236 时确认 `sharing live call ... leases=` 且不停止现有 handle；重复 Activate 确认 `reused`；
   Deactivate 一个 req_id 时确认租约计数递减、最后一个租约才停 bearer，bearer 掉线时所有 lease 收到 down。
5. **多 bearer**：若 modem 请求多个 req_id，确认分配不同 mux（3/5..12）且互不覆盖；数据业务 rmnet_data0
   与 link-local mux 4 不受影响。
6. **HELLO 回退**：抓 UDP/日志确认无 HELLO_REPLY 时 1.5s 后发送 properties 并打印
   `no HELLO_REPLY in 1.5s, sending properties fallback`；有 HELLO_REPLY 时仅发送一次。
7. **注册/bearer 丢失重建**：飞行模式/信号丢失/停用网络触发注册丢失且 bearer 清空，确认按
   20s→60s→180s 记录 `reopening IMS session`；恢复注册/新 bearer 时计时取消；PS refused 场景确认不误触发。
8. **语音/SMS/紧急呼叫**：VoLTE MO/MT、SMS MO/MT、IMS 关闭时的 CS 呼叫（评估 PS_ONLY 风险）、
   无 IMS 时的紧急呼叫测试（谨慎）；验证 `hold_voice_preference` 在 modem 改偏好后能恢复且 2s 去抖
   不会造成持续偏离。
9. **数据/QMAP**：QMAPv4 与 v5 设备分别验证数据上网、`WDA data format negotiated` 日志、`dmailctl data up`
   与断网重连；确认 rmnet flags 与旧版一致。
10. **异常场景**：modem 重启、SIM 缺失/锁定、无线电关闭、长时间待机后 IMS 恢复；检查日志无敏感信息
    泄露、无 panic/任务退出。
11. **回退方案**：如真机出现无 CS fallback/注册停滞等回归，可通过回退此补丁或仅关闭 service domain
    TLV / 恢复 `ims != Off` 条件快速定位（需另行补丁）。

### 7. 复现命令与清理

```sh
mkdir -p $WORKSPACE/tmp-m50 && cd $WORKSPACE/tmp-m50
git clone -q https://gh-proxy.com/https://github.com/Akenari011/phonewave.git akenari
# 抓取各 bixi-dmail 分支到 origin/bixi-dmail-*；从 eb8a16e 起依次 cherry-pick：
# 0384237 fce621c 3e76986 b8b5eb6 9abf71d b5534a7 cddfbcf fd73f2a ba70e74
# 5cc1f3f + a848fbf（按 §3 手动适配 daemon/network/data/dmailctl/DESIGN）
# c5f4bc4 c7e4870（run() qmap 冲突手动解决）；cargo fmt
# cargo test && cargo fmt --check
git clone -q --no-hardlinks --branch main $WORKSPACE/phonewave verify-base
git -C verify-base apply --check 0029-phonewave-dmail-ims-vonr.patch
# 结束后清理：rm -rf $WORKSPACE/tmp-m50（共享 phonewave/repo 未修改）
```
