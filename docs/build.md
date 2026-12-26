# 源码、校验和验证范围

只想安装请回到[部署手册](install.md)。仓库里 `App/` 是实际使用的公开版工程，根目录的 `payload/` 是已编译的通用未签名包。

## 公开包的来源

基于 [wznyun/skydive-ios v0.30.0-zh.1](https://github.com/wznyun/skydive-ios/releases/tag/v0.30.0-zh.1) 的外部回环分支，在 [原始项目](https://github.com/JuanQuenga/skydive-ios) 的基础上增加 Duo 和手势处理。[Duo 技术改动](../App/DUO-FIX.md)、[历史修改文件](../App/DUO-CHANGES.txt)、[第三方许可](../App/THIRD_PARTY_NOTICES.md) 保留在源码目录。原英文文档中的内置隧道和旧版号不适用于此次安装。

公开分发额外变更包括 `Examples/CellUseDemo/SkydiveGlass.swift` 折翼轮廓、`Examples/SharedBrand/SkydiveEmblem.swift` 遮罩及 4 个图形资源。移除上游私人构建的横幅和图标，保留原有代码和贡献者署名。`project.yml` 增加 Swift 依赖许可目录，组件随包一起分发。没有迁移上游 CI 工作流。公开版和个人预览版均为 80，二者的 SHA-256 不同。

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

公开打包脚本在临时副本中清理调试符号和绝对路径，检查动态库引用、应用/扩展版本、权限描述文件、许可和必要资源，输出 `.build/Skydive-Duo-b80-unsigned.ipa`。二进制构建时间、UUID、工具链和打包顺序均可能变化，不承诺逐字节可复现。请勿以新编译哈希覆盖旧版下载校验。

## 维护与回归

在 `App/` 下执行组件检查。需要兼容的 macOS 和 Metal。

```bash
set -e
for suite in glass gestures audio diagnostics live login renderer reconnect glide; do
  bash "Scripts/test-$suite.sh"
done
cargo test --manifest-path .build/glide-pairing/Rust/Cargo.toml --locked -p device-hub-ffi --lib
```

若要重画图标，可在 `App/` 执行 `swift Scripts/draw-duo.swift`。要重建二维码，在根目录确认固定标签，再执行 `swift tools/qr.swift`。二维码生成后由 Vision 反读。更换版本时同步更新校验清单、工具中的固定校验值、下载地址和扫码目标，不要混用版本。

## 本次验证边界

- Mac 上完成 iPhone arm64 公开包编译、IPA 完整性、主程序和实时活动扩展版本、最低系统、依赖、签名材料排除及构建路径检查。与个人版相比主要权限配置和应用标识未变化。
- Rust 底层测试 64 项通过，另有 1 项需要已连接的真机 Xcode 隧道，未运行。Mac 上回放 1,800 组滚动轨迹，并检查音频、断线重连、模拟登录、控制指令、渲染和三种 Metal 姿态。引导页在 320、375 和 1366 像素宽度下检查，剪贴板用测试替身，核对三行 YAML 与包内原文一致。
- 过往设备反馈支持 Duo 内屏捕获及点按的可行性。构建 80 公开包未做真机端到端验证，账号可用性、系统对多任务手势的接受程度和实际语音控制效果需另测。未在 Windows 上执行脚本、签名或安装。
