# P4-CAN Ultra（配置 App）

[![Build TrollStore IPA](https://github.com/fushanhuang/tesla-p4can-ios/actions/workflows/build-ipa.yml/badge.svg)](https://github.com/fushanhuang/tesla-p4can-ios/actions/workflows/build-ipa.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

iPhone/iPad 配置 App，通过 **Wi-Fi HTTP API** 连接 ESP32-P4 三路 CAN 模块上的 `Tesla-P4CAN-Ultra v3.47.0` 固件，读取状态并修改配置。纯原生 SwiftUI + URLSession，无第三方依赖，可 TrollStore 侧载离线使用。

> **开源仓库**：https://github.com/fushanhuang/tesla-p4can-ios
> **配套固件**：[lipanlp/Tesla-P4CAN-Ultra](https://github.com/lipanlp/Tesla-P4CAN-Ultra)（GPL-3.0，微雪 ESP32-P4-WIFI6-DB / C5）
> 本 App 通过 HTTP 与固件通信，为独立客户端，采用 MIT 许可证。

## 从 v18 BLE 迁移到 v19 HTTP（2026-12-15）

硬件从双 AtomS3 Lite（ESP32-S3，BLE NUS 管理通道）换成 **微雪 ESP32-P4-WIFI6-DB**（P4NRW32X + ESP32-C5，三路原生 TWAI CAN）。新固件 `Tesla-P4CAN-Ultra v3.47.0` 没有 NUS GATT Server，配置走 Web/HTTP API，因此本 App 从 BLE 迁移到 HTTP：

- `BLEManager.swift`（CoreBluetooth NUS）→ `HTTPManager.swift`（URLSession HTTP）
- 旧 15 个 BLE 命令 → 映射到新固件的 `/api/*` 端点
- Info.plist：蓝牙权限 → `NSLocalNetworkUsageDescription` + 允许明文 HTTP
- bundle id 保持 `com.huangye.teslafsd.ble` 不变（TrollStore 内还是同一个 App）

旧版已归档：`_versions/v19-pre-http-migration-20261215/`。

## v20 同步固件新功能（2026-12-18）

固件升级到含 v04 新功能 + v06 内部版本标识的构建后，App 同步新增：

- **后排安全带提醒屏蔽**：开关映射到 `POST /api/rear-belt/update?enabled=1|0`。真实机制是 TSL 配置位 `rearBuckle`（byte34 bit3），**需要外部 TSL/飞凡 BLE 设备才会作用到车**；本 App 如实显示 `needsTslDongle` / `transport` / 配置帧预览，不隐瞒限制。
- **离车泊入辅助**：开关映射到 `POST /api/auto-park/update?enabled=1|0`。真实机制是 DAS Autopark episode 检测 + 注入暂停门控（`0x39B`/`0x399`）；**泊车动作由车机 APA 执行**，模块只做解锁 + 安全门控 + 诊断。App 显示 Autopark 就绪/已泊入/注入暂停状态。
- **版本信息**：状态卡读取 `GET /api/system/stats?section=system` 的 `fwFull/fwPatch/fwLang/fwChip/fwBuildDate/chipModel`，刷进去后一眼可辨固件语言与芯片版本；App 自身版本标为 `v20`。

修改前源码快照：本地 `p4-3can-research/_versions/v20-pre-ios-feature-sync-20261218/`（不在本 GitHub 仓库内，仅本地留存供回滚）。

## 连接方式

1. iPhone 连上模块的热点 `P4-CAN-XXXX`（默认密码 `12345678`），或让手机与模块处于同一局域网。
2. 打开 App，地址默认 `192.168.4.1`，点「连接」。
3. 连接成功后自动拉取状态，可切换开关、执行动作。

## 固件 API 映射

| App 开关/动作 | 固件端点 |
|---|---|
| NAG Killer | `POST /api/nag/update?enabled=1\|0` |
| TLSSC | `POST /api/summon/tlssc-enable` / `tlssc-disable` |
| 自动转向灯 | `POST /api/blinkA/enable` / `disable` |
| S3XY 蓝牙按键 | `POST /api/s3xy/bluetooth-enable` / `disable` |
| 电池预热 | `POST /api/features/preheat?enabled=1\|0` |
| 后排安全带提醒屏蔽（v20） | `POST /api/rear-belt/update?enabled=1\|0` |
| 离车泊入辅助（v20） | `POST /api/auto-park/update?enabled=1\|0` |
| 进入服务模式 | `POST /api/service-mode/enter` |
| 恢复服务设置 | `POST /api/service-mode/restore?enabled=1` |
| 重新初始化 CAN | `POST /api/system/reinit-can` |
| 清零统计 | `POST /api/system/reset-stats` |
| 重启设备 | `POST /api/system/reboot` |

状态来源：`GET /api/snapshot?groups=settings-lite` + `home-lite`，外加 `GET /api/nag/config`、`GET /api/blinkA/stats`、`GET /api/rear-belt/stats`、`GET /api/auto-park/stats`、`GET /api/system/stats?section=system`（这些 enabled 标志/版本字段不在 snapshot 里）。

## IPA 编译状态（已成功）

GitHub Actions 编译成功。最新为 v20（run `50101260209`，commit `059812c`），产出的 TrollStore IPA 已下载到本地：
`TeslaFSD-BLE-TrollStore-v20.ipa`（约 146 KB，主二进制 419 KB，含 `ldid -S` 假签名，可直接 TrollStore 安装）。
二进制已验证含 `/api/rear-belt/`、`/api/auto-park/`、`fwFull`、`v20` 等新功能标记。旧版 v19 IPA（131 KB）仍在本地归档。

- CI 使用 `macos-15-intel` runner（该账号的 arm64 runner 分配不到；且 Intel 上 Homebrew 无 bottle，改用 Procursus 预编译 ldid）。
- 在线下载：仓库 Actions 页 → 最近一次成功 run → Artifacts → `TeslaFSD-BLE-TrollStore-IPA`（需登录 GitHub）。

仓库已配置 `.github/workflows/build-ipa.yml`：向 `main`/`master` push，或在 Actions 页手动点 **Run workflow** 即会重新编译并上传 artifact（保留 90 天）。

也可在本机 Mac（如 Mac mini M4）上执行：

```bash
cd TeslaFSD-BLE
# ldid（任选其一）：
brew install ldid                                   # Apple Silicon / 有 bottle 的平台
# 或下载预编译二进制（Intel Mac / brew 无 bottle 时）：
# curl -L -o /usr/local/bin/ldid https://github.com/ProcursusTeam/ldid/releases/download/v2.1.5-procursus8/ldid_macosx_x86_64 && chmod +x /usr/local/bin/ldid
./build-ipa.sh             # 产出 build/TeslaFSD-BLE.ipa
```

## 安装

AirDrop / 文件 App 把 IPA 传到 iPhone → 用 TrollStore 打开 → Install。无需 Apple 开发者账号，IPA 用 `ldid -S` 假签名（TrollStore 会用 CoreTrust 重签）。

## 固件

配套固件（含 v04 新功能 + v06 内部版本标识）：`p4-3can-research/Tesla-P4CAN-Ultra/build_check/FINAL/` 下的 `Tesla-P4CAN-Ultra-v3.47.0-Ultra-zhCN-REV3X.OTA.bin`（中文）或 `...-en-REV3X.OTA.bin`（英文），内部版本串 `v3.47.0-Ultra+hy-v06-<语言>-REV3X`。微雪 P4-WIFI6-DB 首次刷机需先烧 C5 ESP-Hosted 从机固件，再通过 Web 面板 OTA 升级此包。详见 `新功能实现与代码审查-20261217.md`。
