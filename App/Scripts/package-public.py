"""Package the unsigned personal build with the original icon without machine-specific build roots.
Run after an unsigned build as described in README.md. No credentials are used.
"""
import argparse
import hashlib
import os
from pathlib import Path
import plistlib
import re
import shutil
import stat
import subprocess
import tempfile
import zipfile

root = Path(__file__).resolve().parents[1]
parser=argparse.ArgumentParser()
parser.add_argument("--embedded",action="store_true",help="Verify the build with a separately provisioned packet tunnel")
parser.add_argument("--derived-data",default=".build/DerivedData")
args=parser.parse_args()
products=root / args.derived_data / "Build/Products/Debug-iphoneos"
original = products / "CellUseDemo.app"
suffix = "NetworkExtension" if args.embedded else "OriginalIcon"
out = root / f".build/Skydive-Duo-b84-{suffix}-unsigned.ipa"
base = "Payload/CellUseDemo.app/"
def check(ok, msg):
    if not ok:
        raise SystemExit(msg)
def run(*cmd):
    return subprocess.check_output(["xcrun", *cmd], text=True)
def clean(path):
    before = run("otool", "-L", path)
    headers = run("otool", "-l", path)
    check("LC_CODE_SIGNATURE" not in headers, "Expected an unsigned binary")
    if path.suffix == ".dylib":
        run("strip", "-S", path)
    rpath = str(products / "PackageFrameworks")
    if rpath in headers:
        run("install_name_tool", "-delete_rpath", rpath, path)
    data = path.read_bytes()
    prefix = os.fsencode(root)
    # Restrict substitutions to NUL-terminated Swift diagnostic filenames.
    if prefix in data:
        fields = [x for x in data.split(b"\0") if prefix in x]
        check(all(x.startswith(prefix + b"/") and x.endswith(b".swift") for x in fields),
              "Unexpected source paths in binary")
        m = re.search(r"sectname __cstring\s+segname __TEXT\s+addr \S+\s+size (0x[0-9a-fA-F]+)\s+offset (\d+)", run("otool", "-l", path))
        check(m, "Cannot locate Swift strings")
        start = int(m.group(2))
        end = start + int(m.group(1), 16)
        section = data[start:end]
        check(section.count(prefix) == len(fields) == data.count(prefix), "Path outside __cstring")
        alias = b"/src/Duo".ljust(len(prefix), b"_")
        check(len(prefix) == len(alias), "Use a longer source directory")
        path.write_bytes(data[:start] + section.replace(prefix, alias) + data[end:])
    check(before == run("otool", "-L", path), "Unexpected change in linked libraries")
    check("@executable_path/Frameworks" in run("otool", "-l", path), "Missing framework path")
    check("arm64" in run("lipo", "-archs", path), "Missing device slice")

with tempfile.TemporaryDirectory(dir=root/".build") as tmp:
    app = Path(tmp) / original.name
    shutil.copytree(original, app, symlinks=True)
    for name in ("CellUseDemo", "CellUseDemo.debug.dylib"):
        clean(app / name)
    if args.embedded:
        ext = app/"PlugIns/GlideTunnel.appex"
        for binary in [ext/"GlideTunnel", *ext.glob("GlideTunnel.debug.dylib")]:
            if b"/Users/" in binary.read_bytes(): clean(binary)
    tmpipa = Path(tmp) / out.name
    with zipfile.ZipFile(tmpipa, "w", compression=zipfile.ZIP_DEFLATED) as z:
        for path in sorted(app.rglob("*")):
            check(not path.is_symlink(), "Unexpected symlink")
            if path.is_file():
                data = path.read_bytes()
                check(not any(b in data for b in [os.fsencode(Path.home()),os.fsencode(root),
                      b"/Users/", b"/private/var/folders/", b"AVConference.framework/", b"DHAVConferenceReceiver"]),
                      "Private path or unexpected component in " + path.name)
                check("_CodeSignature" not in path.parts and path.suffix != ".mobileprovision", "Signed files found")
                z.write(path, base + path.relative_to(app).as_posix())
    with zipfile.ZipFile(tmpipa) as z:
        check(z.testzip() is None, "ZIP verification failed")
        check(len(z.namelist()) == len(set(z.namelist())), "Duplicate members")
        targets = [("", "com.raynan.celluse"), ("PlugIns/SkydiveActivity.appex/", "com.raynan.celluse.activity")]
        if args.embedded: targets.append(("PlugIns/GlideTunnel.appex/", "com.raynan.celluse.tunnel"))
        extensions={n for n in z.namelist() if n.endswith(".appex/Info.plist")}
        check(extensions == {base+r+"Info.plist" for r,_ in targets if r}, "Wrong extensions for signing profile")
        for rel,bundle in targets:
            info = plistlib.loads(z.read(base + rel + "Info.plist"))
            check((info["CFBundleVersion"],info["CFBundleShortVersionString"],info["CFBundleIdentifier"],
                   info["MinimumOSVersion"]) == ("84","0.30.0",bundle,"27.0"), "Unexpected version")
            check(z.getinfo(base+rel+info["CFBundleExecutable"]).external_attr >> 16 & stat.S_IXUSR, "Executable mode missing")
        for rel in ["NOTICE","LICENSE","THIRD_PARTY_NOTICES.md","Licenses/Swift.md",
                    "SwiftPackages/WebRTC-framework.txt","DeviceHub-MIT.txt","Frameworks/WebRTC.framework/WebRTC"]:
            check(z.getinfo(base+rel).file_size, "Missing " + rel)
        # Compare the compiled launcher icons to the previous personal release.
        original_icons = {
            "AppIcon60x60@2x.png": "4bd515697979d6123bb83d1b9a08e0b8227ffd122436b198fbbc7abc15676c50",
            "AppIcon76x76@2x~ipad.png": "39fd3e7de080e8e0a38ab2bd732f27bee39dc2c2b2c6563fc4a6fc2c85d79bbe",
        }
        for icon, expected in original_icons.items():
            check(hashlib.sha256(z.read(base+icon)).hexdigest() == expected, "Unexpected icon " + icon)
        core = z.read(base+"CellUseDemo.debug.dylib")
        for marker in ("测试普通搜索输入","测试中文和回车","你好，Duo 84 👍","中文与长文本输入","允许确认后发送消息","请核对收件人和草稿，确认发送吗？","测试文字输入与发送","测试分区滚动","多任务后台（实验）","测试本机点按","by @做智能的姚老师","10.7.0.1"):
            check(marker.encode() in core, "Missing " + marker)
        for phrase in ("[[skydive:send]]","[[skydive:send-button X Y]]","WeChat","同一条消息","发送按钮"):
            check(phrase.encode() in core,"Missing message control "+phrase)
        check(b"Never retry or click Send after a submission" not in core, "Old message prohibition still present")
        check(b"LocalView" not in core,"Unexpected interactive stream")
        localized=plistlib.loads(z.read(base+"zh-Hans.lproj/Localizable.strings"))
        for key in ("Full access","Smooth screen","Keep going on long tasks","Think longer","Test microphone"):
            check(localized.get(key), "Missing Chinese translation "+key)
        check("完全访问" in localized.values() and "操作批准".encode() in core, "Missing approval UI")
        for ffi in (b"skydive_paste_begin",b"skydive_paste_finish",b"skydive_paste_poll",
                    b"skydive_touches_begin",b"skydive_touches_cancel",b"skydive_carplay_select",
                    b"skydive_screen_recorded",b"skydive_screen_turn",b"skydive_capture_hold",b"skydive_launch_begin"):
            check(ffi in core,"Missing native symbol "+ffi.decode())
        check(b"skydive_text_stage" not in core,"Old clipboard handler present")
        check("MaoSource/skydive-voice-pilot" in z.read(base+"NOTICE").decode(), "Missing attribution")
    tmpipa.replace(out)
print(hashlib.sha256(out.read_bytes()).hexdigest(),out.name)
