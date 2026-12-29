#!/bin/bash
# Skydive Duo 84. Review before running. No account, device or network configuration access.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
unset CDPATH
cd -P "$(dirname "$0")/.."
umask 077
ipa=payload/Skydive-Duo-b84-OriginalIcon-unsigned.ipa
yaml=config/Skydive-Loopback.yaml
installer=downloads/SideloadlySetup.dmg
url=https://sideloadly.io/SideloadlySetup.dmg
pin=c6eed83d4de4446389f6e3d4537007e757888cdb5c7763ad3cbcc7227225d470
app=/Applications/Sideloadly.app
fail() { printf '中止 · %s\n' "$*" >&2; exit 1; }
apple() { [ "$(uname -s)" = Darwin ] || fail '此操作需要 macOS。Windows 请读 docs/windows.md。'; }
integrity() {
  [ -f "$1" ] && [ ! -L "$1" ] || fail "文件缺失或为链接 $1"
  got=$(shasum -a 256 < "$1" | awk '{print $1}')
  [ "$got" = "$2" ] || fail "SHA-256 不匹配 $1。请重新取得对应版本，不要继续安装。"
}
verify() {
  for dir in config payload docs docs/assets tools skills skills/skydive-duo skills/skydive-duo/scripts; do
    [ -d "$dir" ] && [ ! -L "$dir" ] || fail "目录缺失或为链接 $dir"
  done
  set -- payload/*.ipa
  [ "$#" -eq 1 ] && [ "$1" = "$ipa" ] || fail 'payload 只能保留本版外部回环 IPA。请在新目录重取 84 完整包。'
  integrity "$ipa" a9573817cc241a80adbe6a066bcc7815b60e0f6f4d704552e513c4c123e57104
  integrity "$yaml" db0bd068d52eebd991d6286a3c78ccc226181e5ef245f32447d302e7e9373d53
  integrity docs/assets/clash-mi.png 1543085abd60613f34fc37bfdfb285b076baf5cb4ab21ce3e6c010cad7886982
  integrity docs/assets/loopback.png c5d05bbf4bd78dee7a54f045bf259a0537ee813acde7b198cf7cbbed3ac25431
  [ -f SHA256SUMS ] && [ ! -L SHA256SUMS ] || fail '校验清单缺失'
  [ -s SHA256SUMS ] && grep -Fq "  $ipa" SHA256SUMS && grep -Fq '  skills/skydive-duo/SKILL.md' SHA256SUMS || fail '请使用 84 同版部署清单'
  shasum -a 256 -c SHA256SUMS || fail '校验清单未通过'
  unzip -tq "$ipa" >/dev/null || fail 'IPA 压缩数据异常'
  if [ "$(uname -s)" = Darwin ]; then
    base=Payload/CellUseDemo.app
    plugins=$(unzip -Z1 "$ipa" | awk '/\.appex\/Info\.plist$/ {print}')
    [ "$plugins" = "$base/PlugIns/SkydiveActivity.appex/Info.plist" ] || fail '扩展列表不符，请选择外部回环版'
    for part in "$base" "$base/PlugIns/SkydiveActivity.appex"; do
      value=$(unzip -p "$ipa" "$part/Info.plist" | plutil -extract CFBundleVersion raw -)
      [ "$value" = 84 ] || fail '主应用或扩展版本不符'
      expected_id=com.raynan.celluse
      if [ "$part" != "$base" ]; then expected_id=$expected_id.activity; fi
      actual_id=$(unzip -p "$ipa" "$part/Info.plist" | plutil -extract CFBundleIdentifier raw -)
      [ "$actual_id" = "$expected_id" ] || fail '签名前的应用或扩展标识不符'
    done
    os=$(unzip -p "$ipa" "$base/Info.plist" | plutil -extract MinimumOSVersion raw -)
    [ "$os" = 27.0 ] || fail 'iOS 最低版本不符'
  fi
  printf '\n文件检查通过 · 构建 84 · iOS 27.0+ · 未签名\n'
  printf '本版使用外部回环，保留已有可用配置。安装文件为 %s\n' "$PWD/$ipa"
  printf '仅验证了本地文件，真机、VPN 和配对状态均未检查。\n'
}
locate_signer() {
  if [ ! -d "$app" ] && [ -d "$HOME/Applications/Sideloadly.app" ]; then
    app="$HOME/Applications/Sideloadly.app"
  fi
  [ -d "$app" ] && [ -f "$app/Contents/Info.plist" ] && [ -x "$app/Contents/MacOS/Sideloadly" ] || return 1
  [ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" = io.sideloadly.sideloadly ] || return 1
  printf '发现 Sideloadly %s。请确认其来源可信。\n' "$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
}
download() {
  [ ! -L downloads ] && [ ! -L "$installer" ] || fail '下载目录或安装包是链接'
  mkdir -p downloads
  if [ ! -e "$installer" ]; then
    tmp=$(mktemp downloads/.sideloadly.XXXXXXXX)
    trap 'rm -f "$tmp"' EXIT
    printf '正在从 Sideloadly 官网下载 Mac 安装包…\n'
    curl -q --fail --show-error --silent --location --proto '=https' --proto-redir '=https' \
      --retry 2 --max-time 180 --max-filesize 80000000 --output "$tmp" "$url" || fail '下载失败，检查网络后重试'
    integrity "$tmp" "$pin"
    mv -n "$tmp" "$installer"
  fi
  integrity "$installer" "$pin"
  hdiutil verify "$installer" >/dev/null || fail 'DMG 文件完整性检查失败'
  printf '官网快照校验通过 · %s\n' "$installer"
  printf '未运行安装程序。机主认可来源后安装，再执行 bash tools/setup.sh open-ipa\n'
}
[ "$#" -le 1 ] || fail '只接受一个操作参数，不接受账号、密码或订阅'
if [ "$#" -eq 0 ]; then set -- check; fi
case "$1" in
  check) verify ;;
  prepare) apple; verify; if ! locate_signer; then download; fi ;;
  fetch-signer) apple; verify; download ;;
  guide) apple; verify; open "$PWD/Start.html" ;;
  open-ipa)
    apple; verify; locate_signer || fail '未识别 Sideloadly，请检查官方安装路径'
    open -a "$app" "$PWD/$ipa"
    printf '已请求载入 IPA。核对窗口中的应用与目标手机。尚未签名或安装。\n' ;;
  *) fail '用法 bash tools/setup.sh check | prepare | fetch-signer | guide | open-ipa' ;;
esac
