# Flydigi BS3 Controller for macOS

[![Build and release](https://github.com/fenghengzhi/flydigi-bs3-macos/actions/workflows/release.yml/badge.svg)](https://github.com/fenghengzhi/flydigi-bs3-macos/actions/workflows/release.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

飞智 Supercharged Laptop Cooler BS3 Pro 的非官方原生 macOS 客户端。它直接使用 macOS IOKit HID API，通过 USB 或 Bluetooth Low Energy 控制散热器，不需要 Windows 服务、驱动或第三方运行时。

## 功能

- USB 与 Bluetooth Low Energy HID 连接
- 实时转速、目标转速、当前档位、供电能力、固件和 MAC 地址
- 与 Windows 客户端一致的「静音 / 标准 / 强劲 / 超频」四档、每档 Lv1～Lv3 即时控制
- 智能变频与固定转速模式
- RGB 开关、颜色、亮度、速度与六种灯效
- 档位灯、通电自启、智能启停和风扇加速度设置
- 根据 5V、QC、PD 供电能力自动限制最高转速和可选档位
- 关闭主窗口后继续驻留在 macOS 菜单栏，可随时恢复窗口或退出应用
- 可设置随 macOS 登录自动启动；登录启动时仅驻留菜单栏，不显示主窗口和 Dock 图标
- 自动检查 GitHub Releases，可校验、安装更新并重新启动应用
- `bs3ctl` 命令行诊断与控制工具

## 下载与运行

从 [Releases](https://github.com/fenghengzhi/flydigi-bs3-macos/releases) 下载最新的 `BS3-Controller-macOS.zip`。解压后打开 `BS3 Controller.app`。

应用是同时支持 Intel 与 Apple Silicon 的 Universal Binary，最低需要 macOS 13。自动构建版本使用 ad-hoc 签名，第一次运行时如果 macOS 阻止打开，请在 Finder 中右键应用并选择「打开」。

点击主窗口左上角的红色关闭按钮不会退出应用；主窗口和 Dock 图标会隐藏，应用继续通过菜单栏的风扇图标保持连接。单击图标可查看当前转速、重新显示主窗口、刷新设备或彻底退出；双击图标可切换主窗口和 Dock 图标的显示或隐藏。窗口最小化时，双击图标会恢复窗口。

在“功能设置”中开启“随 macOS 登录启动”后，应用会在 macOS“系统设置 → 通用 → 登录项与扩展”中注册内置的后台辅助程序。系统登录启动时只有菜单栏图标，不显示主窗口或 Dock 图标；从 Finder 或 Dock 手动打开时仍正常显示主窗口和 Dock 图标。

应用默认每天在后台检查一次本仓库的 Latest Release，也可以从主界面或菜单栏手动检查。安装前会同时验证 Release 中的 SHA-256 文件、GitHub 资产摘要、Bundle ID、构建编号与代码签名；应用不会在未经确认时自动安装更新。

### USB

连接散热器的数据接口后，应用会自动发现设备。供电能力由设备上报：

- 5V：开放静音、标准两档，最高 2700 RPM
- QC：开放前三档，最高 3300 RPM
- PD：开放全部四档，最高 4000 RPM

### 蓝牙

1. 使用外部电源给散热器供电并开机。
2. 如设备仍绑定旧电脑，持续按住按键约 10 秒，直到档位灯闪烁，以清除蓝牙配对记录。
3. 在 macOS「系统设置 → 蓝牙」中连接 `FlyDigi BS3PRO`。
4. 打开本应用，设备会以 Bluetooth Low Energy HID 端点出现。

## 从源码构建

需要 Xcode Command Line Tools 和 Swift 5.9 或更新版本：

```sh
git clone https://github.com/fenghengzhi/flydigi-bs3-macos.git
cd flydigi-bs3-macos
./scripts/build-app.sh
open 'dist/BS3 Controller.app'
```

构建脚本分别编译 `x86_64` 和 `arm64`，然后生成：

- `dist/BS3 Controller.app`
- `dist/BS3-Controller-macOS.zip`

## 命令行

```sh
swift build
.build/debug/bs3ctl info
.build/debug/bs3ctl fan 2700
.build/debug/bs3ctl gear 4 4000
.build/debug/bs3ctl smart
.build/debug/bs3ctl light on
.build/debug/bs3ctl gear-light on
.build/debug/bs3ctl auto-start on
.build/debug/bs3ctl smart-stop immediate
.build/debug/bs3ctl acceleration 4
.build/debug/bs3ctl rgb '#0074FF' breathing 80 50
```

设置 `BS3_DEBUG=1` 可以输出原始 HID 收发帧。

## 测试

```sh
swift build
.build/debug/BS3CoreTests
```

协议帧、命令表、供电位域和 BLE Report ID 说明见 [PROTOCOL.md](PROTOCOL.md)。

## 自动发布

每次推送到 `master`，GitHub Actions 会执行测试、构建 Universal App，并创建一个带 ZIP 和 SHA-256 校验文件的新 GitHub Release。工作流也支持手动触发。

## 说明

本项目与 Flydigi（飞智）没有关联，也未得到其官方认可。Flydigi 和相关产品名称是其各自所有者的商标。本仓库不包含飞智 Windows 客户端、固件或厂商素材。

## License

[MIT](LICENSE)
