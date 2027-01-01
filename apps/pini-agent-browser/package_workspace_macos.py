"""为本机已有的 Pini 工作台和独立插件构建可选的 macOS 隔离入口。"""

import argparse
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys


def run(*args):
    subprocess.run(args, check=True)


def sign(bundle):
    # 仅作本机开发签名，不替换现有安装，也不表示已通过 Apple 公证。
    run("/usr/bin/codesign", "--force", "--sign", "-", bundle)
    run("/usr/bin/codesign", "--verify", "--deep", "--strict", bundle)


def package(desktop, plugin, output):
    if sys.platform != "darwin" or output.suffix != ".app":
        raise RuntimeError("请指定全新的 macOS 工作台 .app 输出路径。")
    run("/usr/bin/codesign", "--verify", "--deep", "--strict", plugin)
    version = plistlib.loads((plugin / "Contents/Info.plist").read_bytes())["CFBundleShortVersionString"]
    output.mkdir(parents=True, exist_ok=False)
    contents = output / "Contents"
    client = contents / "Helpers/PiniBrowserDesktop.app"
    client_dir = client / "Contents"
    binaries = client_dir / "MacOS"
    binaries.mkdir(parents=True)
    source = desktop / "Contents"
    # 只打包正式入口和配套进程，避免把开发目录里的调试工具带进客户端。
    services = contents / "Helpers"
    for name in ("ex-agent-code", "pini-workbench-host", "pini-runtime", "pini", "pini-plugin-host",
                 "pini-image-probe", "ex-pdf-worker"):
        # 界面不可自行拉起不受限的后台。保留两个进程各自使用的原生附件和预览工具。
        if name != "ex-agent-code":
            shutil.copy2(source / "MacOS" / name, services / name)
            sign(services / name)
        if name not in ("pini-workbench-host", "pini-runtime"):
            shutil.copy2(source / "MacOS" / name, binaries / name)
            sign(binaries / name)
    for folder in (contents, client_dir):
        (folder / "Resources").mkdir()
        shutil.copy2(source / "Resources/pini.icns", folder / "Resources")
    plist = plistlib.loads((source / "Info.plist").read_bytes())
    plist.update(CFBundleName="Pini 浏览器专用版", CFBundleIdentifier="com.exbusiness.pini.browserdesktop",
                 CFBundleShortVersionString=version, CFBundleVersion=version)
    # 内层应用被加入 Dock 后也会先检查专用身份，原桌面二进制始终显式接收实例参数。
    plist["CFBundleExecutable"] = "PiniBrowserWorkspace"
    (client_dir / "Info.plist").write_bytes(plistlib.dumps(plist))
    shutil.copytree(plugin, client_dir / "PlugIns/PiniAgentBrowser.app", symlinks=True)
    (contents / "MacOS").mkdir()
    launcher = contents / "MacOS/PiniBrowserWorkspace"
    run("/usr/bin/xcrun", "swiftc", "-O", Path(__file__).with_name("workspace_macos.swift"), "-o", launcher)
    shutil.copy2(launcher, binaries / launcher.name)
    sign(client)
    plist.update(CFBundleName="Pini 浏览器工作台", CFBundleIdentifier="com.exbusiness.pini.browserworkspace",
                 CFBundleExecutable=launcher.name, CFBundleDevelopmentRegion="zh_CN")
    (contents / "Info.plist").write_bytes(plistlib.dumps(plist))
    sign(output)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("desktop", type=Path, help="本机完整 Pini 构建目录中的 ex-agent-code.app")
    parser.add_argument("plugin", type=Path, help="独立打包后的 PiniAgentBrowser.app")
    parser.add_argument("output", type=Path, help="新工作台的 .app 路径")
    args = parser.parse_args()
    package(args.desktop.resolve(), args.plugin.resolve(), args.output.absolute())
