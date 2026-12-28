#!/usr/bin/env python3
"""Read-only local Xcode diagnostics. Python 3.9+, no external modules.

--host-only never enumerates devices. Run without arguments only after the
owner has confirmed the target and authorized a local device status query.
"""
import argparse
import json
import os
from pathlib import Path
import subprocess
import sys


class Pending(Exception):
    """Only pass fixed, sanitized descriptions to this exception."""


class PrivateParser(argparse.ArgumentParser):
    def error(self, message):
        # argparse otherwise echoes unrecognized arguments to the terminal.
        self.exit(2, "待确认  仅支持 --host-only 或不带参数。不要传入设备或账号信息。\n")


def run(args, env):
    try:
        return subprocess.run(args, stdin=subprocess.DEVNULL, capture_output=True, env=env, timeout=45)
    except subprocess.TimeoutExpired:
        raise Pending("命令超时。请在 Xcode 中查看准备进度，稍后再检查。") from None
    except OSError:
        raise Pending("系统工具无法执行。请核对完整 Xcode 的安装与运行权限。") from None


def toolchain():
    if sys.platform != "darwin":
        raise Pending("当前系统不是 macOS。可运行离线测试，真机检查请在连接手机的 Mac 上完成。")
    env = os.environ.copy()
    explicit = env.get("DEVELOPER_DIR", "")
    if explicit:
        paths = [Path(explicit)]
    else:
        current = run(["/usr/bin/xcode-select", "-p"], env)
        selected = current.stdout.decode(errors="replace").strip() if not current.returncode else ""
        paths = ([Path(selected)] if selected.startswith("/") else []) + [
            Path("/Applications/Xcode.app/Contents/Developer")]
    for path in paths:
        if path.suffix == ".app":
            path = path / "Contents/Developer"
        if (path.is_absolute() and (path / "usr/bin/devicectl").is_file()
                and (path / "usr/bin/xcodebuild").is_file()):
            env["DEVELOPER_DIR"] = str(path)
            print("通过  找到含 devicectl 的 Xcode 工具链")
            return env
    raise Pending("未找到同时含 devicectl 与 xcodebuild 的完整 Xcode。请检查安装或仅为本次进程指定 DEVELOPER_DIR。")


def query(env, args, label):
    result = run(["/usr/bin/xcrun", "devicectl", *args, "--timeout", "30",
                  "--json-output", "-"], env)
    if result.returncode:
        raise Pending(label + "查询失败。请在 Xcode 的设备窗口核实连接和准备进度。")
    try:
        doc = json.loads(result.stdout)
        if not isinstance(doc["result"], dict) or doc.get("info", {}).get("outcome", "success") != "success":
            raise ValueError
        return doc["result"]
    except (KeyError, TypeError, AttributeError, ValueError, RecursionError):
        raise Pending(label + "返回格式或状态异常。用 Device Hub 复核，保留现有配对。") from None


def check_host(env):
    first = run(["/usr/bin/xcodebuild", "-checkFirstLaunchStatus"], env)
    if first.returncode:
        raise Pending("首次启动检查返回 %d。请打开 Xcode 核对实际提示，由机主处理许可或验证并等待组件安装。" % first.returncode)
    print("通过  Xcode 首次启动")
    result = query(env, ["list", "preferredDDI"], "Mac 映像")
    platforms = result.get("platforms")
    rows = platforms.get("iOS") if isinstance(platforms, dict) else None
    if isinstance(rows, dict):
        rows = [rows]
    if not isinstance(rows, list) or not rows:
        raise Pending("没有可识别的 iOS 映像记录。请在 Xcode 中核实设备支持及版本。")
    for row in rows:
        meta = row.get("ddiMetadata", row) if isinstance(row, dict) else None
        if (isinstance(meta, dict) and meta.get("contentIsCompatible") is True
                and meta.get("isUsable") is True):
            print("通过  Mac 的 iOS 开发者映像兼容且可用")
            return
    raise Pending("iOS 映像未确认同时兼容且可用。核对 Xcode 版本、组件及返回字段。")


def field(d, key):
    # Old and new fields must agree after normalizing known tagged enums.
    values = []
    for group in ("deviceProperties", "connectionProperties", "hardwareProperties"):
        obj = d.get(group, {})
        if not isinstance(obj, dict):
            return None
        if key in obj:
            values.append(obj[key])
    props = d.get("properties", {})
    if not isinstance(props, dict):
        return None
    for obj in [props, *props.values()]:
        if isinstance(obj, dict) and key in obj:
            value = obj[key]
            if key == "developerModeStatus" and isinstance(value, dict):
                if len(value) != 1:
                    return None
                tag, payload = next(iter(value.items()))
                if tag not in ("enabled", "disabled") or not isinstance(payload, dict):
                    return None
                value = tag
            values.append(value)
    if not values or any(type(v) is not type(values[0]) or v != values[0] for v in values):
        return None
    return values[0]


def check_phone(env):
    devices = query(env, ["list", "devices"], "设备列表").get("devices")
    if not isinstance(devices, list):
        raise Pending("无法识别设备列表。请用 Device Hub 复核。")
    if not devices:
        raise Pending("没有发现设备。检查数据线，重新直连并解锁，按需由机主确认信任。")
    candidates = []
    wireless_phone = False
    for d in devices:
        if not isinstance(d, dict):
            raise Pending("无法识别设备记录。请用 Device Hub 复核。")
        kind, reality, link = (field(d, k) for k in ("deviceType", "reality", "transportType"))
        if reality == "simulator":
            continue
        if link in ("localNetwork", "wireless"):
            if (kind, reality) == ("iPhone", "physical"):
                wireless_phone = True
            continue
        if kind in ("iPad", "appleWatch", "appleTV", "mac"):
            continue
        if (kind, reality, link) != ("iPhone", "physical", "wired"):
            raise Pending("存在无法明确分类的设备。请在 Device Hub 中核对目标和字段。")
        candidates.append(d)
    if not candidates:
        if wireless_phone:
            raise Pending("仅发现无线连接的 iPhone。请用数据线直连目标手机并解锁。")
        raise Pending("未发现有线 iPhone。请核对目标真机及数据线。")
    if len(candidates) > 1:
        raise Pending("发现多台有线 iPhone。请机主只保留目标手机连接，再检查。")
    device_id = candidates[0].get("identifier")
    if (not isinstance(device_id, str) or not device_id or device_id.startswith("-")
            or not device_id.isprintable() or any(c.isspace() for c in device_id)):
        raise Pending("目标设备标识字段不可用。请用 Device Hub 核查。")

    def info(name):
        return query(env, ["device", "info", name, "--device", device_id], name)

    details = info("details")
    if details.get("identifier", device_id) != device_id:
        raise Pending("设备目标发生变化。请重新确认连接。")
    checks = [
        ("有线直连", "transportType", "wired", "重新检查数据线和是否已解锁"),
        ("Mac 信任与配对", "pairingState", "paired", "在真机核对信任提示，保留已有配对"),
        ("Xcode 设备隧道", "tunnelState", "connected", "保持直连并在 Device Hub 查看准备状态"),
        ("开发者模式", "developerModeStatus", "enabled", "由机主核对开发者模式和重启确认"),
        ("手机开发者映像服务", "ddiServicesAvailable", True, "等待 Xcode 完成设备支持准备"),
    ]
    pending = False
    for label, key, expected, hint in checks:
        actual = field(details, key)
        if type(actual) is type(expected) and actual == expected:
            print("通过  " + label)
        else:
            pending = True
            print("待确认  " + label + "。该字段未确认，" + hint + "。")
    if pending:
        raise Pending("请先核实上面的待确认项，不要清除配对。")
    services = info("ddiServices")
    metadata = services.get("ddiMetadata")
    if not isinstance(metadata, dict) or not metadata:
        raise Pending("开发者服务未返回可识别的映像信息。用 Device Hub 复核。")
    if any(k in metadata and metadata[k] is not True for k in ("contentIsCompatible", "isUsable")):
        raise Pending("手机返回的映像状态未确认。用 Device Hub 复核。")
    print("通过  ddiServices 查询。仍需真机确认屏幕已连接、触摸控制就绪。")


def main(host_only=False):
    try:
        env = toolchain()
        check_host(env)
        if host_only:
            print("仅完成 Mac 预检，未检查手机。")
        else:
            check_phone(env)
        return 0
    except Pending as error:
        print("待确认  " + str(error))
        return 1
    except (KeyError, TypeError, AttributeError, ValueError, OSError):
        print("待确认  工具输出或系统环境不兼容，请在 Xcode 设备窗口复核。")
        return 2


def cli(argv=None):
    parser = PrivateParser(description="Skydive 开发者支持只读检查。完整检查须机主授权。", allow_abbrev=False)
    parser.add_argument("--host-only", action="store_true", help="仅检查 Mac，不查询真机")
    return main(parser.parse_args(argv).host_only)


if __name__ == "__main__":
    sys.exit(cli())
