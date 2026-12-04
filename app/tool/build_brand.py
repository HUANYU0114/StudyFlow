"""Rebuild the StudyFlow ribbon mark and platform icons with Pillow."""

import re
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "assets" / "brand"
RES = ROOT / "android" / "app" / "src" / "main" / "res"
SCALE = 4
SIZE = 128 * SCALE

# Paths use absolute M/L/C/Z coordinates on the same 128-unit grid.
SHAPES = [
    ("M 25 60 C 12 44 24 29 45 23 C 68 16 96 12 108 19 C 125 29 110 49 88 54 C 101 47 111 39 108 30 C 97 25 74 30 52 36 C 35 41 25 51 25 60 Z", "#b29ce5", "#7975ca"),
    ("M 38 43 C 35 43 33 45 33 48 L 33 54 C 33 56 35 57 37 56 L 47 53 C 49 52 50 51 50 49 L 51 41 C 51 39 49 39 47 40 Z", "#eeeafa", "#c7c5ee"),
    ("M 58 37 C 55 38 54 40 54 42 L 53 48 C 53 51 55 52 57 51 L 68 48 C 70 48 71 46 71 44 L 72 36 C 72 34 70 33 68 34 Z", "#f2ecff", "#cdc6ef"),
    ("M 78 33 C 75 34 74 35 74 38 L 73 44 C 73 46 75 47 77 46 L 87 44 C 90 43 91 42 91 40 L 92 33 C 92 30 90 30 88 31 Z", "#f2ecff", "#c1c4ed"),
    ("M 14 102 C 15 90 34 76 62 72 C 47 77 26 86 22 100 C 20 107 23 112 29 115 C 18 113 13 109 14 102 Z", "#c9baf1", "#a1aeeb"),
    ("M 34 91 L 46 86 C 48 85 49 86 49 88 L 48 97 C 48 99 47 100 45 101 L 33 104 C 31 105 30 104 31 101 L 32 94 C 32 93 33 92 34 91 Z", "#edeafb", "#c9c9ef"),
    ("M 56 83 L 68 79 C 71 78 73 80 72 82 L 71 92 C 71 94 69 95 67 96 L 54 100 C 52 100 51 99 51 97 L 53 87 C 53 85 54 84 56 83 Z", "#c1aff0", "#a197df"),
    ("M 55 89 L 57 87 L 60 90 L 66 84 L 68 86 L 60 94 Z", "#ffffff", "#ffffff"),
    ("M 29 46 C 15 65 35 71 58 76 C 78 81 96 85 95 95 C 92 100 87 105 78 107 C 104 105 114 89 108 77 C 102 64 81 61 59 56 C 39 52 28 50 35 40 C 31 42 30 44 29 46 Z", "#6f69bc", "#b3a3eb"),
    ("M 108 78 C 118 93 105 107 84 112 C 61 118 37 116 19 125 C 34 107 63 99 84 94 C 103 90 110 86 108 78 Z", "#9d86dd", "#8dacdf"),
    ("M 54 15 C 55 12 58 11 60 12 C 63 13 63 15 62 18 L 60 27 C 59 30 57 31 54 30 C 52 29 51 27 52 25 Z", "#c6afea", "#8c80d1"),
    ("M 77 11 C 78 8 80 7 83 8 C 85 9 86 11 85 14 L 83 23 C 82 26 80 27 77 26 C 74 25 74 23 75 20 Z", "#c6afea", "#8c80d1"),
]


def points(path):
    tokens = iter(re.findall(r"[MLCZ]|\d+", path))
    polygon = []
    for command in tokens:
        if command == "Z":
            break
        if command in ("M", "L"):
            polygon.append((int(next(tokens)), int(next(tokens))))
            continue
        p0 = polygon[-1]
        p1, p2, p3 = [(int(next(tokens)), int(next(tokens))) for _ in range(3)]
        for step in range(1, 25):
            t = step / 24
            w = 1 - t
            polygon.append(tuple(
                w**3 * a + 3 * w**2 * t * b + 3 * w * t**2 * c + t**3 * d
                for a, b, c, d in zip(p0, p1, p2, p3)
            ))
    return [(round(x * SCALE), round(y * SCALE)) for x, y in polygon]


def blend(start, end, t):
    first = bytes.fromhex(start[1:])
    last = bytes.fromhex(end[1:])
    return tuple(round(a * (1 - t) + b * t) for a, b in zip(first, last))


def draw_mark():
    mark = Image.new("RGBA", (SIZE, SIZE))
    for path, first, last in SHAPES:
        mask = Image.new("L", mark.size)
        ImageDraw.Draw(mask).polygon(points(path), fill=255)
        bounds = mask.getbbox()
        width, height = bounds[2] - bounds[0], bounds[3] - bounds[1]
        gradient = Image.new("RGBA", (width, height))
        draw = ImageDraw.Draw(gradient)
        for row in range(height):
            draw.line((0, row, width, row), fill=blend(first, last, row / max(height - 1, 1)))
        gradient.putalpha(mask.crop(bounds))
        mark.alpha_composite(gradient, bounds[:2])
    return mark


def placed(mark, size, canvas, fraction):
    side = round(size * fraction)
    component = mark.resize((side, side), Image.Resampling.LANCZOS)
    canvas.alpha_composite(component, ((size - side) // 2, (size - side) // 2))
    return canvas


def launcher_asset(mark, size):
    tile = Image.new("RGBA", (size, size))
    ImageDraw.Draw(tile).rounded_rectangle(
        (1, 1, size - 2, size - 2), radius=round(size * .23), fill="#f0edfa",
        outline="#dbd8ef",
    )
    return placed(mark, size, tile, .80)


def main():
    mark = draw_mark()
    mark.resize((192, 192), Image.Resampling.LANCZOS).save(ASSETS / "mark.png", optimize=True)
    gradients = "\n".join(
        f'    <linearGradient id="r{i}" x2="0" y2="1"><stop stop-color="{a}"/>'
        f'<stop offset="1" stop-color="{b}"/></linearGradient>'
        for i, (_, a, b) in enumerate(SHAPES)
    )
    paths = "\n".join(f'  <path d="{path}" fill="url(#r{i})"/>' for i, (path, _, _) in enumerate(SHAPES))
    (ASSETS / "mark.svg").write_text(
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 128 128">\n'
        f'  <defs>\n{gradients}\n  </defs>\n{paths}\n</svg>\n', encoding="utf-8"
    )
    for density, size in [("mdpi", 48), ("hdpi", 72), ("xhdpi", 96), ("xxhdpi", 144), ("xxxhdpi", 192)]:
        legacy = RES / f"mipmap-{density}"
        legacy.mkdir(parents=True, exist_ok=True)
        launcher_asset(mark, size).save(legacy / "ic_launcher.png", optimize=True)
        foreground = RES / f"drawable-{density}"
        foreground.mkdir(parents=True, exist_ok=True)
        frame = round(size * 108 / 48)
        placed(mark, frame, Image.new("RGBA", (frame, frame)), .58).save(
            foreground / "launcher_foreground.png", optimize=True
        )
    ico = ROOT / "windows" / "runner" / "resources" / "app_icon.ico"
    launcher_asset(mark, 256).save(
        ico, sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)]
    )


if __name__ == "__main__":
    main()
