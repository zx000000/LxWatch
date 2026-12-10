#!/usr/bin/env python3
"""重新生成 LxWatch 的占位图标（蓝渐变 + 白色声波条）。

GitHub 快照推送不支持二进制文件，图标 PNG 不随首次推送入库；
在 Mac 上克隆仓库后运行一次即可恢复三处图标：

    pip install pillow
    python3 tools/gen_icon.py

三处写的是同一张 1024x1024 图。
"""
from PIL import Image, ImageDraw

SIZE = 1024
TOP = (59, 130, 246)      # #3B82F6
BOTTOM = (29, 78, 216)    # #1D4ED8
BAR = (255, 255, 255)

def make_icon() -> Image.Image:
    img = Image.new("RGB", (SIZE, SIZE))
    px = img.load()
    for y in range(SIZE):
        t = y / (SIZE - 1)
        c = tuple(int(TOP[i] + (BOTTOM[i] - TOP[i]) * t) for i in range(3))
        for x in range(SIZE):
            px[x, y] = c
    d = ImageDraw.Draw(img, "RGBA")
    # 7 根声波条，高度按正弦起伏，圆角
    heights = [0.34, 0.58, 0.82, 1.00, 0.72, 0.48, 0.28]
    n = len(heights)
    gap = SIZE // 16
    bw = (SIZE - gap * (n + 1)) // n
    for i, h in enumerate(heights):
        x0 = gap + i * (bw + gap)
        bh = int(SIZE * 0.52 * h)
        y0 = (SIZE - bh) // 2
        d.rounded_rectangle([x0, y0, x0 + bw, y0 + bh], radius=bw // 2, fill=BAR)
    return img

if __name__ == "__main__":
    icon = make_icon()
    for path in (
        "Assets/AppIcon-1024.png",
        "LxWatch/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png",
        "LxWatchWatch/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png",
    ):
        icon.save(path)
        print("已生成", path)
