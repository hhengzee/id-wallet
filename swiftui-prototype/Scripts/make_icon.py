#!/usr/bin/env python3
"""生成原型图标：白底黑色卡片 + 细线条锁 + 芯片（贴近正式版图标描述）。

用法：python3 Scripts/make_icon.py
输出：App/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png
"""
from pathlib import Path

from PIL import Image, ImageDraw

SIZE = 1024
OUT = (
    Path(__file__).resolve().parent.parent
    / "App/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"
)


def main() -> None:
    img = Image.new("RGB", (SIZE, SIZE), (255, 255, 255))
    d = ImageDraw.Draw(img)

    # 黑色卡片
    d.rounded_rectangle([132, 262, 892, 762], radius=84, fill=(18, 18, 20))
    # 卡片顶部细线
    d.line([132, 372, 892, 372], fill=(255, 255, 255), width=6)

    # 芯片（细线条）
    d.rounded_rectangle([222, 452, 402, 582], radius=28, outline=(255, 255, 255), width=10)
    d.line([222, 517, 402, 517], fill=(255, 255, 255), width=8)
    d.line([312, 452, 312, 582], fill=(255, 255, 255), width=8)

    # 锁（左上，细线条）：锁梁 + 锁体 + 锁孔
    d.arc([232, 172, 392, 352], start=180, end=360, fill=(18, 18, 20), width=22)
    d.rounded_rectangle([202, 262, 422, 442], radius=36, fill=(255, 255, 255), outline=(18, 18, 20), width=18)
    d.ellipse([292, 322, 332, 362], fill=(18, 18, 20))
    d.line([312, 352, 312, 398], fill=(18, 18, 20), width=18)

    OUT.parent.mkdir(parents=True, exist_ok=True)
    img.save(OUT)
    print(f"wrote {OUT} ({OUT.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
