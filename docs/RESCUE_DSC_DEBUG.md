# PLK110 rescue shell DSC 快捷调试命令

> **历史调试记录**：本页的运行时 `module_param` 与 `dpu-dscN` 打印只存在于 0015 开发调试构建（kernel `#10`/`#16`）。最终整理后的镜像已移除这些临时参数和日志，显示配置已固定为验证通过的组合。此页保留作为当时 rescue 调试手段的记录。

本版（0015 调试构建）在 `msm` 驱动里加入了运行时参数，可在 rescue shell（官方
`init_boot` + debug boot）里直接切换 DSC 关键配置，无需重新编译或刷机。参数写入后，
触发一次新的显示提交（写 `tty0` 或 flash 一次 fbcon）即可在当前帧生效。

## 1. 查看当前参数

```sh
ls /sys/module/msm/parameters/ 2>/dev/null
for p in dsc_full_ich_prec dsc_cmd_bit17 dsc_422_bpp_double dsc_bpp_override dsc_initial_lines; do
  echo -n "$p="; cat /sys/module/msm/parameters/$p 2>/dev/null; echo
done
```

如果没有 `/sys/module/msm/parameters`，检查 `ls /sys/module | grep -E 'msm|drm'`。

| 参数 | 默认 | 含义 |
| --- | --- | --- |
| `dsc_full_ich_prec` | `1` | 1=对支持且 bpc>8 的 DSC 置 `ENC_DF_CTRL` BIT(12)（FULL_ICH_PREC，厂商行为）；0=不置 |
| `dsc_cmd_bit17` | `1` | 1=命令模式置 `DSC_CFG` BIT(17)（0014 能出图时的值）；0=不置（0015 黑屏时的值） |
| `dsc_422_bpp_double` | `0` | 1=DPU 对 native 42x 的 `bits_per_pixel` 再乘 2（即旧的 32.0 bpp 行为） |
| `dsc_bpp_override` | `0` | 非 0 时直接覆盖 DPU 写入 `DSC_MAIN_CONF` 的 bpp 字段（十六进制/十进制均可尝试：`128`=8.0，`256`=16.0，`512`=32.0） |
| `dsc_initial_lines` | `-1` | >=0 时覆盖 DSC `initial_lines`；`-1` 自动计算 |

## 2. 查看实际写入的 DSC 寄存器

驱动在参数/配置变化时会打印一行 `dpu-dscN: ...`（只在值变化时打印，不会刷屏）：

```sh
dmesg | grep 'dpu-dsc' | tail -10
```

例：
`dpu-dsc0: mode=0x3 bpp=0x100 lines=4 main_conf=0x205402ca enc_df=0x12bc1004 cfg=0x23501`

## 3. 修改参数并立刻触发一帧

```sh
# 修改示例
echo 0 > /sys/module/msm/parameters/dsc_full_ich_prec
# 或 
echo 0 > /sys/module/msm/parameters/dsc_cmd_bit17
# 或
echo 512 > /sys/module/msm/parameters/dsc_bpp_override
echo 4 > /sys/module/msm/parameters/dsc_initial_lines

# 触发 fbcon 重绘（三选一，优先前两个）
printf '\033[2J\033[H' > /dev/tty0
cat /proc/version > /dev/tty0
echo 1 > /sys/class/graphics/fb0/blank; echo 0 > /sys/class/graphics/fb0/blank
```

观察屏幕变化后，把参数改回默认 `1/1/0/0/-1` 并再次触发即可恢复测试前状态。

## 4. 典型排查顺序

1. 先确认当前日志里有 `dpu-dsc0/1` 打印，核对 `main_conf/enc_df/cfg` 是否符合预期。
2. 先单独切换 `dsc_cmd_bit17=0` 与 `1`（其他保持默认），确认它是否是黑屏/花屏的关键位。
3. 再单独切换 `dsc_full_ich_prec=0/1`（其他保持默认），确认 FULL_ICH_PREC 对画面的影响。
4. 若画面仍是错乱的颜色/横纹，可尝试：
   - `dsc_initial_lines` 依次 `4/2/3/5`；每次改完触发重绘并截一次串口日志。
   - `dsc_bpp_override` 依次 `256/512`（16.0 / 32.0）并对照 `dmesg | grep dpu-dsc`。
5. 若想确认帧缓冲本身是否正常，可清屏测试：
   ```sh
   dd if=/dev/zero of=/dev/fb0 bs=5120 count=2772
   ```
   （只写逻辑屏幕缓冲，不碰分区/数据）。

## 5. 抓完整现场

```sh
dmesg | tail -200 > /dev/ttyGS0 2>/dev/null
cat /sys/kernel/debug/dri/0/kms | head -n 220
cat /sys/kernel/debug/dri/0/state | head -n 120
cat /sys/kernel/debug/dri/0/fb
```

Tera Term 记得用 `File → Log` 落盘，方便把完整日志带回来。
