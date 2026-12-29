# 从一台新 iPhone 到本机验收

[返回首页](../README.md) · [给 Agent 的操作单](../AGENTS.md) · [故障对照表](troubleshooting.md)

适用于公开版 0.30.0（84），部署指引更新于 2026 年 12 月 29 日。以下用 Mac 和数据线。Windows 先看 [另一条准备路径](windows.md)，进入 iPhone 后的步骤相同。已有可用部分就跳过，特别是证书、配对和 VPN。

## 一、先分清三种账号与两次信任

| 环节 | 谁来操作 | 需要什么 |
| --- | --- | --- |
| 给 Skydive 签名 | 机主在电脑上的 Sideloadly 操作 | 自己的 Apple 账号。可以尝试免费个人签名。Sideloadly 是第三方工具 |
| 安装 Clash Mi | 机主在 iPhone 的 App Store 操作 | 能打开该应用商店页面的账号，已有可用版本可复用 |
| 实时语音 | 本机验收后可选 | 机主在 OpenAI 页面登录有 Skydive 访问权限的 ChatGPT 账号。不要把密码、令牌、API Key 写进脚本 |
| 信任电脑 | 首次用数据线连接时 | 确认电脑是本人的，再由机主在手机上授权 |
| 应用配对 | Skydive 的「手机控制」 | 允许此应用本地读取画面、模拟手势。只在目标手机输入当次显示的六位数字 |

准备好 iOS 27.0 起的实体 iPhone、能传数据的线、Wi-Fi 和相容的电脑。检查「设置 → 通用 → 关于本机」。不为安装这个包自动升级系统。iOS 低于 27 无法直接运行该 IPA。其他新系统可能需要对应版本的 Xcode 或应用适配。

<a id="edition"></a>
### 版本分流

新装默认选完整包中的外部回环版。覆盖或续签前，先从已知安装包名称、Skydive 设置里是否有「允许使用内置 VPN」和实际连接的 VPN 判断版本。两种包的主应用标识相同，不能按版本号判断回环类型。

- 已通过 Clash Mi 等外部应用运行回环的普通版，按下文操作。
- 如果旧版依赖 Skydive 内置 VPN，或旧包带有内置隧道且机主希望保留该能力，不执行普通版的载入命令。只在确认签名团队具备 Network Extensions 权限、机主希望继续用内置方案时，从[本次发行](https://github.com/appleyancheng-art/Skydive-iOS-Duo/releases/tag/v0.30.0-duo.84)另取 Skydive-Duo-b84-NetworkExtension-unsigned.ipa 到独立目录。对照 RELEASE-SHA256.txt 和 SHA-256 值 `ffb433e671751e03fe975f80b4288b309f4b0dba8f5c7e966086d64a7e84a51e`，核对主应用、实时活动及隧道扩展均有对应签名能力。常规自签路径不验证内置版。不要将其混入 payload 目录。
- 尚不明确时先保留原应用，确认回环来源再覆盖。原网络方案变更由机主决定。

## 二、下载、验包、启动签名工具

1. 取[完整部署包](https://github.com/appleyancheng-art/Skydive-iOS-Duo/releases/download/v0.30.0-duo.84/Skydive-Duo-b84-Kit.zip)，核对[本次校验清单](https://github.com/appleyancheng-art/Skydive-iOS-Duo/releases/download/v0.30.0-duo.84/RELEASE-SHA256.txt)后解压到新目录。也可由 Codex 按 [Mac 下载与校验](../AGENTS.md#download)自动完成。进入含 `Start.html`、`payload`、`config`、`tools`、`tests` 和 `SHA256SUMS` 的文件夹。旧版目录和校验清单不能与 84 混用。完整包只含适用于 Clash Mi 的原图标版。在 Finder 对文件夹点右键，选「服务 → 新建位于文件夹位置的终端窗口」。
2. 阅读 [脚本](../tools/setup.sh) 后运行。脚本没有询问账号或密码的步骤。

```bash
bash tools/setup.sh check
```

`check` 只检查文件。**自签、安装现成 IPA 无需预装 Xcode**，先按正常流程继续。排查开发者服务时，Mac 有 Python 3.9+ 和完整 Xcode 才运行 `python3 tools/check-skydive-device.py --host-only`，检查首次初始化及 iOS 映像。此命令不查询手机。已通过本机控制就跳过，缺少工具见[人工复核](troubleshooting.md#xcode)。

从 82 或 83 升级，保留现有 App，使用原账号及相同标识覆盖。已能打开构建 84 就跳过签名安装。高于 84 时不自动降级。已配对却反复「请重试」直接看[检查手机排障](troubleshooting.md#retry)。需要安装时运行 `bash tools/setup.sh prepare` 在常用路径查找 Sideloadly。若未找到，从 [sideloadly.io](https://sideloadly.io/) 获取 `SideloadlySetup.dmg`，只保存至当前包的 `downloads` 目录。可用 `bash tools/setup.sh fetch-signer` 单独取该快照。无需管理员权限运行脚本。若 Mac 已安装其他位置的版本，机主可直接打开该工具并手动载入 IPA。

| 文件 | 本次核验的 SHA-256 |
| --- | --- |
| `Skydive-Duo-b84-OriginalIcon-unsigned.ipa` | `a9573817cc241a80adbe6a066bcc7815b60e0f6f4d704552e513c4c123e57104` |
| `Skydive-Loopback.yaml` | `db0bd068d52eebd991d6286a3c78ccc226181e5ef245f32447d302e7e9373d53` |
| [SideloadlySetup.dmg](https://sideloadly.io/SideloadlySetup.dmg) | `c6eed83d4de4446389f6e3d4537007e757888cdb5c7763ad3cbcc7227225d470` |

校验的是下载内容与发布快照是否一致。哈希不能证明程序安全，签名后 IPA 的哈希会变化。安装工具来自第三方。整理时本机 Sideloadly 0.80 的 `codesign` 检查显示未签名。请机主核对官网来源并自行决定是否信任。若系统拦截或官网文件更新导致校验不符，先停下核实，[了解 Mac 安全提示](https://support.apple.com/zh-cn/guide/mac-help/mh40616/mac)。不要关闭 Gatekeeper、SIP，或自动移除隔离标记。

3. 需要安装时，由机主打开核验过的磁盘镜像，按安装窗口将 Sideloadly 放入「应用程序」。启动确认无误，退出磁盘镜像。
4. 数据线接入 iPhone，解锁并确认信任，在 Finder 中确认选中了目标手机。多人或多台设备时请机主识别，避免对错设备操作。检查手机已有版本，保留原安装包和原设置以备恢复。
5. 在机主同意后执行下方命令。也可以将 `payload/Skydive-Duo-b84-OriginalIcon-unsigned.ipa` 拖入 Sideloadly 左侧的 IPA 区域。请确认载入应用是 Skydive。

```bash
bash tools/setup.sh open-ipa
```

## 三、签名安装与开发者模式

1. 检查 **iDevice** 为目标 iPhone。选 Apple ID 签名方式。首次安装可先沿用工具默认值，升级时保持原签名账号、Bundle ID 处理方式和扩展选项。避免注入插件或自定义包名。包中带有实时活动扩展，占用签名资源，若工具报告额度不足先看[签名排错](troubleshooting.md#sign)。
2. Apple 账号由机主亲自输入。需要使用已保存账号、安装或覆盖旧版本时，机主先确认。点 **Start** 后如出现密码或双重认证，请机主私下完成。遇到证书撤销、要求卸载其他应用或更换账号时先取消。
3. 等待 **Done**。此时检查桌面或 App 资源库有 Skydive。若提示不受信任，在「设置 → 通用 → VPN 与设备管理」核实自己的开发者身份后信任。没有此项且能打开应用就跳过。
4. 打开「设置 → 隐私与安全性 → 开发者模式」。首次开启需要按系统提示重启，再解锁并确认启用。开关缺失时见 [Apple 开发者模式说明](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device)。若出现设备准备提示，用支持该 iOS 的 Xcode 识别手机并完成开发者服务准备。这个过程可能需要联网联系 Apple。
5. 打开应用并在设置底部确认 **构建 84**。公开版为浅蓝色花形图标。首屏「连接 ChatGPT」可留到最后，先从设置进入「手机控制」。

## 四、什么时候可以用 iPhone 镜像

在机主自己的 Mac 上打开「iPhone 镜像」，iPhone 锁屏放在旁边。两台设备按 [Apple 要求](https://support.apple.com/zh-cn/120421) 登录同一开启双重认证的 Apple 账户、打开蓝牙和 Wi-Fi。镜像可协助编辑覆写及普通页面导航。收到「麦克风使用中」或「iPhone 使用中」时，把当前步骤交回真机。输入密码、扫码、开发者配对、内外屏切换和麦克风自检建议退出镜像。**真机测试时保持手机解锁，镜像连接时保持手机锁屏。**

<a id="clashmi"></a>
## 五、Clash Mi 回环

**操作前**　由机主在手机上核对原 VPN 连接状态、当前配置和覆写选择，勿向 Agent 展示订阅或节点。Clash Mi 连接后可能取代原 VPN，重连期间其他流量可能直连或改走订阅节点。经机主同意后再改动。已有可用回环就直接保留。

1. 在 iPhone 打开 [Clash Mi 美区商店页面](https://apps.apple.com/us/app/clash-mi/id6744321968)，核对应用名和 ID `6744321968`。根据所在商店实际可用性安装，已有就复用。其他官方入口见 [Clash Mi 下载页](https://clashmi.app/download)。
2. 进入「配置」，确认选中机主自己的可用主配置。**首次使用且空白**时，由机主直接在 Clash Mi 内添加自己有权使用的本地配置或订阅。先确认能正常启动。没有可用主配置且应用要求先添加时，停在这里说明所缺条件。三行覆写不能提供代理节点，仓库没有他人的订阅。无需改路由器。
3. 打开「核心设置 → 覆写 → ＋」，选 YAML 类型，名称可用 `Skydive-Loopback`。用手机打开[覆写原文](https://raw.githubusercontent.com/appleyancheng-art/Skydive-iOS-Duo/v0.30.0-duo.84/config/Skydive-Loopback.yaml)复制，或直接从包内的 `config/Skydive-Loopback.yaml` 导入到覆写列表。避免粘贴 Markdown 围栏。

```yaml
tun:
  loopback-address:
    - 10.7.0.1
```

4. 编辑器右上角点 **✓**。返回列表，再点该名称确认**选中**，部分版本会变蓝。进入「配置 → 当前启用的配置 → 编辑配置 → 覆写」，若有单独选择，确认该文件对当前配置有效。若已有重要自定义覆写且版本只能单选，先备份原选项，复制一份后只在副本里合并 `tun.loopback-address`。已有 `tun` 时保留原字段，列表已有其他地址时追加。不要重复写两个 `tun`，也不要直接改远端订阅。
5. 如果能查看运行时配置，搜索 `loopback-address`，其所在 `tun` 下应包含 `10.7.0.1`。断开再连接 Clash Mi，首次添加 VPN 时由机主确认。保持 Wi-Fi 开启，确认 VPN 仍是 Clash Mi 并检查日常联网正常。只点保存或首页显示「已连接」都不能证明应用回环可用。
6. 回到 Skydive 测试。应用旧文案可能提到小火箭或 LocalDevVPN，它检查的是本机通往 `10.7.0.1` 的 VPN 路由。不要因此再启动第二个 VPN。仍报「回环未通」见[排查顺序](troubleshooting.md#loopback)。

依据包括 [Clash Mi 覆写说明](https://github.com/KaringX/clashmi-docu/blob/main/guide/faq.md)、[回环参考](https://github.com/tom-snow/Sidestore-ClashMi)及[当前配置启用问题](https://github.com/tom-snow/Sidestore-ClashMi/issues/5)。本项目只使用本机回环部分，无需导入其他软件的续签或分流规则。

## 六、本机配对

1. 机主同意在本机截图和模拟触控后，打开「Skydive → 设置 → 手机控制」，点「继续」或「重新连接」，按需允许本地网络。有可用配对跳到第 3 步。若出现多个设备，由机主确认这台 iPhone。
2. 首次配对点「开始配对」。停留至六位码出现，机主自己记住。进入 iPhone「设置 → 隐私与安全性 → 开发者模式 → 与 Skydive 配对」，按提示由机主输入锁屏密码和这一次的配对码。不要在聊天里输入数字。超时就返回应用生成新码。
3. 返回 Skydive，保持 Wi-Fi 开启、目标屏幕点亮，等「屏幕已连接」「触控已就绪」同时出现，再点「完成」。明确提示连接 Xcode 时参照[设备支持检查](troubleshooting.md#xcode)。
4. 若「正在检查 iPhone」后反复「请重试」，即使只提示 Wi-Fi，先核实回环、权限和开发者模式，退出镜像，真机解锁全屏重试一次。仍失败就进入[独立排查流程](troubleshooting.md#retry)。先查 Mac，机主同意只读查询且确认唯一有线目标后再运行 `python3 tools/check-skydive-device.py`。不要盲目重签、改订阅或清配对。
5. 回环路由、Mac 设备支持、Skydive 配对、屏幕和触控送达分别验证。检测脚本通过后仍要在手机上看结果。一次只让机主处理当前一步，默认不开语音共享和消息发送。

<a id="test"></a>
## 七、请在真机上验收

退出 iPhone 镜像和其他远程控制，结束共享。全屏显示 Skydive。一次只测一个方向，手机保持静止。双屏设备要在内外屏分别测。下面的测试在手机本地进行，无需发出语音会话。

| Skydive 设置入口 | 操作 | 通过标准 |
| --- | --- | --- |
| 测试麦克风 | 允许麦克风并说话 5 秒 | 检测到声音 |
| 测试手机控制 | 亮屏等待 | 显示屏幕捕获正常，方向、分辨率合理 |
| 测试本机点按 | 开始本机测试，松手，不按中间的目标 | 提示测试目标已收到点按 |
| 测试分区滚动 | 点测试左栏，等结束，再点测试右栏 | 两次均只有指定列表移动，另一栏未动 |
| 测试文字输入与发送 → 测试普通搜索输入 | 保持测试框可见，不要手动打字 | 完整出现 `skydive84`，无需剪贴板或消息发送权限 |
| 可选的「测试中文和回车」 | 本人确认可以覆盖剪贴板，开启「中文与长文本输入」，在测试页运行 | 完整出现「你好，Duo 84 👍」，测试页显示收到回车 |
| 再测麦克风 | 说话 5 秒 | 仍能检测到声音 |

中文输入会暂用系统剪贴板并尝试恢复原内容，内容可能经 [Apple 通用剪贴板](https://support.apple.com/zh-cn/102430) 同步到其他设备。请先留存重要内容。两项输入测试都只操作本页，无需开启「允许确认后发送消息」。如果只出现 `V`，停止测试，参考[文字输入排查](../App/DUO-84.md)。本地通过后仍需在目标应用确认光标、输入法及粘贴权限。

## 八、语音控制是可选的最后一步

机主愿意把**整个屏幕、可见通知和麦克风**共享给 OpenAI 时再做。收起私人内容。机主点「连接 ChatGPT」，在 OpenAI 页面自行登录，仔细查看授权范围。登录成功不保证有对应服务访问权。机主点「开始会话」并确认分享，等到聆听状态。

先说「打开计算器，按数字 7」。观察能否离开 Skydive，计算器是否实际显示 7。验证分区时选择无敏感信息、真实可滚动的双栏页面，说明只动左栏或右栏，避免控制现实设备。每次只说一条指令，等画面停稳。**返回 Skydive 仍可能在共享，完成后必须点停止**。切换屏幕或方向前先停止，切换后新开会话。打开多任务后台是可选实验，默认关闭，测试前考虑最近应用预览的隐私。

搜索与发送消息分别处理。机主选择测试实际搜索时，使用无敏感内容的空白搜索框，观察输入词和匹配结果。不要用回车提交未确认的消息。在「设置 → 操作批准」中，「逐次确认」默认只写草稿，机主开启「允许确认后发送消息」后需再口头确认。「帮我批准」和「完全访问」均可能按明确要求直接发送。改动下次会话生效。升级可能保留旧设置，部署时不要自行更改。真实消息不在默认验收范围内，详见[微信发送](troubleshooting.md#sending)。模型可能误判，开关也无法识别所有应用中点按的含义，请全程监督。

## 九、续签、退出和交接

免费个人团队的描述文件通常自签发起 7 天有效，建议第 6 天核对。用原账号、相同应用标识处理方式和同一 IPA 覆盖续签。续签后复核可打开、配对和本机测试。不要为续签清除原数据。见 [Apple 个人团队限制](https://developer.apple.com/help/account/basics/about-your-developer-account/) 和 [Sideloadly](https://sideloadly.io/)。

结束会话后 VPN 仍可能保持连接。使用期间要保持支持回环的 VPN，结束后按机主选择恢复。效果不符合预期时参照[恢复流程](troubleshooting.md#restore)。验收记录只写状态和错误类别，不保存设备或账号资料。
