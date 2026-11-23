#!/usr/bin/env python3
"""生成 iOS 应用图标 PNG（从仓库内的 base64 母版解码）。

背景：本仓库通过 GitHub 快照推送上传，该通道只接受 UTF-8 文本文件，
二进制图片无法随快照入库。因此 1024 母版以 base64 文本形式存放在
assets/icon/app_icon_1024.png.b64，构建时由本脚本解码，并按
ios/Runner/Assets.xcassets/AppIcon.appiconset/Contents.json 生成各尺寸 PNG。

缩放工具（二选一，按顺序尝试）：
- macOS（Codemagic 云端 Mac）：系统自带 sips。
- 其他平台：Pillow（本机开发环境有；Codemagic 走 sips，用不到）。

行为：
- 母版存在时：全部尺寸都从母版重新生成（覆盖旧占位图）。
- 母版缺失时：回退到旧行为——只生成缺失的深蓝色占位图。
- LaunchImage 仍用纯标准库生成 1x1 全透明 PNG。
- 生成后逐个校验 PNG 像素尺寸与 Contents.json 是否一致，不一致即报错退出。

用法：
  python3 tools/generate_ios_icons.py [项目根目录，默认当前目录]
  python3 tools/generate_ios_icons.py --from 新图标.webp [项目根目录]
      用新图替换母版：转成 1024 PNG、写 base64 文件、重新生成各尺寸。
      需要 Pillow（pip install pillow）。
"""

import argparse
import base64
import json
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import zlib

# 母版缺失时的占位色：深蓝
APP_ICON_RGBA = (27, 58, 107, 255)
# 启动图占位：1x1 全透明
LAUNCH_RGBA = (255, 255, 255, 0)

# 母版 base64 文件（相对项目根目录）。
MASTER_B64_REL = os.path.join("assets", "icon", "app_icon_1024.png.b64")
MASTER_SIZE = 1024


def write_png(path, width, height, rgba):
    """写一张纯色 RGBA PNG（纯标准库）。"""
    def chunk(typ, data):
        out = struct.pack(">I", len(data)) + typ + data
        out += struct.pack(">I", zlib.crc32(typ + data) & 0xFFFFFFFF)
        return out

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    row = b"\x00" + bytes(rgba) * width
    raw = row * height
    png = (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", ihdr)
        + chunk(b"IDAT", zlib.compress(raw, 9))
        + chunk(b"IEND", b"")
    )
    with open(path, "wb") as f:
        f.write(png)


def parse_size(size_str, scale_str):
    """'83.5x83.5' + '2x' -> (167, 167)。"""
    scale = float(scale_str.rstrip("x"))
    w, h = size_str.lower().split("x")
    return int(round(float(w) * scale)), int(round(float(h) * scale))


def png_dimensions(path):
    """纯标准库读 PNG 的像素尺寸；读不到返回 None。"""
    try:
        with open(path, "rb") as f:
            header = f.read(33)
        if len(header) < 33 or header[:8] != b"\x89PNG\r\n\x1a\n":
            return None
        width, height = struct.unpack(">II", header[16:24])
        return width, height
    except OSError:
        return None


def generate_for_catalog(catalog_dir, rgba):
    """旧行为：只生成缺失的占位图（母版缺失时用）。"""
    contents_path = os.path.join(catalog_dir, "Contents.json")
    with open(contents_path, "r", encoding="utf-8") as f:
        contents = json.load(f)
    for image in contents.get("images", []):
        filename = image.get("filename")
        if not filename:
            continue
        target = os.path.join(catalog_dir, filename)
        if os.path.exists(target):
            print(f"已存在，跳过：{target}")
            continue
        if "size" in image:
            width, height = parse_size(image["size"], image.get("scale", "1x"))
        else:
            # LaunchImage 这类无尺寸条目：原图就是 1x1
            width, height = 1, 1
        write_png(target, width, height, rgba)
        print(f"已生成占位图：{target} ({width}x{height})")


def _resize_with_sips(src, dst, width, height):
    """用 macOS 自带 sips 缩放；成功返回 True，不可用/失败返回 False。"""
    sips = shutil.which("sips")
    if sips is None:
        return False
    result = subprocess.run(
        [sips, "-z", str(height), str(width), src, "--out", dst],
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        print(f"sips 失败（{width}x{height}）：{result.stderr.strip()}")
        return False
    return True


def _resize_with_pil(src, dst, width, height):
    """用 Pillow 缩放；成功返回 True，Pillow 不可用/失败返回 False。"""
    try:
        from PIL import Image
    except ImportError:
        return False
    try:
        with Image.open(src) as im:
            im.convert("RGB").resize(
                (width, height), Image.LANCZOS
            ).save(dst, format="PNG")
    except Exception as e:  # noqa: BLE001 - 缩放失败时回退/报错由上层处理
        print(f"Pillow 缩放失败（{width}x{height}）：{e}")
        return False
    return True


def resize_image(src, dst, width, height):
    """按尺寸缩放 PNG：先 sips 再 Pillow；两个都不可用时抛错。"""
    if _resize_with_sips(src, dst, width, height):
        return
    if _resize_with_pil(src, dst, width, height):
        return
    raise RuntimeError(
        f"无法缩放 {src} 到 {width}x{height}："
        "macOS 请用 sips，其他平台请安装 Pillow（pip install pillow）"
    )


def decode_master(root):
    """把 base64 母版解码成临时 1024 PNG，返回临时文件路径；母版缺失返回 None。"""
    b64_path = os.path.join(root, MASTER_B64_REL)
    if not os.path.isfile(b64_path):
        return None
    with open(b64_path, "r", encoding="utf-8") as f:
        raw = base64.b64decode("".join(f.read().split()))
    fd, tmp_path = tempfile.mkstemp(suffix=".png")
    with os.fdopen(fd, "wb") as f:
        f.write(raw)
    return tmp_path


def generate_app_icons_from_master(catalog_dir, master_png):
    """从 1024 母版生成 AppIcon.appiconset 全部尺寸；1024 本身直接复制母版。"""
    contents_path = os.path.join(catalog_dir, "Contents.json")
    with open(contents_path, "r", encoding="utf-8") as f:
        contents = json.load(f)
    generated = []
    for image in contents.get("images", []):
        filename = image.get("filename")
        if not filename or "size" not in image:
            continue
        width, height = parse_size(image["size"], image.get("scale", "1x"))
        target = os.path.join(catalog_dir, filename)
        if width == MASTER_SIZE and height == MASTER_SIZE:
            shutil.copyfile(master_png, target)
        else:
            resize_image(master_png, target, width, height)
        generated.append((target, width, height))
        print(f"已生成：{target} ({width}x{height})")
    # 逐个校验像素尺寸与 Contents.json 一致。
    for target, width, height in generated:
        actual = png_dimensions(target)
        if actual != (width, height):
            raise RuntimeError(
                f"尺寸校验失败：{target} 应为 {width}x{height}，实际为 {actual}"
            )
    print(f"尺寸校验通过：{len(generated)} 个文件")


def replace_master(root, source_image):
    """用新图替换母版：转成 1024 PNG 并写 base64 文件。需要 Pillow。"""
    try:
        from PIL import Image
    except ImportError:
        raise RuntimeError(
            "替换母版需要 Pillow（pip install pillow）"
        ) from None
    with Image.open(source_image) as im:
        master = im.convert("RGB").resize(
            (MASTER_SIZE, MASTER_SIZE), Image.LANCZOS
        )
    fd, tmp_path = tempfile.mkstemp(suffix=".png")
    with os.fdopen(fd, "wb") as f:
        master.save(f, format="PNG")
    with open(tmp_path, "rb") as f:
        raw = f.read()
    os.unlink(tmp_path)
    b64 = base64.b64encode(raw).decode("ascii")
    lines = [b64[i : i + 76] for i in range(0, len(b64), 76)]
    b64_path = os.path.join(root, MASTER_B64_REL)
    os.makedirs(os.path.dirname(b64_path), exist_ok=True)
    with open(b64_path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    print(f"母版已更新：{b64_path}（{len(raw)} 字节 PNG，base64 {len(b64)} 字符）")
    return b64_path


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--from", dest="source", default=None,
                        help="用新图替换母版（webp/png），需要 Pillow")
    parser.add_argument("root", nargs="?", default=os.getcwd(),
                        help="项目根目录，默认当前目录")
    args = parser.parse_args(argv)

    root = args.root
    appicon = os.path.join(
        root, "ios/Runner/Assets.xcassets/AppIcon.appiconset"
    )
    launch = os.path.join(
        root, "ios/Runner/Assets.xcassets/LaunchImage.imageset"
    )

    if args.source:
        replace_master(root, args.source)

    master_png = decode_master(root)
    if master_png is not None:
        print(f"母版已解码：{os.path.join(root, MASTER_B64_REL)}")
        try:
            generate_app_icons_from_master(appicon, master_png)
        finally:
            os.unlink(master_png)
    elif os.path.isdir(appicon):
        print("未找到母版，回退到占位图模式")
        generate_for_catalog(appicon, APP_ICON_RGBA)
    else:
        print(f"目录不存在，跳过：{appicon}")

    if os.path.isdir(launch):
        generate_for_catalog(launch, LAUNCH_RGBA)
    else:
        print(f"目录不存在，跳过：{launch}")


if __name__ == "__main__":
    main()
