# 源码、校验和验证范围

只想安装请回到[部署手册](install.md)。仓库里 `App/` 是实际使用的公开版工程，根目录的 `payload/` 是已编译的通用未签名包。

## 公开包的来源

基于 [wznyun/skydive-ios v0.30.0-zh.1](https://github.com/wznyun/skydive-ios/releases/tag/v0.30.0-zh.1) 的外部回环分支，在 [原始项目](https://github.com/JuanQuenga/skydive-ios) 的基础上增加 Duo 和手势处理。[Duo 技术改动](../App/DUO-FIX.md)、[历史修改文件](../App/DUO-CHANGES.txt)、[第三方许可](../App/THIRD_PARTY_NOTICES.md) 保留在源码目录。原英文文档中的内置隧道和旧版号不适用于此次安装。

构建 82 采用原花形图标。对应的 IPA 与 82 原图标试用包逐字节一致，源码目录直接取自同批源码包。`App/DUO-TEXT.md` 的验证记录写于 GitHub 发布前。各适配文件及测试范围请参阅[输入修正](../App/DUO-TEXT.md)，图形来源与代码许可见[第三方声明](../App/THIRD_PARTY_NOTICES.md)。

## 开发者重建

参考环境为 macOS、Xcode 27.3、XcodeGen 2.49.1、Rust 1.95.0、Git、Python 3、ripgrep、rsync、rustup 和 Metal。使用干净的短路径目录，不含空格。先审阅 `App/Scripts/build-macos.sh`，首次构建会下载 Git、Swift Package、Rust 和 WebRTC 依赖，检查固定版本并应用补丁。不会使用 Apple 账号签名。若依赖校验失败，请检查本地修改与网络，保留失败证据，不要跳过校验。

```bash
cd App
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
export RUSTUP_TOOLCHAIN=1.95.0
export RUSTFLAGS="--remap-path-prefix=$HOME=/host --remap-path-prefix=$PWD=/src/app"
bash Scripts/build-macos.sh
```

这会生成个人开发用的 `.build/cell-use-demo-unsigned.ipa`。公开重打包可对同一工程执行下面的构建。不将本人的 `Config/Local.xcconfig`、签名材料、DerivedData、诊断文件或开发者会话放进仓库。

```bash
xcodebuild -project CellUseDemo.xcodeproj -scheme CellUseDemo \
  -disableAutomaticPackageResolution -configuration Debug \
  -destination 'generic/platform=iOS' -derivedDataPath .build/DerivedData \
  CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO \
  GCC_GENERATE_DEBUGGING_SYMBOLS=NO SWIFT_SERIALIZE_DEBUGGING_OPTIONS=NO \
  "OTHER_SWIFT_FLAGS=\$(inherited) -file-prefix-map $HOME=/src -debug-prefix-map $HOME=/src" \
  "OTHER_CFLAGS=\$(inherited) -ffile-prefix-map=$HOME=/src" build
python3 Scripts/package-public.py
```

公开打包脚本在临时副本中清理调试符号和绝对路径，检查动态库引用、应用/扩展版本、权限描述文件、许可和必要资源，输出 `.build/Skydive-Duo-b82-OriginalIcon-unsigned.ipa`。二进制构建时间、UUID、工具链和打包顺序均可能变化，不承诺逐字节可复现。请勿以新编译哈希覆盖旧版下载校验。

## 维护与回归

**只改部署流程时，无需构建应用。** 入口为 [AGENTS.md](../AGENTS.md)。在仓库根目录运行以下检查。第一条用虚构数据模拟 Xcode，支持 Python 3.9+，不访问真机或网络。第二条在 Mac 上校验包内文件、构建号和最低系统版本。Windows 文件校验见[准备路径](windows.md)。维护包时将 [只读脚本](../tools/check-skydive-device.py)、[回归测试](../tests/test_device.py)和改动的文档一起纳入 `SHA256SUMS`，保持应用、回环和图标的固定摘要。

```bash
python3 -B tests/test_device.py
bash tools/setup.sh check
```

可选实机环境预检和经机主授权的设备查询见[开发者支持排查](troubleshooting.md#xcode)。离线通过不替代手机验收。

### 应用组件

在 `App/` 下执行组件检查。需要兼容的 macOS 和 Metal。

```bash
set -e
for suite in duo-text glass gestures audio diagnostics live login renderer reconnect glide; do
  bash "Scripts/test-$suite.sh"
done
cargo test --manifest-path .build/glide-pairing/Rust/Cargo.toml --locked -p device-hub-ffi --lib
```

请保留 82 的原始图形资源。历史脚本 `App/Scripts/draw-duo.swift` 用于 80 的折翼图标，会覆盖资源，重建 82 时不要运行。要重建二维码，在根目录确认固定标签，再执行 `swift tools/qr.swift`。二维码生成后由 Vision 反读。更换版本时同步更新校验清单、工具中的固定校验值、下载地址和扫码目标，不要混用版本。

## 本次验证边界

- 在 Mac 核对了 arm64 IPA、应用与实时活动扩展的版本、最低系统、未签名状态、许可及图标。将 81 与 82 的输入逻辑交给相同数据测试，确认开启中文输入时短英文查询从粘贴恢复为直接键入。
- 新测试覆盖键盘驱动实际编码的 39 字节报文和出错清理。相同的顺序检查在 81 失败、82 通过。共通过 70 项 Rust、261 项文字检查、27 项核心测试以及 64 项 Swift 运行时测试。另有 1 项需要已建立的真机隧道，已跳过。
- 回归包含 1,800 组滚动轨迹、音频、重连、模拟登录、渲染、诊断和 Metal 图形。未在 Windows 上实测。未在真机上完成 82 的跨应用搜索、语音控制或消息发送。请按[安装手册](install.md#test)先在当前屏幕自检。
