#!/bin/bash
# Execute production Swift command decoding, preflight, Return, text, tap and
# rejection branches with local fakes for video, input and the remote service.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
swiftc -swift-version 6 -emit-module -emit-library -module-name CellUse Sources/CellUse/*.swift -o "$tmp/libCellUse.dylib" -emit-module-path "$tmp/CellUse.swiftmodule"
python3 - "$tmp/SendChecks.swift" <<'PY'
from pathlib import Path
import sys
live=Path("Examples/CellUseDemo/GlideLive.swift").read_text()
def between(a,b):
    assert live.count(a)==1, a
    i=live.index(a)
    return live[i:live.index(b,i)]
template=Path("Tests/MessageSend/SendChecks.swift.in").read_text()
for key,code in {
    'CLASSIFY':between('            let launch = QuickLaunch.parse(body)','            // Text replies never'),
    'PRECHECK':between('                let promptedClick =','                // The server can batch'),
    'FRESH':between('                issue = transition != current ? .screenChanged','                let verticalDrag ='),
    'RETURN':between('                } else if actionKind == .send && sendButton == nil {','                } else if actionKind == .gesture {'),
    'INPUT':between('                } else if !car, let text = GlideCursor.pastes(body) {','                if tapped {\n                    chain.tapped'),
    'FAIL':between('                let preflight = !car','                if queued, feedback.instant, kind'),
    'PUBLISH':between('                    if textDraft.awaitingReview {','                    frameGate.signal()')
}.items():
    assert template.count('/*'+key+'*/')==1
    # A deterministic clock, no OS key presses, no user defaults or clipboard.
    code=code.replace('ProcessInfo.processInfo.systemUptime','Clock.time').replace('Date()', 'Clock.date')
    code=code.replace('UserDefaults.standard.bool(forKey:DuoText.clipboardSetting)','self.pasteEnabled')
    code=code.replace('UserDefaults.standard.bool(forKey:DuoText.sendSetting)','self.enabled')
    template=template.replace('/*'+key+'*/',code)
assert 'UserDefaults.standard' not in template
Path(sys.argv[1]).write_text(template)
PY
swiftc -swift-version 6 -I "$tmp" -L "$tmp" -lCellUse -Xlinker -rpath -Xlinker "$tmp" Examples/CellUseDemo/{DuoText,GlideAccount,AccountUsage,BrowserLogin,GlideCommands,TouchGesture,GlideDiagnostics}.swift "$tmp/SendChecks.swift" -o "$tmp/check"
"$tmp/check"
