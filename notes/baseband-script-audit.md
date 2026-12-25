# PLK110 baseband switch script audit (M45)

## Scope and method

- Read-only inspection on 2026-12-25 via `su -c '/data/local/Droidspaces/bin/droidspaces --name=MeowBuntu run -- sh -c ...'`. Nothing was executed, sourced, chmodded, started/stopped, or changed; no network/modem operation was performed.
- Inspected: `/home/<user>/Desktop/plk110-net-switch.desktop`, `/usr/local/bin/plk110-net-ui`, `/home/<user>/Project/PLK110-drm-takeover/baseband/{plk110-bb.sh,plk110-baseband-try.sh,plk110-takeover-immediate.sh,qmi_wds_hold.c,README.md,RESULTS.md,plk110-android-bridge.sh,plk110-android-ctl.sh,plk110-bb-install-termux.sh,android-helper/*,plk110-status/plk110-statusd.py,plasma/org.plk110.quicksetting.baseband/**}`, and `Project/.summary/baseband-takeover/SESSION_SUMMARY.md` (on Termux side; `~/.summary` does not exist).
- Repo was not modified: worktree wt-45 is clean at snapshot 7515683 with zero commits. `Project/PLK110-denial/notes/baseband-script-audit.md` was therefore NOT created (read-only discipline); its full proposed body is this report.
- Observed live state (read-only): inside container no `qmi_wds_hold` helper, no `last-takeover-state.env`, no `eth0`/`plkbr0` veth, no rule 12001; `plk110-statusd.py` running (PID 368); Termux airplane helper not running; Termux `~/.local/bin/plk110-bb.sh` absent (only `plk110-airplane-helper.py` exists).

## 1. Architecture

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

## 2. What `take-now` actually does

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

## 3. What `off` actually does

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

## 4. Dependencies and assumptions

- Hardcoded paths/user: container base `/home/<user>/Project/PLK110-drm-takeover/baseband` (bb:14, try:8-13), user `<user>` in sudoers/desktop/user service, `/usr/local/bin/plk110-net-ui`.
- Interface/route constants: `rmnet_data1` default, `mux 2`, `route table 1016`, `rule pref 12001`, `APN 3GNET`, `profile 1`, `ping/HTTP target 223.5.5.5`, veth names `eth0`/`plkbr0`, subnet 192.168.77.0/24, dnsmasq at `/usr/sbin/dnsmasq`, pid/lease in `/run`.
- Binaries/libs: bash, qmicli/libqmi + libqrtr + glib/gio (qmi_wds_hold), iproute2, python3, curl, ping, timeout, setsid, dnsmasq, konsole, systemd user session; Termux side python3 root helper + curl/wget.
- Shared netns with Android and shared QRTR/QMI device; Android RIL stays alive and can reclaim/compete; separate PID namespace means Termux cannot inspect/kill container helper.
- Root required for ip addr/route/rule, qmicli DMS set, helper; sudoers grants narrow NOPASSWD wrapper only.

## 5. Risks and defects (ranked; all filed as tower.finding)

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

## 6. Offline work / improvements that can be done without running baseband

1. Fix safety guard in qmi_wds_hold.c: reject PLK110_IP_FAMILY=ipv6 (and any non-default/omit/ipv4) in both start_network_sync and raw_start_network_sync; update RESULTS/README; static compile/syntax checks only (no execution). Add a unit-style check that parses env strings without opening QRTR.
2. Harden privilege boundary: move baseband scripts + qmi_wds_hold binary into root-owned directory (e.g. /opt/plk110-baseband or root-owned copies), make /usr/local/bin/plk110-net-ui exec only root-owned files, avoid sourcing Aska-writable files as root; update installer/README. Verify ownership/permissions offline.
3. Repair Termux-side commands or make them explicitly refuse: delegate Termux `bb off/rescue/status` to `droidspaces run -- bash .../plk110-bb.sh ...` (read-only status can remain), or add container-detection that rejects destructive commands outside container; fix installer to locate shared script after /storage mount; update README.
4. Fix early-exit airplane restoration in try.sh and immediate.sh: track airplane toggled by script and call android_ctl_off on every non-success exit (unless KEEP_AIRPLANE=1); unify the two scripts' guard/abort logic.
5. Improve cleanup robustness: raise graceful helper stop wait to >25s before SIGKILL; restore/cleanup all IPv6 state (network route, pre-existing addr, disable_ipv6); snapshot/restore both IPv4/IPv6; add flock lockfile around take/off/switch; add explicit dry-run mode that prints commands without executing (useful for future tests).
6. Harden bridge and helper: unique veth name or verify peer before reuse, only delete interfaces created by us; unify helper detection to argv0 basename everywhere; authenticate airplane helper (token/Unix socket/uid check), remove shell=True, add supervised restart/health check and reboot handling.
7. Add docs alignment and offline checks: shellcheck bash scripts, compile qmi_wds_hold.c with warnings, check QML enabled behavior, README/help updates, warning that explicit IP-family overrides are dangerous and IPv6 is unsupported in takeover.
8. Optional: statusd gating (skip qmicli NAS while low-power/Android takeover) and log rotation; no device execution required to implement.

## 7. Requires user's live test

- End-to-end desktop/QuickSettings/sudo flow: take-now from Android online -> helper auto airplane -> low-power -> registration/NR -> IPv4 data -> bridge up -> Android network; then off -> helper stop -> bridge down -> airplane off -> Android data recovery; verify QuickSettings tile tap works given `enabled: active`.
- Airplane helper lifecycle: currently not running after reboot; confirm Termux root helper start, /status, and whether reboot/auto-start is desired; test helper-unavailable path (immediate must refuse with exit 3 and user manually opens airplane mode).
- Early-abort edge case: helper toggles airplane but modem stays online >15s; confirm airplane is restored (after fix) and Android network recovers.
- Termux-side commands after any fix: verify delegated `bb off/rescue` actually tears down helper/bridge and restores Android; test with a real takeover (or controlled state) only after code fixes.
- Helper stop timing: confirm graceful stop-network/release completes and Android recovers; test SIGTERM delay behavior.
- IPv6/dual-stack: must remain untested until explicit safety decision (previous crashes with unspecified/ipv6; any test needs single controlled attempt + reboot/recovery plan). Confirm whether IPv4-only takeover is acceptable or RIL-compatible dual-request approach is researched offline.
- Bridge eth0 ownership scenario if USB ethernet/gadget is used concurrently; test statusd long-running read-only QMI impact if desired.

## 8. Key evidence map

- Desktop/sudo: plk110-net-switch.desktop:7; /etc/sudoers.d/plk110-net:1; net-ui:5,7-15,24-39.
- Entry/guard/retry: bb:193-216,491-508; immediate:9-12,16-18,20-31,38-48,50-87.
- Try takeover flow: try:30-32,68,89-181,183-190,195-231,233-271,293-390,397-448,450-521,523-550,552-590.
- QMI helper: qmi_wds_hold.c:148-170,185-214,231-326,388-449,467-547,549-597,618-810; guard 236-249/394-396.
- Release/rescue/status: bb:138-191,232-350,352-362,364-489.
- Bridge: bridge:45-113,115-136,138-157.
- Android helper: android-ctl.sh:3,5-22; airplane-helper.py:9-10,13-18,21-36,48-69; setup.sh:4,23; observed helper not running.
- Status/UI: statusd.py:17-25,38-63,66-137,159-174; main.qml:8-32,34-63; statusd PID 368 observed.
- Historical evidence: README:7-14,16-34,37-60,62-73,75-88,90-97,99-108,110-114,116-128; RESULTS:14-31,48-53,55-59,61-67,69-82,84-98,100-105,107-119,121-134,136-140,142-146,148-162,164-181,183-196; SESSION_SUMMARY:5-15,17-27,31-34.

## 9. Open questions / caveats

- Mission context said produce `notes/baseband-script-audit.md`, but read-only discipline forbids modifying the repo (zero commits). This report body is the intended note content; tower/human should commit it under Project/PLK110-denial/notes/baseband-script-audit.md if desired.
- Whether `plk110-net-ui` QuickSettings/desktop should confirm before toggling airplane/takeover is a UX decision; currently one tap immediately toggles.
- Whether Termux helper auto-start and authenticated control is in scope; currently security relies on root-only file and loopback.
- IPv6 dual-stack feasibility remains unresolved (RESULTS:183-196); no safe live test recommended without explicit approval.
- No task checkboxes were recorded in M45; no blockers. No unread inbox messages at completion.
