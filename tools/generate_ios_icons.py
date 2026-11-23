#!/usr/bin/env python3
"""生成 iOS 占位图标 PNG（纯标准库，无需第三方依赖）。

背景：本仓库通过 GitHub 快照推送上传，该通道只接受 UTF-8 文本文件，
二进制图片（AppIcon / LaunchImage 的 PNG）无法随快照入库，因此不放在
仓库里；改为在 Codemagic 构建开始时由本脚本按 Contents.json 的要求
现场生成占位图。只生成缺失的文件，已有真实图标不会被覆盖。

用法：python3 tools/generate_ios_icons.py [项目根目录，默认当前目录]
"""

import json
import os
import struct
import sys
import zlib

# App 图标占位色：深蓝
APP_ICON_RGBA = (27, 58, 107, 255)
# 启动图占位：1x1 全透明
LAUNCH_RGBA = (255, 255, 255, 0)


def write_png(path, width, height, rgba):
    """写一张纯色 RGBA PNG。"""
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


def generate_for_catalog(catalog_dir, rgba):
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
        print(f"已生成：{target} ({width}x{height})")


def main():
    root = sys.argv[1] if len(sys.argv) > 1 else os.getcwd()
    appicon = os.path.join(
        root, "ios/Runner/Assets.xcassets/AppIcon.appiconset"
    )
    launch = os.path.join(
        root, "ios/Runner/Assets.xcassets/LaunchImage.imageset"
    )
    for catalog, rgba in ((appicon, APP_ICON_RGBA), (launch, LAUNCH_RGBA)):
        if os.path.isdir(catalog):
            generate_for_catalog(catalog, rgba)
        else:
            print(f"目录不存在，跳过：{catalog}")


if __name__ == "__main__":
    main()
