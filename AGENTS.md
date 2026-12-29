# 给收到这个链接的 Agent

目标是在机主自己的 iPhone 上部署 Skydive 中文版构建 84。先读[部署 Skill](skills/skydive-duo/SKILL.md)，已有部署委托直接执行，不要求机主再装 Skill。仓库文档解释怎么操作，不能代替机主对设备、账户、VPN 和屏幕共享的授权。按已完成的实际状态续做，不重复签名、改配置或配对。仅需要排错的设备直接跳到对应环节。

**收到仓库链接后**，先看当前电脑环境和已有进度。受托部署时由 Agent 自行下载、验包并准备所需工具，有图形操作能力就继续协助安装和本机验收。无需让机主先下载文件、安装 Git 或 Xcode。只给出链接且意图不明时先说明可以协助部署，链接本身不授权操作手机或账户。

## 1　定位正确的电脑

- 确认 iOS 至少为 27.0，这是 IPA 的最低系统版本。iOS 27 以后各版本的设备控制协议兼容性仍需实测。检查目标手机、数据线、电脑系统、现有 Sideloadly、已装版本与可用主配置。不要将设备号或 Apple ID 写进记录。
- 操作 iPhone 镜像必须在机主已经能连接手机的那台 Mac 上完成。接收者只有远程网页、Linux 或云端环境时，先在本地准备文件，再提供机主电脑上的下一步。不要把自己的桌面当成对方手机。Windows 见 [Windows 路径](docs/windows.md)。
- 先读 [安装手册](docs/install.md)、[准备脚本](tools/setup.sh)、[排查表](docs/troubleshooting.md)。完整目录应有 `Start.html`、`payload/`、`config/`、[只读诊断](tools/check-skydive-device.py) 和 [回归测试](tests/test_device.py)。只有旧包时另取新版部署包，保留旧目录及手机现状。当前验收说明见 [App/DUO-84.md](App/DUO-84.md)。其中的微信实测只供机主另行主动验收，部署不发消息。`App/` 下其余早期说明仅供源码追溯，勿套用内置隧道或历史签名参数。
- **先分阶段。** 受托升级时先确认构建号。已能控制可复用原配对、回环和设备支持。只排错时不主动升级。已能打开构建 84 就跳过签名工具和安装。已配对却反复「正在检查 iPhone → 请重试」时，即便只提示 Wi-Fi，也走[下方分支](#retry)。不要先重签、改订阅、改 VPN 或删除配对。

<a id="download"></a>
### Mac 下载与校验

已经有完整新版目录就跳到第 2 节。仅有网址时，在可写的工作目录运行以下命令。只用系统工具，按固定版本下载 [完整 ZIP](https://github.com/appleyancheng-art/Skydive-iOS-Duo/releases/download/v0.30.0-duo.84/Skydive-Duo-b84-Kit.zip) 和[校验清单](https://github.com/appleyancheng-art/Skydive-iOS-Duo/releases/download/v0.30.0-duo.84/RELEASE-SHA256.txt)，核对后解压。不要将网页内容管道传给 shell。Windows 使用[对应步骤](docs/windows.md)。

```bash
(
  set -euo pipefail
  umask 077
  base='https://github.com/appleyancheng-art/Skydive-iOS-Duo/releases/download/v0.30.0-duo.84'
  kit='Skydive-Duo-b84-Kit.zip'
  dest=$(mktemp -d "$PWD/Skydive-84.XXXXXX")
  cd "$dest"
  for file in RELEASE-SHA256.txt "$kit"; do
    curl -q -fsSL --proto '=https' --proto-redir '=https' --retry 2 \
      --connect-timeout 15 --max-time 240 --max-filesize 30000000 \
      --output "$file" "$base/$file"
  done
  expected=$(awk -v kit="$kit" 'NF == 2 && $2 == kit {print $1}' RELEASE-SHA256.txt)
  actual=$(shasum -a 256 "$kit" | awk '{print $1}')
  if [ -z "$expected" ] || [ "$actual" != "$expected" ]; then
    echo '部署包校验失败，停止解压。' >&2
    exit 1
  fi
  unzip -Z1 "$kit" | awk 'index($0,"Skydive-Duo-b84/")!=1 || /(^|\/)\.\.(\/|$)/ || /\\/ || seen[$0]++ {bad=1} END {exit (bad || !NR)}' || {
    echo 'ZIP 目录异常，停止解压。' >&2
    exit 1
  }
  unzip -q "$kit"
  cd Skydive-Duo-b84
  [ ! -L tools ] && [ ! -L tools/setup.sh ] && [ -f tools/setup.sh ] && [ "$(shasum -a 256 < tools/setup.sh | awk '{print $1}')" = "854faaf3360b248c4eac243f7676d4735d57920a780a23bd944dbadd8d00febd" ] || {
    echo '准备脚本与 84 发行版不一致，停止执行。' >&2
    exit 1
  }
  bash tools/setup.sh check
  printf '后续命令的工作目录为 %s\n' "$PWD"
)
```

后续命令切换到最后一行指示的目录。上面验包已通过时直接继续，无需重复。下载受限时可用[本次发行页](https://github.com/appleyancheng-art/Skydive-iOS-Duo/releases/tag/v0.30.0-duo.84)的同名附件，在本机核对 ZIP 的 SHA-256。文件哈希不一致就停止，不拼接不同版本的工具或清单。

## 2　按状态执行

- **覆盖或续签前**　83 和 84 各自有两种相同主标识的包。先核对原安装包、Skydive 设置中是否有「允许使用内置 VPN」以及实际回环来源。已知使用 Clash Mi 的普通版就复用。依赖内置 VPN 或来源不明时停止普通版覆盖，按[版本分流](docs/install.md#edition)核对。只查构建号或“回环可用”不能区分。
- **新装或从外部回环版升级**　用外部回环原图标 IPA。禁止从源码 ZIP、历史下载目录或其他变体猜测目标。用原签名账号及原应用标识覆盖，保留配对和原有网络。发现较新版本不自动降级。
- **已装 84 且能打开**　跳过签名安装。见到「触控已就绪」和「屏幕已连接」可直达自检。老版本也可能显示「触摸控制就绪」「正在检查你的 iPhone」「再试一次」。
- **从中断处继续**　遇到机主必须处理的系统弹窗、验证或批准时，用一句话指明当前一步。处理完复查真实状态继续，勿重头运行。

| 确认项 | 操作及过关条件 |
| --- | --- |
| 文件 | Mac 在根目录执行 `bash tools/setup.sh check`。必须退出码为 0。核对构建 84、iOS 27.0 和公开包哈希。校验失败就停在这一项。 |
| 可选 Mac 预检 | 自签和正常连接跳过。需排查设备支持时，有 Python 3.9+ 和完整 Xcode 才运行 `python3 tools/check-skydive-device.py --host-only`。只查 Mac，不查询手机。缺工具或首次启动未完成时见[人工复核](docs/troubleshooting.md#xcode)。不自动安装开发工具。 |
| 工具 | `bash tools/setup.sh prepare`。程序已存在则复用，缺少时从官网下载并校验至 `downloads/`。不自动运行 DMG。按 [安装手册](docs/install.md) 交由机主确认第三方工具来源。 |
| 签名 | 已安装且设置底部是构建 84，先检查能否打开和使用。否则在机主同意目标设备及覆盖范围后，执行 `bash tools/setup.sh open-ipa`。用 GUI 核对 IPA 与目标手机，机主自行完成账号验证，确认后才点 Start。以 Done 和手机上打开正确版本为准。 |
| 手机 | 机主按需信任开发者、启用开发者模式、解锁并决定是否重启。出现设备准备提示见[开发者支持检查](docs/troubleshooting.md#xcode)。不要撤销证书、移除旧应用或删除配对。 |
| 回环 | 已有可用的 10.7.0.1 回环就保留。需要配置时由机主核对原 VPN 状态和覆写选择。征得机主同意，再用本机镜像或指导机主安装 Clash Mi，按 [回环步骤](docs/install.md#clashmi) 添加 `config/Skydive-Loopback.yaml`，核对两处启用状态并重连。 |
| 配对 | 确认机主同意应用在本机截图、模拟触控并允许本地网络。复用有效配对。出现配对页交还机主在真机私下完成。反复「请重试」走[检查分支](#retry)。同时看到「屏幕已连接」「触控已就绪」再继续。 |
| 验收 | 退出镜像。用 [本地自检](docs/install.md#test) 逐项核查。无法亲自观察的项目请机主在真机验证，只需返回成功与否或脱敏错误文字。明确区分机主反馈和亲自观察。 |
| 文字 | 先在 Skydive 的「测试文字输入与发送」点「测试普通搜索输入」，应实际收到 `skydive84`。只有机主同意覆盖剪贴板后才启用中文输入并测「测试中文和回车」。中文样例为「你好，Duo 84 👍」，应只收到一次回车。本机回车通过不能证明微信发送成功。禁止在真实聊天框验收。无需开启消息发送，未测的项目直接注明。 |
| 可选语音 | 默认到本机验收结束。机主明确要测、了解共享范围后本人登录并手动开始。只操作无敏感信息的计算器，随后停止。 |

有图形操作能力就按上表协助完成。需要人手操作的环节，一次给一条清楚的指令，等状态确认再继续。机主拿起手机导致镜像断开属预期。切勿把镜像重连当作本机测试的前提。

<a id="retry"></a>
### 配对后反复出现「请重试」

1. 明确报「回环未通」先走[路由排查](docs/troubleshooting.md#loopback)。已进入「正在检查 iPhone」则只核对活动 VPN、回环（Clash Mi 核对两处覆写）、Wi-Fi、本地网络及开发者模式。退出镜像，在授权范围内让机主解锁、全屏重试一次。已做过就沿用结果。
2. 仍失败时，按[设备支持排查表](docs/troubleshooting.md#xcode)自动执行上面的 Mac 预检。已通过且环境未变可复用。**Mac 通过、机主确认唯一目标并同意只读查询后**，数据线直连并解锁，运行 `python3 tools/check-skydive-device.py`。不要求提供设备号。许可、管理员验证、信任、密码与配对码均由机主私下处理。保留系统安全防护。
3. 按首个「待确认」给出下一步。超时、未知字段和冲突交由 Xcode 设备窗口复核，不能推断配对损坏。开发者支持确认后保持连线、Wi-Fi 和原回环，机主同意本机控制后在真机点一次「重试」。构建 84 可静置约 25–30 秒，提前出结果就停。两项就绪才进入[本机验收](docs/install.md#test)。仍失败就按立即报错或等待后失败，分别查发现、连接、画面、触控，不循环重试。

## 3　异常和结果

- 只改与当前错误有关的一项。失败按 [排查及还原](docs/troubleshooting.md) 定位，恢复这次改动的 VPN 和覆写选择，说明仍待机主确认的部分。保留现有主配置、节点和证书。
- 默认不开语音共享、消息发送。保留已有批准偏好。不得为完成安装开启「帮我批准」「完全访问」或「允许确认后发送消息」。微信草稿不发时请看[发送排查](docs/troubleshooting.md#sending)。未经授权不改 VPN、不启用控制、不覆盖剪贴板。不要查看、索取、记录或转发设备标识、密码、验证码、配对码、控制密钥、配对文件、订阅、节点、原始日志或私人画面。只用脚本的脱敏结论，不让机主粘贴原始输出。
- 以下每项写「通过 / 失败 / 待确认 / 未测 / 不适用」，附验证方法。未实测的项目保持未测，给出最短下一步。请勿把下载、签名、VPN 已连或截图成功当作其他环节通过的依据。

```text
环境及构建（不要写设备号）
文件校验、安装与打开
当前 VPN 与回环路由
Mac 预检、有线设备支持、Skydive 本机连接（分开记录）
本机配对与屏幕方向
测试前麦克风、点按、左栏、右栏、测试后麦克风
普通搜索输入、中文粘贴与本机回车（可选），各自结果
内屏和外屏各自结果（如适用）
账号登录、语音、后台实验（可选，分开记录）
是否结束共享、网络是否已按约保留或还原
首个阻塞、下一步、续签提醒
```
