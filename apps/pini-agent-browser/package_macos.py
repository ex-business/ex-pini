"""将已构建的独立插件打包到新的本地目录，包含 Qt WebEngine 辅助进程。"""

import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys


def run(*args):
    subprocess.run(args, check=True)


def imports(binary):
    lines = subprocess.check_output(["otool", "-L", binary], text=True).splitlines()
    return [line.strip().split(" (compatibility")[0] for line in lines[1:] if line[:1].isspace()]


def include_svg(frameworks, qt):
    # 部分 Homebrew 发行版将 SVG 插件和 Qt 拆开，macdeployqt 找不到其相对路径。
    target = frameworks / "QtSvg.framework"
    if target.exists():
        return
    source = qt / "QtSvg.framework/Versions/A"
    version = target / "Versions/A"
    version.mkdir(parents=True)
    shutil.copyfile(source / "QtSvg", version / "QtSvg")
    (version / "QtSvg").chmod(0o755)
    shutil.copytree(source / "Resources", version / "Resources")
    (target / "Versions/Current").symlink_to("A")
    (target / "QtSvg").symlink_to("Versions/Current/QtSvg")
    (target / "Resources").symlink_to("Versions/Current/Resources")
    run("install_name_tool", "-id", "@rpath/QtSvg.framework/Versions/A/QtSvg", version / "QtSvg")


def localize(binary, frameworks):
    changes = []
    for link in imports(binary):
        if link.startswith(("/System/", "/usr/lib/")):
            continue
        prefix, sep, suffix = link.partition(".framework/")
        name = Path(prefix).name
        target = frameworks / (name + ".framework") / suffix if sep else frameworks / name
        if not target.is_file() or not target.resolve().is_relative_to(frameworks):
            raise RuntimeError(f"应用包缺少依赖 {binary.name} → {link}")
        if target.resolve() == binary.resolve():
            if link.startswith("/"):
                changes.extend(["-id", "@rpath/" + str(target.relative_to(frameworks))])
        elif link.startswith("/") or ("QtWebEngineProcess" in str(binary) and link.startswith("@executable_path/")):
            # 网页进程是独立的可执行文件，不能以主窗口的位置解析依赖。
            relative = os.path.relpath(target, binary.parent)
            changes.extend(["-change", link, "@loader_path/" + relative])
    if changes:
        run("install_name_tool", *changes, binary)
    for link in imports(binary):
        if not link.startswith(("/System/", "/usr/lib/", "@loader_path/", "@executable_path/", "@rpath/")):
            raise RuntimeError(f"仍然依赖外部路径 {binary.name} → {link}")


def package(build, output, qt):
    if sys.platform != "darwin" or not (build / "PiniAgentBrowser.app").is_dir():
        raise RuntimeError("请在 macOS 指定已完成独立构建的浏览器目录。")
    # 只处理新副本。不覆盖已经安装的插件，也不改动工作台或开发机的 Qt 文件。
    output.mkdir(parents=True, exist_ok=False)
    run("cmake", "--install", build, "--prefix", output)
    app = output / "PiniAgentBrowser.app"
    contents = app / "Contents"
    run("macdeployqt", app, "-libpath=" + str(qt), "-no-codesign")
    frameworks = contents / "Frameworks"
    if list(contents.glob("PlugIns/*/*svg*.dylib")):
        include_svg(frameworks, qt)
    magic = {bytes.fromhex(s) for s in ("cffaedfe", "feedfacf", "cafebabe", "cafebabf")}
    for path in contents.rglob("*"):
        if path.is_symlink() or not path.is_file():
            continue
        with path.open("rb") as stream:
            if stream.read(4) in magic:
                localize(path, frameworks)
    resources = contents / "Resources"
    resources.mkdir(exist_ok=True)
    (resources / "qt.conf").write_text("[Paths]\nPlugins = PlugIns\nLibraries = Frameworks\n")
    # 本地自签仅供本机运行，不用作分发公证或开发者身份认证。
    run("codesign", "--force", "--deep", "--sign", "-", app)
    run("codesign", "--verify", "--deep", "--strict", app)
    run("ditto", "-c", "-k", "--keepParent", app, output / "PiniAgentBrowser.zip")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("build", type=Path, help="独立插件的 CMake 构建目录")
    parser.add_argument("output", type=Path, help="尚未创建的输出目录")
    parser.add_argument("--qt-lib", required=True, type=Path, help="Qt 框架所在目录")
    args = parser.parse_args()
    package(args.build.resolve(), args.output.resolve(), args.qt_lib.resolve())
