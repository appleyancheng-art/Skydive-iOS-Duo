#!/bin/bash
# Run from a writable workspace. This only downloads, unpacks and verifies the fixed release.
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
