# Run with Windows PowerShell or PowerShell 7. Read-only, no external requests.
param([string]$Installer = "")
$ErrorActionPreference = "Stop"
$root = Split-Path $PSScriptRoot -Parent
function Assert-FilePin([string]$itemPath, [string]$expectedHash) {
    $actual = (Get-FileHash -LiteralPath $itemPath -Algorithm SHA256).Hash
    if ($actual -ne $expectedHash) { throw "SHA-256 mismatch for $(Split-Path $itemPath -Leaf). Stop before signing." }
    Write-Output ("OK  " + (Split-Path $itemPath -Leaf))
}
Assert-FilePin (Join-Path $root "payload\Skydive-Duo-b82-OriginalIcon-unsigned.ipa") "c4cd72979a77c15a88dd7dcc2d806bf7d49308897eff877eddbd8642034cc79c"
Assert-FilePin (Join-Path $root "config\Skydive-Loopback.yaml") "db0bd068d52eebd991d6286a3c78ccc226181e5ef245f32447d302e7e9373d53"
foreach ($row in Get-Content -LiteralPath (Join-Path $root "SHA256SUMS")) {
    if ($row -notmatch '^([0-9a-f]{64})  ([a-zA-Z0-9_./-]+)$') { throw "Invalid manifest" }
    $expected = $Matches[1]
    $relative = $Matches[2]
    if ($relative.Contains("..") -or $relative.StartsWith("/")) { throw "Invalid manifest path" }
    Assert-FilePin (Join-Path $root $relative) $expected
}
if ($Installer) {
    Assert-FilePin $Installer "1cce6847671dcdc625e3db17cf57ba0ae9a3788597750b6a7d74e08572acfeb1"
}
Write-Output "Checked files only. Follow docs/windows.md for installation."
