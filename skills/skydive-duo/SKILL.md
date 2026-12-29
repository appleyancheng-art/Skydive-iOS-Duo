---
name: skydive-duo
description: 在机主本地的 Mac 或 Windows 上安装、覆盖升级、续签或排查 Skydive Duo 中文版 iOS 84。适用于收到 appleyancheng-art/Skydive-iOS-Duo 仓库链接后协助部署、Sideloadly 自签、Clash Mi 回环、配对重试和本机验收。
---

# Skydive Duo 84 部署

在明确的安装、升级或排障请求中直接执行可做的步骤。先识别当前电脑、是否在机主本地、手机是否已经能打开应用以及应用设置中的构建号。只给出链接且用途未定时先说明可协助准备安装包，别把链接当成访问账户、手机或 VPN 的授权。

## 入口

- 当前在完整项目内时，以同时包含 `AGENTS.md`、`tools/setup.sh`、`payload/Skydive-Duo-b84-OriginalIcon-unsigned.ipa` 的目录为根。读 [AGENTS.md](https://raw.githubusercontent.com/appleyancheng-art/Skydive-iOS-Duo/v0.30.0-duo.84/AGENTS.md) 的同版步骤。完整包内可直接读本地文件。
- Mac 收到链接、尚无完整目录时，在可写的新工作位置执行本 Skill 自带的 [scripts/fetch-kit.sh](scripts/fetch-kit.sh)，用 `bash` 加脚本绝对路径。脚本下载固定发行包、检查 SHA-256、解压和验包。最后一行给出下一步工作目录。只有网页也可照 AGENTS.md 的「Mac 下载与校验」代码块执行。二者选一，无需预装此 Skill、Git、Python 或 Xcode。
- 已有目录在 Mac 执行 `bash tools/setup.sh check`。Windows 用 [PowerShell 路径](https://raw.githubusercontent.com/appleyancheng-art/Skydive-iOS-Duo/v0.30.0-duo.84/docs/windows.md)。离线安装包内是 `docs/windows.md`。在远程 Linux 或云端只能准备和核对资料，不能声称已给手机安装。
- 固定版本 `v0.30.0-duo.84`，iOS 27.0 起。默认只用带实时活动扩展的外部回环版，签名前 IPA 的 SHA-256 为 `a9573817cc241a80adbe6a066bcc7815b60e0f6f4d704552e513c4c123e57104`。普通安装不要选 NetworkExtension、源码压缩包或历史缓存。文件异常停止签名，换干净目录重新校验。

## 按实际进度继续

1. **新装、升级或续签**。验包后读 `docs/install.md`。已有 84 可打开就跳过签名，除非受托续签。覆盖或续签前先确认原包和实际回环来源。83 的两版标识相同，原用 Clash Mi 就保留。依赖内置 VPN 或来源不明时先按 docs/install.md 的「版本分流」核对，勿用普通版覆盖。外部回环版升级沿用原账号和标识。高版本不自动降级。Mac 运行 `bash tools/setup.sh prepare` 复用签名工具或下载官网快照。经机主认可来源、目标与安装范围后，缺工具就协助装好，再运行 `bash tools/setup.sh open-ipa`。核对 Sideloadly 窗口中的 IPA 和目标，按已授权范围继续操作。账号验证、系统信任、锁屏密码、开发者模式和配对码由本人处理。以手机可打开且显示 84 为安装通过。勿先卸载、撤销证书或删除配对。
2. **网络与配对**。沿用已有的有效回环。需配置时先核对原 VPN 并获得同意。按 `docs/install.md` 在 Clash Mi 添加 `config/Skydive-Loopback.yaml` 到覆写，核查全局启用和当前主配置实际引用两处，重连并验证 `10.7.0.1`。覆写不提供节点。失败依机主要求恢复原选择。确认允许本地网络、本机截图和模拟触控后复用或建立配对。
3. **重试分支**。遇到「回环未通」查路由。卡在「正在检查 iPhone → 请重试」先查权限、Wi-Fi、开发者模式和镜像，退出镜像后真机解锁重试一次。仍失败按 `docs/troubleshooting.md` 的开发者支持分支，符合条件先跑 `python3 tools/check-skydive-device.py --host-only`。确认唯一有线目标并获准只读查询后才跑完整检测。不能由工具不全、仅 Wi-Fi 提示或配对记录推断必须重签、清配对或重装 Xcode。
4. **本机验收**。看到「屏幕已连接」和「触控已就绪」后退出镜像。分项检查麦克风、屏幕、本机点按、左右栏及普通搜索 `skydive84`，最后复测麦克风。中文和回车需同意临时使用剪贴板，测试框应显示「你好，Duo 84 👍」。本机回车不能证明真实微信发送成功。部署不启动语音、共享或发消息，不代开完全访问。
5. **交接**。一次只请机主完成当前必须本人操作的一步，完成后核实状态继续。按 AGENTS.md 末尾清单报告通过、失败和未测项。只记录脱敏结论，不索取账号口令、配对码、证书、订阅、设备号或原始日志。
