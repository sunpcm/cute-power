#!/usr/bin/env python3
"""从 icon/icon.svg 派生菜单栏用的单色模板图标。

为什么要「派生」而不是直接用 icon.svg：
  icon.svg 是 1024px 的彩色插画 —— 深色圆角方块上 28 根彩色笔画绕插入符放射
  （实测笔画粗细 24~36、长度 76~234、全部排在半径约 237 处）。
  菜单栏图标是 18pt 的单色模板图，把 28 根笔画原样缩到 18px 会糊成一团灰，
  所以这里保留「绕插入符放射」的构图，只留 8 根对角射线并大幅加粗笔画
  （笔画 3.4、插入符 3.8×13.5，都在 36px 空间里量）。

产物（写进 Resources/）：
  MenuBarIcon@2x.png   36px，Retina 菜单栏实际用的就是它
  MenuBarIcon.png      18px，非 Retina 兜底

用法：python3 Tools/make-menu-bar-icon.py
      （需要 Pillow；仓库不改动 icon/ 下的原始设计稿）
"""

import math
import os

from PIL import Image, ImageDraw

# 在 36px 空间里作画，再超采样降下来，边缘才平顺
UNIT = 36
SUPERSAMPLE = 24
CANVAS = UNIT * SUPERSAMPLE

# 射线：8 根等分，但整体偏转 22.5°，让所有射线都走对角方向 ——
# 这样插入符就是画面里唯一的竖线，一眼能认出是「文本插入符」。
RAY_COUNT = 8
RAY_OFFSET_DEG = 22.5
RAY_THICKNESS = 3.4
RAY_RADIUS = 11.4
# 逐根长度按固定次序错落（不是随机），看起来才像设计过的
RAY_LENGTHS = [7.6, 6.8, 7.2, 6.4]

CARET_WIDTH = 3.8
CARET_HEIGHT = 13.5

OUTPUT_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Resources")


def draw_icon() -> Image.Image:
    image = Image.new("L", (CANVAS, CANVAS), 0)
    draw = ImageDraw.Draw(image)
    center = CANVAS / 2

    for index in range(RAY_COUNT):
        angle = math.radians(360.0 / RAY_COUNT * index + RAY_OFFSET_DEG)
        length = RAY_LENGTHS[index % len(RAY_LENGTHS)] * SUPERSAMPLE
        ux, uy = math.cos(angle), math.sin(angle)
        cx = center + ux * RAY_RADIUS * SUPERSAMPLE
        cy = center + uy * RAY_RADIUS * SUPERSAMPLE
        half = length / 2
        x1, y1 = cx - ux * half, cy - uy * half
        x2, y2 = cx + ux * half, cy + uy * half
        radius = RAY_THICKNESS * SUPERSAMPLE / 2
        # 圆头笔画 = 旋转矩形 + 两端的圆帽
        px, py = -uy * radius, ux * radius
        draw.polygon([(x1 + px, y1 + py), (x2 + px, y2 + py),
                      (x2 - px, y2 - py), (x1 - px, y1 - py)], fill=255)
        for ex, ey in ((x1, y1), (x2, y2)):
            draw.ellipse([ex - radius, ey - radius, ex + radius, ey + radius], fill=255)

    width = CARET_WIDTH * SUPERSAMPLE
    height = CARET_HEIGHT * SUPERSAMPLE
    draw.rounded_rectangle(
        [center - width / 2, center - height / 2, center + width / 2, center + height / 2],
        radius=width / 2, fill=255)
    return image


def downscale(image: Image.Image, target: int) -> Image.Image:
    """反复对半缩再收尾。一步从 864px 直接缩到 36px 会把细笔画糊掉。"""
    current = image
    while current.width // 2 >= target * 2:
        current = current.resize((current.width // 2, current.height // 2), Image.LANCZOS)
    return current.resize((target, target), Image.LANCZOS)


def main() -> None:
    icon = draw_icon()
    out = os.path.normpath(OUTPUT_DIR)
    os.makedirs(out, exist_ok=True)
    downscale(icon, 36).save(os.path.join(out, "MenuBarIcon@2x.png"))
    downscale(icon, 18).save(os.path.join(out, "MenuBarIcon.png"))
    print("已生成 %s/MenuBarIcon.png (18px) 与 MenuBarIcon@2x.png (36px)" % out)


if __name__ == "__main__":
    main()
