<img src="docs/assets/duo.png" width="78" align="right" alt="浅蓝色花形图标">

# Skydive 中文版 · iPhone 自签部署包

**iOS 27.0 起 · 构建 82 · 2026 年 12 月 27 日（北京时间）**<br>
iPhone Duo 适配与部署整理　**by @做智能的姚老师**

让本机的 Codex 或其他有电脑操作能力的 Agent，带你从未签名 IPA 一步步走到 iPhone 屏幕、点按、分栏滚动和麦克风自检。普通 iPhone 可跳过内外屏切换。**没有付费开发者会员也可以尝试个人自签**，需要自己的 Apple 账号。语音服务另需具备 Skydive 访问权的 ChatGPT 账号。

[**下载完整部署包 ZIP**](https://github.com/appleyancheng-art/Skydive-iOS-Duo/releases/download/v0.30.0-duo.82/Skydive-Duo-b82-Kit.zip)　·　[安装手册](docs/install.md)　·　[遇到报错](docs/troubleshooting.md)　·　[只下载 IPA](https://github.com/appleyancheng-art/Skydive-iOS-Duo/releases/download/v0.30.0-duo.82/Skydive-Duo-b82-OriginalIcon-unsigned.ipa)

## 从 80 或 81 升级

**构建 82 修正了输入时只出现 `v` 的问题。** 短英文和数字恢复直接键入，中文、表情和长文本采用分步粘贴。沿用原图标与内屏适配。已在 Mac 对比新旧按键数据，仍待真机跨应用验证。

1. 使用原 Apple 账号和应用标识签名覆盖，保留已生效的回环与配对。无需先卸载。
2. 打开「设置 → 测试文字输入与发送 → 测试普通搜索输入」，应看到 `skydive82`。这项不读写剪贴板。
3. 要测中文，先保存剪贴板中需要的内容，开启「中文与长文本输入」，再点「测试中文和回车」。此项会覆盖系统剪贴板，可能同步到其他 Apple 设备。两项均无需开启消息发送或语音共享。

[输入测试与排查](App/DUO-TEXT.md) · [本次发行附件及校验](https://github.com/appleyancheng-art/Skydive-iOS-Duo/releases/tag/v0.30.0-duo.82) · [历史版本 80](https://github.com/appleyancheng-art/Skydive-iOS-Duo/releases/tag/v0.30.0-duo.80)

## 把这个链接发给电脑上的 Agent

> 请在这台电脑上按 https://github.com/appleyancheng-art/Skydive-iOS-Duo 的 AGENTS.md 帮我部署 Skydive 中文版。先验包，再协助签名安装、配置 Clash Mi、配对和本机验收。需要我操作时一次说清当前一步，默认不开语音共享。

**Agent 入口**　先读 [AGENTS.md](AGENTS.md) 和 [安装手册](docs/install.md)。只拿到仓库网址时，从这里开始。用户明确委托部署后再操作设备。Mac 优先用机主电脑上的「iPhone 镜像」，也可以由机主在手机上按步骤操作。账号、验证码、锁屏密码和配对码都留在机主手里。

**自己安装**　下载 ZIP，完全解压，双击 `Start.html`。页面内有步骤、手机扫码入口、覆写复制按钮和可勾选的本机验收单。GitHub 网页上的 HTML 文件只显示代码。无需建设服务器，也不用编译源码。

## 在 Mac 上准备文件

已经解压就在解压目录执行最后一行。用 Git 时选择一个未使用的目录，避免覆盖旧文件。

```bash
git clone --depth 1 --branch v0.30.0-duo.82 https://github.com/appleyancheng-art/Skydive-iOS-Duo.git
cd Skydive-iOS-Duo
bash tools/setup.sh prepare
```

| 随包内容 | 用途 |
| --- | --- |
| [未签名 IPA](payload/Skydive-Duo-b82-OriginalIcon-unsigned.ipa) | 已编译 arm64 主应用和实时活动扩展。签名后安装到自己的 iPhone |
| [Mac 准备脚本](tools/setup.sh) · [Windows 说明](docs/windows.md) | 校验文件。Mac 缺少 Sideloadly 时从[官网](https://sideloadly.io/)下载并核对固定版本的安装镜像 |
| [Clash Mi](https://apps.apple.com/us/app/clash-mi/id6744321968) · [原始 YAML](https://raw.githubusercontent.com/appleyancheng-art/Skydive-iOS-Duo/v0.30.0-duo.82/config/Skydive-Loopback.yaml) | 在 iPhone 安装 App Store 版，给已有主配置增加本机回环 |
| [本机验收及排错](docs/troubleshooting.md) · [校验清单](SHA256SUMS) | 检查分区滚动、屏幕、声音与配对，支持失败还原 |
| [源代码](App/) · [构建说明](docs/build.md) | 构建 82 的对应源码、原花形图标和依赖许可 |

Sideloadly 和 Clash Mi 使用各自的官方分发渠道。ZIP 包含工具获取脚本和扫码入口，第三方安装包在线获取。没有附带节点、订阅、Apple 账号、签名证书或配对文件。Mac 可用 `bash tools/setup.sh check` 离线检验，`bash tools/setup.sh guide` 打开本地引导。脚本不会点击签名、向手机推送配置或启动会话。

## 从安装到本机验收

1. **签名**　数据线连接，解锁并信任电脑。机主同意后运行 `bash tools/setup.sh open-ipa`，或把 IPA 拖入 Sideloadly。核对目标手机和账号后点 Start，等待 Done。不要先卸载旧版。出现撤销证书提示先取消。
2. **设备准备**　按提示信任自己的开发者身份。打开「设置 → 隐私与安全性 → 开发者模式」，按系统提示重启并确认。打开 Skydive，设置底部应显示构建 82。
3. **VPN 回环**　扫描下方链接。Clash Mi 的「核心设置 → 覆写 → ＋」添加 YAML，保存后点选启用。进入当前配置的「编辑配置」，确认它实际使用此覆写。保持原节点和分流，断开并重连 Clash Mi。
4. **本机配对**　保持 Wi-Fi 开启。在「Skydive → 设置 → 手机控制」继续，允许本地网络。出现六位码后由机主去「设置 → 隐私与安全性 → 开发者模式 → 与 Skydive 配对」输入，再回到应用点「完成」。已有有效配对可直接重连。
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
