# Flydigi BS3 Pro HID protocol

本文档来自 Flydigi Space Station Windows 客户端 3.4.3.2 的互操作性分析，以及 BS3 Pro 实机验证。

## 设备与传输

| 项目 | 值 |
|---|---|
| USB VID | `0x37D7` |
| USB PID | `0x1004` |
| HID Usage Page | `0xFFA0` |
| HID Usage | `0x0001` |
| Bluetooth Service | HID over GATT `0x1812` |
| USB Input Report | 32 bytes, no Report ID |
| USB Output Report | 31 bytes, no Report ID |
| BLE Input Report | Report ID `1`, 24-byte body (25 bytes with ID) |
| BLE Output Report | Report ID `2`, 24-byte body (25 bytes with ID) |

Windows 代码为 HIDAPI 准备 32 字节写缓冲区，其中第 0 字节是 Report ID。USB 设备没有 Report ID，因此该字节是 `0x00`，HIDAPI 只向设备发送后续 31 字节。在 macOS `IOHIDDeviceSetReport` 中必须直接发送这 31 字节。

BLE 端点的实机 HID 描述符为输入 Report ID `1`、输出 Report ID `2`，两者的 Report Count 都是 24 字节。macOS 的最大报告大小包含非零 Report ID，因此 BLE 写入必须是 25 字节：`02` 加 24 字节应用层数据。应用层命令最长仍小于 24 字节，客户端只缩短尾部的零填充，不拆分命令。

实机的 macOS Input Report 以端点字节 `0x03` 开头，随后才是应用层帧。客户端通过搜索 `5A A5` 帧头兼容这一差异，也兼容带非零 Report ID 的 Bluetooth HID 描述符。

## 应用层帧

```text
Offset  Size  Meaning
0       1     0x5A
1       1     0xA5
2       1     Command ID
3       1     Length = payload length + 2
4       N     Payload
4+N     1     Additive checksum
...           Zero padding to 31 bytes
```

校验是从 Command ID 到 Payload 末尾的 8 位累加和：

```text
checksum = sum(frame[2 ..< 4 + payloadLength]) & 0xFF
```

例：设置 4000 RPM：

```text
5A A5 21 04 A0 0F D4 00 ...
```

`0x0FA0 = 4000`，低字节在前；`21 + 04 + A0 + 0F = D4 (mod 256)`。

## 命令

| ID | 方向 | 功能 | Payload |
|---:|---|---|---|
| `01` | Get | 固件版本 | 响应 4 个版本字节 |
| `04` | Get | MAC 地址 | 响应 6 字节 |
| `09` | Get | 设备类型 | 响应 1 字节 |
| `0B` | Get | UUID | 响应 13 字节 |
| `0C` | Set | 通电自启 | `1=开启, 2=关闭` |
| `0D` | Set | 智能启停 | `0=关闭, 1=即时, 2=延迟` |
| `21` | Set | 目标转速 | `rpm_lo rpm_hi` |
| `22` | Get | 当前/目标转速 | 响应两个 little-endian `uint16` |
| `23` | Set | 进入智能模式 | 无 |
| `24` | Set | 退出智能模式 | 无 |
| `25` | Get | 风扇模式 | 响应 `0=Smart, 1..4=Gear` |
| `26` | Set | 档位和转速 | `gear_minus_1 rpm_lo rpm_hi` |
| `27` | Get | 四档默认转速 | 响应四个 little-endian `uint16` |
| `2A` | Set | 加速等级 | `0..3` |
| `41` | Set | 准备 RGB 配置 | 无 |
| `43` | Set | 提交 RGB 配置 | 无 |
| `44` | Set | RGB 智能模式 | 模式字节 |
| `45` | Get | RGB 状态 | 响应开关状态 |
| `46` | Set | RGB 开关 | `0/1` |
| `47` | Set | RGB 数据块 | `chunk_index` + 最多 10 字节 |
| `48` | Set | 档位灯开关 | `0/1` |
| `EF` | Device report | 周期状态报告 | 见下文 |

Set 命令成功响应的第一个 payload 字节为 `0x01`。

## 周期状态 `0xEF`

响应 payload 的前三字节是位域，后面包含实时转速：

- Byte 0：bit 0 关机；bits 1–2 当前档位；bit 3 BLE 已连接；bit 4 USB 已连接；bits 5–6 供电类型。
- Byte 1：bit 0 智能风扇；bit 1 通电自启；bits 2–3 智能启停模式。
- Byte 2：bit 0 档位灯；bit 1 智能灯光；bit 2 RGB 开关。
- Bytes 3–4：实时 RPM，little-endian。
- Bytes 5–6：目标 RPM，little-endian。

供电类型决定可用档位和转速上限：`1`（无快充/5V）仅开放 1–2 档、最高 2700 RPM；`2`（QC 快充）开放 1–3 档、最高 3300 RPM；`3`（PD 快充）开放全部 1–4 档、最高 4000 RPM。

## RGB 配置

固件 RGB 数据固定为 186 字节：

```text
version[2], loopStart, loopEnd, encodedLoopTime, brightness,
6 LEDs × 10 frames × RGB[3]
```

上传事务为：`41` → 19 个 `47` 数据块 → `43`。每一步等待相同命令 ID 的 ACK 后才能继续。`encodedLoopTime = 11 - loopTime`；亮度范围为 0–100。

## 分析可信度

- 帧格式、校验、所有表中命令和 RGB 序列：由 Windows .NET 程序集还原。
- USB report 长度、Usage、无 Report ID：由实机 HID 描述符确认。
- 信息查询、状态解析和 USB 收发：已在实机验证。
- Bluetooth：Windows 日志和代码确认与 USB 复用应用层协议；Report ID 和 24 字节报告体由 macOS 上连接的实机 BLE HID 描述符确认。
