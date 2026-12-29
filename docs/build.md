# 源码、校验和验证范围

只想安装请回到[部署手册](install.md)。仓库里 `App/` 是实际使用的公开版工程，根目录的 `payload/` 是已编译的通用未签名包。

## 公开包的来源

基于 [wznyun/skydive-ios v0.30.0-zh.1](https://github.com/wznyun/skydive-ios/releases/tag/v0.30.0-zh.1) 的外部回环分支，在 [原始项目](https://github.com/JuanQuenga/skydive-ios) 的基础上增加 Duo 和手势处理。[Duo 技术改动](../App/DUO-FIX.md)、[历史修改文件](../App/DUO-CHANGES.txt)、[第三方许可](../App/THIRD_PARTY_NOTICES.md) 保留在源码目录。原英文文档中的内置隧道和旧版号不适用于此次安装。

84 使用原花形图标，整合 [Voice Pilot](https://github.com/MaoSource/skydive-voice-pilot/tree/a42378a9379a3f0d433634bbea074e295a27453d) 的部分实现。App 目录与发行源码归档内容相同。源码归档本身不含部署入口，安装请选择完整 Kit。版本说明见 [DUO-84.md](../App/DUO-84.md)。

## 开发者重建

在 Mac 上进入 App 目录，按[本版源码说明](../App/README.md)准备固定依赖、生成工程和打包。默认使用 project.yml 和外部回环。另一个 project-tunnel.yml 用于有 Network Extensions 权限的团队，产生单独的 IPA，不能放入默认部署包。保留原图标资源，勿运行历史重绘脚本。重建产物可能因工具链、时间与 UUID 不同而与已发布 IPA 的哈希不同。

## 维护部署流程

仓库入口见 [AGENTS.md](../AGENTS.md) 和 [部署 Skill](../skills/skydive-duo/SKILL.md)。只改部署流程无需重编 App。以下命令在仓库根目录运行，设备测试使用模拟数据。Mac 验包无需 Python 或完整 Xcode，设备排障的额外要求见[排查表](troubleshooting.md#xcode)。

~~~bash
python3 -B tests/test_device.py
python3 -B tests/test_deployment.py
bash tools/setup.sh check
~~~

更新发行版时同步入口、脚本、样例、构建及应用摘要。用 Swift 运行 tools/qr.swift 更新并反读两个公开二维码，重新写入 tools/setup.sh 的图片摘要。同步 AGENTS.md 和 Skill 下载脚本中的 setup.sh 摘要以及 Windows 文档中的 check.ps1 摘要，最后生成根目录 SHA256SUMS。在干净目录测试下载及失败分支。完整 ZIP 打包后再生成单独的 RELEASE-SHA256.txt。不要把运行时缓存、第三方安装程序、个人配置或签名资料加入仓库或附件。

## 84 验证范围

- Mac 上核实 arm64 主应用和实时活动扩展均为 84，最低 iOS 27.0。原图标、首页和活动资源与 83 相同。
- App 下运行 bash Scripts/test-duo84.sh，覆盖 97 项 Swift 测试、73 项 Rust 核心测试和 17 组专项脚本。真机隧道测试按条件跳过 1 项。
- 24 组模拟草稿场景覆盖三档批准、四种视口和两种剪贴板结果。另测回执缺失、旧画面、重复命令、378 项文字与批准检查及 1,800 组滚动轨迹。模拟通过不代表微信实际发送或模型识图已验证。
- 未在 Windows 真机环境运行，未在真实 iPhone 上完成 84 全流程验收。
