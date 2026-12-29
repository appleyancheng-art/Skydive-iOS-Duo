# Windows 电脑怎样配合 iPhone

本项目在 Mac 上整理。已从 Sideloadly 官网下载 Windows 64 位安装程序并核对文件格式、SHA-256，未在 Windows 上运行、签名或连接真机。请勿将 Windows 路径当作已完成的实机测试。

## 取得部署包

已有含 `payload\Skydive-Duo-b84-OriginalIcon-unsigned.ipa`、 `tools\check-skydive-device.py` 和 `tests\test_device.py` 的新版目录可直接验包。仅有仓库链接时，用 PowerShell 在可写工作目录下载[完整部署包](https://github.com/appleyancheng-art/Skydive-iOS-Duo/releases/download/v0.30.0-duo.84/Skydive-Duo-b84-Kit.zip)和清单。无需安装 Git、Python 或 Xcode。

```powershell
$ErrorActionPreference = "Stop"
$base = "https://github.com/appleyancheng-art/Skydive-iOS-Duo/releases/download/v0.30.0-duo.84"
$kit = "Skydive-Duo-b84-Kit.zip"
$dir = New-Item -ItemType Directory -Path ("Skydive-84-" + [guid]::NewGuid().ToString("N"))
Set-Location -LiteralPath $dir.FullName
foreach ($file in @("RELEASE-SHA256.txt", $kit)) {
    Invoke-WebRequest -UseBasicParsing -Uri "$base/$file" -OutFile $file
}
$hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $kit).Hash.ToLowerInvariant()
if ((Get-Content -LiteralPath "RELEASE-SHA256.txt") -notcontains "$hash  $kit") {
    throw "ZIP checksum mismatch"
}
Expand-Archive -LiteralPath $kit -DestinationPath .
Set-Location -LiteralPath .\Skydive-Duo-b84
if ((Get-FileHash -LiteralPath .\tools\check.ps1 -Algorithm SHA256).Hash -ne "1c0e8e50ce60674af6627a17a346a4d368b070c7b856b5aa649472486b379cfc") {
    throw "Unexpected build 84 validator"
}
Get-Location
```

## 验包和签名

1. 先阅读[校验脚本](../tools/check.ps1)，在解压后的根目录执行文件检查。通过后可在资源管理器打开 `Start.html` 查看回环、配对和验收步骤。网页中的电脑命令适用于 Mac。

```powershell
.\tools\check.ps1
```

2. 升级或续签前先[确认回环版本](install.md#edition)，勿用普通版替换正在依赖的内置 VPN。沿用原账号和标识从旧版覆盖升级。已能打开构建 84 就跳过签名工具和重装，不降级。否则复用已安装的 Sideloadly，或从 [Sideloadly 官网](https://sideloadly.io/) 获取 [Windows 64 位程序](https://sideloadly.io/SideloadlySetup64.exe)。对照其 Windows 说明检查 Apple 组件、iTunes 和 iCloud 版本。已有软件冲突时先由机主决定，切勿静默卸载。
3. 下载新程序时另做校验。把以下参数换成本机实际下载路径。

```powershell
.\tools\check.ps1 -Installer "$HOME\Downloads\SideloadlySetup64.exe"
```

若本地执行策略不允许脚本，保持原策略，改用下列只读命令，将结果与 [SHA256SUMS](../SHA256SUMS) 及下方快照逐个核对。

```powershell
Get-FileHash -Algorithm SHA256 .\payload\Skydive-Duo-b84-OriginalIcon-unsigned.ipa
Get-FileHash -Algorithm SHA256 .\config\Skydive-Loopback.yaml
Get-FileHash -Algorithm SHA256 "$HOME\Downloads\SideloadlySetup64.exe"
```

官网 64 位下载文件快照为 `1cce6847671dcdc625e3db17cf57ba0ae9a3788597750b6a7d74e08572acfeb1`。下载程序有可能更新，若不一致先核实版本和来源。

4. 机主同意后安装并打开 Sideloadly，数据线接入、解锁 iPhone，信任本人电脑。把 `payload` 内的 IPA 拖入，按[安装手册第三步起](install.md)签名和配置。Windows 没有这里用到的 Apple「iPhone 镜像」，手机步骤由机主执行。
5. 已能本机控制就跳过 Xcode。若提示准备开发者映像，或「正在检查 iPhone」后反复「请重试」，先检查回环、权限与真机解锁状态。仍失败时按[设备支持排查](troubleshooting.md#retry)在机主可用的 Mac 上复核。Windows 文件校验不检查 Apple 开发者服务，不要因此重新签名或清除配对。
