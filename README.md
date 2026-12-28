<img src="docs/assets/duo.png" width="78" align="right" alt="浅蓝色花形图标">

# Skydive 中文版 · iPhone 自签部署包

**iOS 27.0 起 · 应用构建 82 · 部署包更新于 2026 年 12 月 28 日**<br>
iPhone Duo 适配与部署整理　**by @做智能的姚老师**

**给收到仓库链接的 Codex**　先读 [AGENTS.md](AGENTS.md)，按电脑系统取得本页的[完整部署包](https://github.com/appleyancheng-art/Skydive-iOS-Duo/releases/download/v0.30.0-duo.82-deploy.1/Skydive-Duo-b82-Kit.zip)，核对文件并从首个未完成步骤继续。已有构建 82 能打开就保留，配对后反复出现「再试一次」直接走[连接排查](docs/troubleshooting.md#retry)。

[**下载完整部署包 ZIP**](https://github.com/appleyancheng-art/Skydive-iOS-Duo/releases/download/v0.30.0-duo.82-deploy.1/Skydive-Duo-b82-Kit.zip)　·　[校验值](https://github.com/appleyancheng-art/Skydive-iOS-Duo/releases/download/v0.30.0-duo.82-deploy.1/RELEASE-SHA256.txt)　·　[安装手册](docs/install.md)　·　[Windows](docs/windows.md)　·　[只下载 IPA](https://github.com/appleyancheng-art/Skydive-iOS-Duo/releases/download/v0.30.0-duo.82-deploy.1/Skydive-Duo-b82-OriginalIcon-unsigned.ipa)

## 把这个链接发给机主电脑上的 Codex

> 请按 https://github.com/appleyancheng-art/Skydive-iOS-Duo 的 AGENTS.md 帮我部署 Skydive 中文版。先检查已有进度，协助签名、回环、配对和本机验收。需要我操作时一次只说当前一步，默认不开语音共享和消息发送。

仓库地址保持不变。Codex 可在有本地操作权限的电脑上下载、验包、准备签名工具并按阶段排查。机主自行处理账号、验证码、设备信任、配对码和权限。修改 VPN、启用截图与触控前要得到机主同意。**自己安装**可完整解压 ZIP，双击 `Start.html` 跟着做。

### 需要先装 Xcode 吗？

**自签安装可以先跳过 Xcode。** 包内已有编译好的 IPA，[Sideloadly](https://sideloadly.io/) 支持 Mac 和 Windows，可使用自己的免费 Apple 账号尝试自签。Mac 可直接下载 ZIP，验包和签名准备都无需 Git、Python 或编译源码。

**手机控制另需开发者模式和就绪的设备服务。** 已能控制就跳过 Xcode。若[开发者模式](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device)开关缺失、应用明确提示准备控制，或核实回环、权限、退出镜像后仍反复重试，再用兼容的 Mac 和完整 Xcode [检查开发者支持](docs/troubleshooting.md#xcode)。无需预先指定 Xcode 27.3。仅有 Windows 时可以先自签，若手机确需准备开发者服务，仍可能用到 Mac。

这次升级只更新了部署工具、手册和测试。**构建 82、花形图标、IPA 和回环 YAML 均未变。** 已装 82 的用户无需为这次升级重签。

## 从 80 或 81 升级

**构建 82 修正了输入时只出现 `v` 的问题。** 短英文和数字恢复直接键入，中文、表情和长文本采用分步粘贴。沿用原图标与内屏适配。已在 Mac 对比新旧按键数据，仍待真机跨应用验证。

1. 使用原 Apple 账号和应用标识签名覆盖，保留已生效的回环与配对。无需先卸载。
2. 打开「设置 → 测试文字输入与发送 → 测试普通搜索输入」，应看到 `skydive82`。这项不读写剪贴板。
3. 要测中文，先保存剪贴板中需要的内容，开启「中文与长文本输入」，再点「测试中文和回车」。此项会覆盖系统剪贴板，可能同步到其他 Apple 设备。两项均无需开启消息发送或语音共享。

[输入测试与排查](App/DUO-TEXT.md) · [本次部署包](https://github.com/appleyancheng-art/Skydive-iOS-Duo/releases/tag/v0.30.0-duo.82-deploy.1) · [原始 82 发行记录](https://github.com/appleyancheng-art/Skydive-iOS-Duo/releases/tag/v0.30.0-duo.82) · [历史版本 80](https://github.com/appleyancheng-art/Skydive-iOS-Duo/releases/tag/v0.30.0-duo.80)

## 在 Mac 上准备文件

已有新版完整目录时，先读 [准备脚本](tools/setup.sh)，在根目录执行 `bash tools/setup.sh check`。只有仓库链接时，按 [Mac 下载与校验](AGENTS.md#download) 将对应 ZIP 校验后解压。已有 Git 也可以在新目录取同一个固定版本。

```bash
git clone --depth 1 --branch v0.30.0-duo.82-deploy.1 https://github.com/appleyancheng-art/Skydive-iOS-Duo.git
cd Skydive-iOS-Duo
bash tools/setup.sh check
```

| 随包内容 | 用途 |
| --- | --- |
| [未签名 IPA](payload/Skydive-Duo-b82-OriginalIcon-unsigned.ipa) | 已编译 arm64 主应用和实时活动扩展。签名后安装到自己的 iPhone |
| [Mac 准备脚本](tools/setup.sh) · [Windows 说明](docs/windows.md) | 校验文件。Mac 缺少 Sideloadly 时从[官网](https://sideloadly.io/)下载并核对固定版本的安装镜像 |
| [Mac 开发者支持检查](tools/check-skydive-device.py) · [判断方法](docs/troubleshooting.md#xcode) | 可选。`python3 tools/check-skydive-device.py --host-only` 只检查 Mac。机主另行同意后才用完整模式查询有线 iPhone |
| [Clash Mi](https://apps.apple.com/us/app/clash-mi/id6744321968) · [原始 YAML](https://raw.githubusercontent.com/appleyancheng-art/Skydive-iOS-Duo/v0.30.0-duo.82/config/Skydive-Loopback.yaml) | 在 iPhone 安装 App Store 版，给已有主配置增加本机回环 |
| [本机验收及排错](docs/troubleshooting.md) · [校验清单](SHA256SUMS) | 检查分区滚动、屏幕、声音与配对，支持失败还原 |
| [源代码](App/) · [构建说明](docs/build.md) | 构建 82 的对应源码、原花形图标和依赖许可 |

Sideloadly 和 Clash Mi 使用各自的官方分发渠道。ZIP 包含工具获取脚本和扫码入口，第三方安装包在线获取。没有附带节点、订阅、Apple 账号、签名证书或配对文件。Mac 可用 `bash tools/setup.sh check` 离线检验，`bash tools/setup.sh guide` 打开本地引导。脚本不会点击签名、向手机推送配置或启动会话。

## 从安装到本机验收

1. **签名**　仅需安装时运行 `bash tools/setup.sh prepare` 准备签名工具。数据线连接，解锁并信任电脑。机主同意后运行 `bash tools/setup.sh open-ipa`，或把 IPA 拖入 Sideloadly。核对目标手机和账号后点 Start，等待 Done。不要先卸载旧版。出现撤销证书提示先取消。
2. **设备准备**　按提示信任自己的开发者身份。打开「设置 → 隐私与安全性 → 开发者模式」，按系统提示重启并确认。打开 Skydive，设置底部应显示构建 82。
3. **VPN 回环**　复用已有有效回环。机主同意改动后，扫描下方链接。在 Clash Mi 的「核心设置 → 覆写 → ＋」添加 YAML，保存后点选启用。进入当前配置的「编辑配置」，确认它实际使用此覆写。保持原节点和分流，断开并重连 Clash Mi。
4. **本机配对**　保持 Wi-Fi 开启。机主同意本机截图、模拟触控后，在「Skydive → 设置 → 手机控制」继续并允许本地网络。复用有效配对。若出现六位码，由机主在「设置 → 隐私与安全性 → 开发者模式 → 与 Skydive 配对」私下输入。回到应用，同时看到「屏幕已连接」「触摸控制就绪」再点「完成」。
5. **验收**　退出 Mac 的 iPhone 镜像，在真机测麦克风、屏幕、本机点按、左栏、右栏和普通搜索词，再测麦克风。折叠机在每个要用的屏幕分别测试，过程中保持屏幕方向不变。

| ① iPhone 下载 Clash Mi | ② 复制覆写原文 |
| :---: | :---: |
| [<img src="docs/assets/clash-mi.png" alt="美区 App Store" width="154">](https://apps.apple.com/us/app/clash-mi/id6744321968) | [<img src="docs/assets/loopback.png" alt="回环 YAML" width="154">](https://raw.githubusercontent.com/appleyancheng-art/Skydive-iOS-Duo/v0.30.0-duo.82/config/Skydive-Loopback.yaml) |

```yaml
tun:
  loopback-address:
    - 10.7.0.1
```

仅将这三行作为 **YAML 覆写**。无需加 `/32`，也不要替换整份订阅。没有可用主配置时先读[首次配置说明](docs/install.md#clashmi)。看到「外部回环未通」先查[当前配置是否真正启用覆写](docs/troubleshooting.md#loopback)。

## 使用边界

- 非官方、实验性客户端，与 Apple、OpenAI、Clash Mi 和 Sideloadly 无隶属或背书关系。服务接口、系统或工具更新均可能影响可用性。设备配对允许应用在本机捕获屏幕和模拟触控。
- 中文粘贴和消息发送分开控制。搜索不需要打开发送。语音模型负责理解口头确认，可能误判，请在场监督。不要用私人聊天做验收。
- 本地测试可以独立完成。**开始语音会话会将整个屏幕和麦克风发送给 OpenAI**，包括可见通知和最近应用预览。仅在机主明确愿意且在场时启动，测试后点停止。账户登录不保证语音服务可用。
- [免费个人团队签名](https://developer.apple.com/help/account/basics/about-your-developer-account/)通常 7 天到期。保留安装包，提前用同一账号和应用标识覆盖续签。
- 在前序构建上验证过 Duo 内屏捕获、内屏本机点按及 Clash Mi 回环路径。构建 82 已在 Mac 编译并完成模拟和组件测试。**本公开包尚未完成真机全流程验收**。分区滚动需看目标页面实际移动，「多任务后台（实验）」默认关闭，不承诺系统接受手势。

## 开源来源与署名

[JuanQuenga/skydive-ios](https://github.com/JuanQuenga/skydive-ios) · [wznyun 中文版 v0.30.0-zh.1](https://github.com/wznyun/skydive-ios/releases/tag/v0.30.0-zh.1) · [cell-use](https://github.com/Raynan00/cell-use) · [Device Hub](https://github.com/JaviSoto/device-hub-ios) · [Kairos 修复记录](https://github.com/programmerguys/kairos-ios/blob/main/CHANGELOG.md) · [Clash Mi 覆写参考](https://github.com/tom-snow/Sidestore-ClashMi)

构建 82 恢复了早期个人版的 Skydive 花形图标。图形来源见[第三方声明](App/THIRD_PARTY_NOTICES.md)，代码许可不包含第三方图形或商标。源代码保留 [Apache-2.0](LICENSE)、[原始声明与改动署名](App/NOTICE)、[第三方声明](App/THIRD_PARTY_NOTICES.md) 及各依赖许可。第三方产品及商标归各自权利人所有。[版本记录](CHANGELOG.md)
