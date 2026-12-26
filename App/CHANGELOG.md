# Changelog

## Skydive iPhone Duo 修复版 · 0.30.0 (80)

by @做智能的姚老师

- 支持按当前画面的位置滚动。语音指令可先定位左栏、右栏或横向列表，再发送一次滚动。保留未指定区域时的居中行为。
- 检查目标区域的局部画面变化。定位过期、触控中途失效或画面过旧时停止相应操作，避免使用错误位置。
- 设置页增加「测试分区滚动」。报告只记录滚动方向、幅度和大致位置，不存精确坐标。
- 增加默认关闭的「多任务后台（实验）」。启用后可按明确的语音请求尝试一次固定手势，由 iOS 决定是否接受。

## Skydive iPhone Duo 修复版 · 0.30.0 (79)

by @做智能的姚老师

- 删除构建 78 点按时启动的交互式显示流。保留按活动屏幕截图和已有触控设备的匹配。
- 在前台建立连接时匹配触控。找不到适用的触控设备时，点按在提交前返回失败，保留截图、主屏幕键和已有的应用启动通道。
- 麦克风重试维持双向音频。对已经有声音后连续四秒全零的输入也做检测，每个监听阶段最多一次重试。
- 断开时仅补充固定的故障类别、动作类别与是否在后台，便于区分画面、连接和超时。真机验证范围见 DUO-FIX.md。

## Skydive iPhone Duo 修复版 · 0.30.0 (78)

by @做智能的姚老师

- 连续截图优先 JPEG。保留 PNG 回退和帧尺寸检查。
- 为双屏设备按需连接本地显示服务，根据亮屏选择已注册的触控设备。
- 增加「测试本机点按」，检查按钮是否实际响应。操作后长时间没有新画面会安全停止。

## Skydive iPhone Duo 修复版 · 0.30.0 (77)

by @做智能的姚老师

- 解决展开后仍从熄灭外屏截图的问题，增加全黑画面检测。
- 根据画面方向换算触控坐标。会话中换屏时停止发送，防止沿用错误坐标。
- 详见[适配说明与实测范围](DUO-FIX.md)。

## 0.1.0-alpha.2

- Optional `CellUseTunnel` SwiftPM product with an embedded packet-tunnel provider
  and host connection controller.
- App-extension template, signing entitlements and standalone iOS host example
  for developers bundling the connection inside their own apps.
- IPv4 route validation, packet checksum/payload tests and unsigned iOS
  app/extension build checks.

## 0.1.0-alpha.1

Initial developer preview, derived from Phone Probe build 20.

- Root `CellUse` Swift package: observation/action protocol, ordered runner,
  bounded input delivery, replay/freshness checks and redacted diagnostics.
- Separate `CellUseRuntime` Apple adapter with native session ownership checks,
  cancellation, screenshots and tap/swipe/US-ASCII input.
- Reference iOS app branded cell-use (build 21), including local VPN routing,
  pairing, ordinary/continued background work and scripted experiments.
- Pinned, checksum-verified DeviceHub/idevice transport patches and build scripts.
- Apache-2.0 original source, retained upstream notices, setup and integration docs.
