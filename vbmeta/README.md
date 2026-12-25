# OnePlus 15 (PLK110) 关闭校验 vbmeta 镜像

最后更新：2026-12-25

这些镜像用于在安装 Denial Mobile 前关闭 AVB 校验（`flags=3`：`disable-verity` + `disable-verification`）。安装前请先阅读 [`../docs/FLASHING.md`](../docs/FLASHING.md) 第 2.5 节并备份原厂 `vbmeta` / `vbmeta_system` / `vbmeta_vendor`。

## 文件

| 文件 | 来源 | 大小 | SHA-256 | 说明 |
| --- | --- | --- | --- | --- |
| `vbmeta-a16.img` | 第三方 A16 ROM **SuperHybrid Infinity-X 3.8 (infiniti, 14.03.2026)** 的 `FASTBOOT_FILES_HERE/vbmeta.img`（末尾 padding 字节翻转一位，AVB 签名不变） | 12 KiB | `0bfbdad591c120ed2457e69dbe7d36b32aa55b790314eccef36b00483ab3852a` | Android 16 基线；`flags=3`，SHA256_RSA4096 |
| `vbmeta-a17.img` | 当前真机使用的 crDroid 13.1（Android 17）`vbmeta.img`（末尾 padding 字节翻转一位，AVB 签名不变） | 64 KiB | `c8ecf14c5f1c7f786824508aee43f9fa7c294ea595886ed9a85cf8446708921a` | Android 17 基线；`flags=3`，真机已验证可引导 Denial |
| `vbmeta-generic-disabled.img` | 本项目用 `avbtool` + AOSP `testkey_rsa4096.pem` 生成 | 8 KiB | `b397d6e0c95f398eba9a3f9f5469a50dea901cc960538d118032e2f1ace7d531` | 最小通用版本，`flags=3`；**尚未真机刷写验证** |
| `vbmeta-newkey-disabled.img` | 本项目新生成的全新 RSA4096 密钥 + `avbtool` 生成（私钥未入库） | 8 KiB | `61960a729deecad1de454143865ad559f0a697cfc93e1c63e7747c5ca5d2dea1` | 全新密钥版，公钥 SHA-1 `3fd5a94314556a818f6fd2bda6f23e9c9bb65dd9`，`flags=3`；**尚未真机刷写验证** |

补充：A16 的 DerpFest v16.2 两个包（20260310 / 20260419）内 `payload.bin` 的 `vbmeta` 分区同样为 `flags=3`，SHA-256 分别为 `f364aea21ed7c3dc8d7dc825d6fdacfec96fd0b0cc3b68468ab74147d7902451` / `84d964983fde5fc6fc60083e7000863b88ce9fd395320a63fe2210663ea09d01`，可作 A16 的替代镜像。

## 共同特征

- A16/A17 两个文件由原镜像末尾 padding 区翻转 1 个字节（位于 AVB header/auth/aux 数据之后），使文件哈希不同但 AVB vbmeta struct 签名保持有效；`avbtool info_image`/verify 仍确认 `Flags: 3` 与 `SHA256_RSA4096`
- 四个文件的 AVB header 均为 `flags=3`，签名算法 `SHA256_RSA4096`（前三者公钥 SHA-1 `2597c218…`，`vbmeta-newkey-disabled.img` 使用新密钥公钥 SHA-1 `3fd5a943…`）
- `vbmeta-a16.img` / `vbmeta-a17.img` / `vbmeta-generic-disabled.img` 的主密钥与链式分区公钥 SHA-1 均为 `2597c218aae470a130f61162feaae70afd97f011`（AOSP `testkey_rsa4096`）；`vbmeta-newkey-disabled.img` 使用新生成的独立 RSA4096 密钥（公钥 SHA-1 `3fd5a94314556a818f6fd2bda6f23e9c9bb65dd9`，私钥未提交）
- `vbmeta_system` / `vbmeta_vendor` 通常保持原厂 `flags=0` 即可；顶层 `vbmeta` 的 `flags=3` 关闭校验
- A16/A17 的 vbmeta 描述符里带有各自 ROM 的构建属性与 hash 描述符；`flags=3` 下校验被关闭，因此替换 `boot`/`init_boot` 不会因 hash 不匹配拦截。若设备 bootloader 仍校验链式分区，优先使用与当前 Android 大版本一致的镜像（A16 用 `vbmeta-a16.img`，A17 用 `vbmeta-a17.img`）

## 自行生成（可复现）

`vbmeta-generic-disabled.img` 由 AOSP `avbtool` 生成，使用 AOSP `testkey_rsa4096.pem`（公钥 SHA-1 与上面一致），链式分区位置与 crDroid/A16 自定义 ROM 一致：

```sh
curl -sL "https://android.googlesource.com/platform/external/avb/+/refs/heads/main/test/data/testkey_rsa4096.pem?format=TEXT" | base64 -d > testkey_rsa4096.pem
python3 avbtool extract_public_key --key testkey_rsa4096.pem --output testpub.pem
python3 avbtool make_vbmeta_image --output vbmeta-generic-disabled.img \
  --flags 3 --algorithm SHA256_RSA4096 --key testkey_rsa4096.pem \
  --chain_partition boot:4:testpub.pem \
  --chain_partition dtbo:3:testpub.pem \
  --chain_partition recovery:1:testpub.pem \
  --chain_partition vbmeta_system:2:testpub.pem \
  --chain_partition vbmeta_vendor:5:testpub.pem \
  --padding_size 4096
```

说明：`testkey_rsa4096.pem` 是 AOSP 公开测试密钥，不是 OnePlus 原厂密钥；在解锁 bootloader 上可被接受（A16/A17 第三方 ROM 也用它签名），但 `vbmeta-generic-disabled.img` 尚未真机验证。生成后务必用 `avbtool info_image --image vbmeta-generic-disabled.img` 确认 `Flags: 3`。

## 使用

```sh
# 先备份原厂 vbmeta / vbmeta_system / vbmeta_vendor
# 在当前活动槽刷入（A16 或 A17 对应镜像二选一）：
fastboot flash vbmeta vbmeta-a16.img    # 或 vbmeta-a17.img / vbmeta-generic-disabled.img / vbmeta-newkey-disabled.img
```

- **不要**在未备份原厂 vbmeta 的情况下刷写；恢复 Android 时刷回原厂镜像
- **不要**在重新锁定 bootloader 后使用这些镜像
- 首次使用 `vbmeta-generic-disabled.img` 前建议先用同版本已知可用的 `vbmeta-a16.img` / `vbmeta-a17.img`；generic 版本仅作为自造后备


## 全新密钥自造版

`vbmeta-newkey-disabled.img` 使用全新生成的 RSA4096 密钥签名（不是 AOSP testkey），公钥 SHA-1 为 `3fd5a94314556a818f6fd2bda6f23e9c9bb65dd9`，生成命令与 generic 版本相同，只是 `--key` / 链式分区公钥换成新密钥，私钥生成后已删除、未提交。它在解锁 bootloader 上理论上与 testkey 版本等效（`flags=3` 关闭校验），但**尚未在任何真机验证**，首次使用请先准备好原厂 vbmeta 备份与恢复路径。
