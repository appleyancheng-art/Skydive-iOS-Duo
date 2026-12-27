# Windows 电脑怎样配合 iPhone

本项目在 Mac 上整理。已从 Sideloadly 官网下载 Windows 64 位安装程序并核对文件格式、SHA-256，未在 Windows 上运行、签名或连接真机。请勿将 Windows 路径当作已完成的实机测试。

1. 完整解压部署包，用资源管理器打开 `Start.html`。网页中电脑命令适用于 Mac，Windows 按以下步骤替代。
2. 从 [Sideloadly 官网页面](https://sideloadly.io/) 获取 [Windows 64 位程序](https://sideloadly.io/SideloadlySetup64.exe)。对照其 Windows 说明检查 Apple 组件、iTunes 和 iCloud 版本。已有软件冲突时先由机主决定，切勿静默卸载。
3. 在包根目录的 PowerShell 中阅读并运行检查脚本。第二条可选，请换成本机实际下载路径。

```powershell
.\tools\check.ps1
.\tools\check.ps1 -Installer "$HOME\Downloads\SideloadlySetup64.exe"
```

若本地执行策略不允许脚本，保持原策略，改用下列只读命令，将结果与 [SHA256SUMS](../SHA256SUMS) 及下方快照逐个核对。

```powershell
Get-FileHash -Algorithm SHA256 .\payload\Skydive-Duo-b82-OriginalIcon-unsigned.ipa
Get-FileHash -Algorithm SHA256 .\config\Skydive-Loopback.yaml
Get-FileHash -Algorithm SHA256 "$HOME\Downloads\SideloadlySetup64.exe"
```

官网 64 位下载文件快照为 `1cce6847671dcdc625e3db17cf57ba0ae9a3788597750b6a7d74e08572acfeb1`。下载程序有可能更新，若不一致先核实版本和来源。

4. 机主同意后安装并打开 Sideloadly，数据线接入、解锁 iPhone，信任本人电脑。把 `payload` 内的 IPA 拖入，按[安装手册第三步起](install.md)签名和配置。Windows 没有这里用到的 Apple「iPhone 镜像」，手机步骤由机主执行。
5. 若 Skydive 提示需要准备开发者映像，使用兼容当前系统的 Mac 和 Xcode 进行设备准备。已经安装成功也可能还需要这一步。
