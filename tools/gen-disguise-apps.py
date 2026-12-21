#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""生成密盾「伪装壳」形象列表（默认产出原创通用形象；可选个性化导出清单）。

两种模式
--------
1) 默认模式（无参数运行）：
   产出 306 个「原创抽象图标 + 去标识化通用名称 + 合成包名」形象，全部为程序化
   生成的虚构数据，不读取任何私有/外部输入，可重复构建：同一个 index 恒定产出
   完全相同的图标与文字（纯确定性算法，不使用随机源）。

2) 个性化模式（--source <app-icon-export 输出目录>）：
   从你本机运行 tools/app-icon-export 导出的清单（apps.json + icons/*.png）生成
   个性化形象，label / packageName / 图标直接采用导出数据。

⚠ 隐私警告：个性化清单记录了你设备上安装的应用（应用名、包名、图标），属于个人
   隐私数据，仅限本机用于生成自己的伪装形象；禁止提交进仓库、公开发布或分发。
   默认模式绝不触碰任何真实应用数据，开源快照中的形象应始终保持默认模式产物。

输出
----
  - app/lib/data/disguise_apps.g.dart                          Dart 元数据（搜索/预览用）
  - app/assets/disguise_apps/icons/NNN.webp                    Flutter 预览图（128×128）
  - app/android/app/src/main/res/drawable-nodpi/disguise_app_NNN.webp
                                                               Android 桌面别名图标（192×192）
  - AndroidManifest.xml 中 .DisguiseAppNNN 的 android:label   （只改 label 属性本身）

注意：android/.../DisguiseApps.kt 的 COUNT 与 id/alias 映射不在本脚本写入范围；
默认 306 项时与之天然一致。若用 --source 生成了不同数量的形象，需要人工核对
该 Kotlin 常量与 Manifest 的 activity-alias 数量（各固定为 306）。
"""
from __future__ import annotations

import argparse
import colorsys
import json
import math
import re
import sys
from pathlib import Path
from xml.sax.saxutils import escape

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "app"
DART_OUT = APP / "lib" / "data" / "disguise_apps.g.dart"
ASSET_DIR = APP / "assets" / "disguise_apps" / "icons"
RES_DIR = APP / "android" / "app" / "src" / "main" / "res" / "drawable-nodpi"
MANIFEST = APP / "android" / "app" / "src" / "main" / "AndroidManifest.xml"

ASSET_SIZE = 128   # App 内预览缩略图边长
RES_SIZE = 192     # Android 启动器图标边长
CANVAS = 1024      # 超采样画布边长（先画大图再缩，保证边缘平滑）
GENERIC_COUNT = 306

# 去标识化名称：类别词 × 变体词，全部为通用词，不含任何真实厂商/应用/品牌名。
CATEGORIES = [
    "时钟", "日历", "相册", "音乐", "视频", "笔记", "天气", "相机",
    "计算器", "文件", "邮件", "浏览器", "地图", "指南针", "录音", "画板",
    "翻译", "扫描", "跑步", "记账", "阅读", "魔方", "数独", "钢琴",
    "沙漏", "星空", "灯塔", "纸飞机",
]
VARIANTS = [
    "极简", "复古", "晨光", "暮色", "青蓝", "暖阳",
    "月白", "流金", "雾灰", "晴空", "夜曲", "轻风",
]


# ---------------------------------------------------------------------------
# 图标生成（全部原创抽象几何图形，不模仿任何真实应用的 logo / 配色 / 造型）
# ---------------------------------------------------------------------------

def hsl(h: float, s: float, l: float, a: int = 255) -> tuple[int, int, int, int]:
    """HSL（h 为角度，s/l 为 0..1）→ Pillow 用的 RGBA 元组。"""
    r, g, b = colorsys.hls_to_rgb((h % 360.0) / 360.0, l, s)
    return (int(round(r * 255)), int(round(g * 255)), int(round(b * 255)), a)


def generic_label(index: int) -> str:
    """第 index 个（1 起）形象的去标识化通用名称：类别·变体，306 个互不重复。"""
    i = index - 1
    cat = CATEGORIES[i % len(CATEGORIES)]
    var = VARIANTS[((i % len(CATEGORIES)) * 7 + i // len(CATEGORIES)) % len(VARIANTS)]
    return f"{cat}·{var}"


def generic_package(index: int) -> str:
    """明显合成的占位包名（非真实应用包名）。"""
    return f"com.disguise.app{index:03d}"


# 主图形/副图形：抽象几何基元。index 以不同步长取模打散组合，互质步长保证覆盖。
MAIN_SHAPES = [
    "circle", "ring", "triangle", "diamond", "square", "half", "capsule",
    "hexagon", "rings", "stripes", "dots", "cross", "sector", "wave", "chevron",
]
SUB_SHAPES = [
    "circle", "ring", "square", "triangle", "dots", "capsule", "diamond", "half",
]


def _shape_points_star(cx: float, cy: float, r: float, n: int, start: float) -> list[tuple[float, float]]:
    return [
        (
            cx + r * math.sin(math.radians(start + 360.0 * k / n)),
            cy - r * math.cos(math.radians(start + 360.0 * k / n)),
        )
        for k in range(n)
    ]


def draw_shape(
    draw: ImageDraw.ImageDraw,
    kind: str,
    cx: float,
    cy: float,
    r: float,
    color: tuple[int, int, int, int],
) -> None:
    """在画布上绘制一个抽象几何基元（含清空式内圈、粗弧线等）。"""
    if kind == "circle":
        draw.ellipse([cx - r, cy - r, cx + r, cy + r], fill=color)
    elif kind == "ring":
        draw.ellipse([cx - r, cy - r, cx + r, cy + r], fill=color)
        inner = r * 0.54
        # 直接覆写为全透明，抠出内圈（不依赖底色）。
        draw.ellipse([cx - inner, cy - inner, cx + inner, cy + inner], fill=(0, 0, 0, 0))
    elif kind == "triangle":
        draw.polygon(_shape_points_star(cx, cy, r * 1.16, 3, 0.0), fill=color)
    elif kind == "diamond":
        draw.polygon(_shape_points_star(cx, cy, r * 1.18, 4, 0.0), fill=color)
    elif kind == "square":
        draw.rounded_rectangle([cx - r, cy - r, cx + r, cy + r], radius=r * 0.3, fill=color)
    elif kind == "half":
        draw.pieslice([cx - r, cy - r, cx + r, cy + r], start=180, end=360, fill=color)
    elif kind == "capsule":
        draw.rounded_rectangle(
            [cx - r * 1.15, cy - r * 0.55, cx + r * 1.15, cy + r * 0.55],
            radius=r * 0.55,
            fill=color,
        )
    elif kind == "hexagon":
        draw.polygon(_shape_points_star(cx, cy, r * 1.12, 6, 30.0), fill=color)
    elif kind == "rings":
        # 两层带缺口的粗弧环（开口方向相反）。刻意避开任何单方向三重弧组合，
        # 防止与常见信号/Wi-Fi 类通用标志造型相近。
        width = max(2, int(r * 0.17))
        draw.arc([cx - r, cy - r, cx + r, cy + r], start=140, end=400, fill=color, width=width)
        rr = r * 0.56
        draw.arc([cx - rr, cy - rr, cx + rr, cy + rr], start=265, end=525, fill=color, width=width)
    elif kind == "stripes":
        for k in range(3):
            y = cy - r * 0.78 + k * r * 0.78
            draw.rounded_rectangle(
                [cx - r * 1.12, y - r * 0.15, cx + r * 1.12, y + r * 0.15],
                radius=r * 0.15,
                fill=color,
            )
    elif kind == "dots":
        for dx, dy in ((-1, -1), (1, -1), (-1, 1), (1, 1), (0, 0)):
            dr = r * 0.27
            px, py = cx + dx * r * 0.62, cy + dy * r * 0.62
            draw.ellipse([px - dr, py - dr, px + dr, py + dr], fill=color)
    elif kind == "cross":
        t = r * 0.5
        draw.rounded_rectangle(
            [cx - r * 1.12, cy - t * 0.55, cx + r * 1.12, cy + t * 0.55],
            radius=t * 0.55,
            fill=color,
        )
        draw.rounded_rectangle(
            [cx - t * 0.55, cy - r * 1.12, cx + t * 0.55, cy + r * 1.12],
            radius=t * 0.55,
            fill=color,
        )
    elif kind == "sector":
        draw.pieslice([cx - r, cy - r, cx + r, cy + r], start=205, end=335, fill=color)
    elif kind == "wave":
        top = [
            (cx - r * 1.12 + 2.24 * r * k / 12, cy - r * 0.42 + math.sin(k / 12 * 2 * math.pi) * r * 0.5)
            for k in range(13)
        ]
        bottom = [
            (x, y + r * 0.78) for x, y in reversed(top)
        ]
        draw.polygon(top + bottom, fill=color)
    elif kind == "chevron":
        draw.polygon(
            [
                (cx - r * 1.05, cy - r * 1.05),
                (cx + r * 0.35, cy),
                (cx - r * 1.05, cy + r * 1.05),
                (cx - r * 0.3, cy + r * 1.05),
                (cx + r * 1.1, cy),
                (cx - r * 0.3, cy - r * 1.05),
            ],
            fill=color,
        )
    else:  # 兜底：实心圆
        draw.ellipse([cx - r, cy - r, cx + r, cy + r], fill=color)


def icon_style(index: int) -> dict:
    """由 index 推导全部视觉参数（确定性种子，纯算术，无随机源）。"""
    i = index
    # 色相按黄金角步进均匀铺满色环；饱和度/亮度做周期性规律变化。
    hue_bg = (i * 137.508) % 360.0
    hue_fg = (hue_bg + 148.0 + ((i * 29) % 116)) % 360.0
    hue_ac = (hue_bg + 206.0 + ((i * 17) % 88)) % 360.0
    return {
        "bg_top": hsl(hue_bg, 0.30 + 0.14 * ((i * 7) % 5) / 4, 0.90 - 0.035 * ((i * 3) % 3)),
        "bg_bottom": hsl(hue_bg, 0.32 + 0.14 * ((i * 7) % 5) / 4, 0.80 - 0.045 * ((i * 5) % 4) / 3),
        "deco": hsl(hue_bg, 0.34, 0.72 - 0.06 * ((i * 2) % 3), 70),
        "fg": hsl(hue_fg, 0.44 + 0.22 * ((i * 11) % 6) / 5, 0.52 + 0.12 * ((i * 13) % 5) / 4),
        "accent": hsl(hue_ac, 0.52 + 0.18 * ((i * 19) % 5) / 4, 0.72 - 0.14 * ((i * 23) % 4) / 3),
        "main_shape": MAIN_SHAPES[(i * 7) % len(MAIN_SHAPES)],
        "sub_shape": SUB_SHAPES[(i * 5 + 1) % len(SUB_SHAPES)],
        "rot": ((i * 37) % 12) * 15,
        "layout": (i * 3) % 4,
        "deco_kind": (i * 2) % 3,
        "main_r": 0.19 + 0.035 * ((i * 5) % 4),
    }


def render_icon(index: int) -> Image.Image:
    """渲染第 index 个原创抽象形象（超采样 RGBA 画布，返回 1024×1024）。"""
    style = icon_style(index)
    s = CANVAS
    # 1) 圆角方形底 + 竖向渐变。
    grad = Image.new("RGBA", (1, s))
    gp = grad.load()
    top, bottom = style["bg_top"], style["bg_bottom"]
    for y in range(s):
        t = y / (s - 1)
        gp[0, y] = tuple(int(round(top[c] + (bottom[c] - top[c]) * t)) for c in range(4))
    # 竖向渐变由 1 像素宽色条整列拉伸得到，NEAREST 无插值误差且远快于逐像素填充。
    grad = grad.resize((s, s), Image.Resampling.NEAREST)
    mask = Image.new("L", (s, s), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, s - 1, s - 1], radius=int(s * 0.22), fill=255)
    grad.putalpha(mask)

    # 2) 低对比装饰（斜条纹 / 点阵 / 无），只做纹理，不构成任何具象标识。
    deco = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    dd = ImageDraw.Draw(deco)
    if style["deco_kind"] == 1:
        for k in range(3):
            x0 = s * (0.05 + 0.32 * k)
            dd.polygon(
                [(x0, s), (x0 + s * 0.12, s), (x0 + s * 0.44, 0), (x0 + s * 0.32, 0)],
                fill=style["deco"],
            )
    elif style["deco_kind"] == 2:
        for gy in range(4):
            for gx in range(4):
                px, py = s * (0.14 + 0.24 * gx), s * (0.14 + 0.24 * gy)
                pr = s * 0.022
                dd.ellipse([px - pr, py - pr, px + pr, py + pr], fill=style["deco"])
    deco.putalpha(Image.composite(deco.getchannel("A"), Image.new("L", (s, s), 0), mask))
    grad = Image.alpha_composite(grad, deco)

    # 3) 主图形（可旋转）+ 副图形 + 柔光高光。
    layouts = ((0.5, 0.5), (0.44, 0.46), (0.56, 0.54), (0.5, 0.44))
    cx, cy = s * layouts[style["layout"]][0], s * layouts[style["layout"]][1]
    r = s * style["main_r"]

    main_layer = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    draw_shape(ImageDraw.Draw(main_layer), style["main_shape"], cx, cy, r, style["fg"])
    if style["rot"]:
        main_layer = main_layer.rotate(style["rot"], resample=Image.BICUBIC, center=(cx, cy))
    grad = Image.alpha_composite(grad, main_layer)

    sub_layer = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    sx = s * (0.72 if style["layout"] % 2 == 0 else 0.28)
    sy = s * (0.72 if style["layout"] < 2 else 0.28)
    draw_shape(ImageDraw.Draw(sub_layer), style["sub_shape"], sx, sy, r * 0.38, style["accent"])
    grad = Image.alpha_composite(grad, sub_layer)

    glow = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    gr = r * 0.42
    ImageDraw.Draw(glow).ellipse(
        [cx - gr - r * 0.22, cy - gr - r * 0.26, cx + gr - r * 0.22, cy + gr - r * 0.26],
        fill=(255, 255, 255, 34),
    )
    grad = Image.alpha_composite(grad, glow)
    return grad


def build_icon(entry: dict, index: int) -> Image.Image:
    """默认模式为原创渲染；个性化模式直接取导出 PNG。"""
    if entry.get("src") is not None:
        return Image.open(entry["src"]).convert("RGBA")
    return render_icon(index)


# ---------------------------------------------------------------------------
# 个性化清单读取（--source 模式）
# ---------------------------------------------------------------------------

def read_apps(source: Path) -> list[dict]:
    """读取 app-icon-export 的导出清单（apps.json + icons/*.png）。"""
    raw = json.loads((source / "apps.json").read_text(encoding="utf-8"))
    apps = raw.get("apps") if isinstance(raw, dict) else raw
    if not isinstance(apps, list) or not apps:
        raise SystemExit(f"apps.json 无 apps 列表: {source}")
    clean: list[dict] = []
    seen_packages: set[str] = set()
    for a in apps:
        name = str(a.get("name", "")).strip()
        package = str(a.get("package", "")).strip()
        rel = str(a.get("file", "")).strip()
        if not name or not package or not rel:
            continue
        src = source / rel
        if not src.exists():
            print(f"[skip] 图标缺失: {rel}")
            continue
        if package in seen_packages:
            continue
        seen_packages.add(package)
        clean.append({"label": name, "package": package, "src": src})
    if not clean:
        raise SystemExit("没有可用的应用图标")
    return clean


# ---------------------------------------------------------------------------
# 文本产物
# ---------------------------------------------------------------------------

def dart_escape(s: str) -> str:
    return s.replace("\\", "\\\\").replace("'", "\\'").replace("$", "\\$")


def xml_attr(s: str) -> str:
    # XML 属性值里的双引号转义为字符引用，避免属性被截断。
    quote_entity = '&' + 'quot;'
    return escape(s, {'"': quote_entity})


def build_dart(entries: list[dict]) -> str:
    lines: list[str] = []
    for idx, e in enumerate(entries, 1):
        lines.append(
            "  DisguiseAppOption(\n"
            f"    id: 'app_{idx:03d}',\n"
            f"    label: '{dart_escape(e['label'])}',\n"
            f"    packageName: '{dart_escape(e['package'])}',\n"
            f"    iconAsset: 'assets/disguise_apps/icons/{idx:03d}.webp',\n"
            "  ),"
        )
    return (
        "// GENERATED by tools/gen-disguise-apps.py — do not edit by hand.\n"
        "// 原创通用图标与去标识化名称（默认模式 306 项通用形象），仅用于本机「伪装壳」选择。\n"
        "// 图标为程序化生成的抽象几何图形，名称为通用词组合，包名为合成占位数据，\n"
        "// 全部不指向任何真实应用；个性化模式（--source）会写入本机导出清单的真实标签，\n"
        "// 该产物含设备安装应用信息，禁止提交或公开。\n"
        "// ignore_for_file: constant_identifier_names\n\n"
        "class DisguiseAppOption {\n"
        "  const DisguiseAppOption({\n"
        "    required this.id,\n"
        "    required this.label,\n"
        "    required this.packageName,\n"
        "    required this.iconAsset,\n"
        "  });\n\n"
        "  /// 稳定 id：app_001..app_306；与 AndroidManifest 的 .DisguiseAppNNN 一一对应。\n"
        "  final String id;\n"
        "  final String label;\n"
        "  final String packageName;\n"
        "  final String iconAsset;\n"
        "}\n\n"
        f"const int kDisguiseAppCount = {len(entries)};\n\n"
        "const List<DisguiseAppOption> kDisguiseApps = <DisguiseAppOption>[\n"
        + "\n".join(lines)
        + "\n];\n"
    )


def sync_manifest_labels(entries: list[dict]) -> int:
    """只改 .DisguiseAppNNN 系列 activity-alias 的 android:label 值，其余内容不动。"""
    if len(entries) != GENERIC_COUNT:
        print(
            f"[warn] 形象数量 {len(entries)} 与 Manifest 的 {GENERIC_COUNT} 个 "
            f".DisguiseAppNNN alias 不一致，跳过 label 同步，请人工维护 Manifest。",
        )
        return 0
    text = MANIFEST.read_text(encoding="utf-8")
    pattern = re.compile(
        r'(android:name="\.DisguiseApp(?P<idx>\d{3})"[\s\S]*?android:label=")(?P<old>[^"]*)(")',
    )
    hits = 0

    def repl(m: re.Match[str]) -> str:
        nonlocal hits
        idx = int(m.group("idx"))
        if not 1 <= idx <= len(entries):
            return m.group(0)
        hits += 1
        return m.group(1) + xml_attr(entries[idx - 1]["label"]) + '"'

    updated = pattern.sub(repl, text)
    if hits != GENERIC_COUNT:
        raise SystemExit(f"Manifest 中 .DisguiseAppNNN 的 label 命中 {hits} 个，期望 {GENERIC_COUNT} 个")
    if updated != text:
        MANIFEST.write_text(updated, encoding="utf-8", newline="\n")
    return hits


# ---------------------------------------------------------------------------
# 主流程
# ---------------------------------------------------------------------------

def main() -> int:
    ap = argparse.ArgumentParser(
        description="生成伪装壳形象（默认：原创通用形象；--source：本机导出清单个性化形象）",
    )
    ap.add_argument(
        "--source",
        type=Path,
        default=None,
        help="app-icon-export 的输出目录（含 apps.json + icons/）；缺省为默认通用形象模式。",
    )
    args = ap.parse_args()

    if args.source is None:
        mode = "通用形象（原创数据）"
        entries = [
            {"label": generic_label(i), "package": generic_package(i), "src": None}
            for i in range(1, GENERIC_COUNT + 1)
        ]
    else:
        mode = "个性化导出清单（含本机应用信息，禁止外传）"
        if not (args.source / "apps.json").exists():
            raise SystemExit(f"找不到清单: {args.source / 'apps.json'}")
        entries = read_apps(args.source)

    n = len(entries)
    print(f"模式: {mode}")
    print(f"条目: {n}")

    ASSET_DIR.mkdir(parents=True, exist_ok=True)
    RES_DIR.mkdir(parents=True, exist_ok=True)
    for d, pattern in ((ASSET_DIR, "*.webp"), (RES_DIR, "disguise_app_*.webp")):
        for old in d.glob(pattern):
            old.unlink()

    for idx, e in enumerate(entries, 1):
        im = build_icon(e, idx)
        # App 内预览：128px WebP（网格用 cacheWidth，弹窗 128 显示足够 2x/3x）。
        thumb = im.resize((ASSET_SIZE, ASSET_SIZE), Image.Resampling.LANCZOS)
        thumb.save(ASSET_DIR / f"{idx:03d}.webp", format="WEBP", quality=85, method=4)
        # Android 桌面别名图标：192px WebP（launcher 完整支持，体积远小于 PNG）。
        full = im.resize((RES_SIZE, RES_SIZE), Image.Resampling.LANCZOS)
        full.save(
            RES_DIR / f"disguise_app_{idx:03d}.webp",
            format="WEBP",
            quality=90,
            method=4,
        )

    DART_OUT.write_text(build_dart(entries), encoding="utf-8", newline="\n")
    hits = sync_manifest_labels(entries)

    print(f"dart     -> {DART_OUT.relative_to(ROOT)} ({DART_OUT.stat().st_size} B)")
    print(f"assets   -> {ASSET_DIR.relative_to(ROOT)} "
          f"({sum(p.stat().st_size for p in ASSET_DIR.glob('*.webp')) / 1048576:.2f} MB, {ASSET_SIZE}x{ASSET_SIZE})")
    print(f"res      -> {RES_DIR.relative_to(ROOT)} "
          f"({sum(p.stat().st_size for p in RES_DIR.glob('disguise_app_*.webp')) / 1048576:.2f} MB, {RES_SIZE}x{RES_SIZE})")
    print(f"manifest -> .DisguiseAppNNN label 同步 {hits} 个")
    if args.source is not None:
        print("⚠ 清单含设备安装应用信息，仅限本机使用，禁止提交/公开/分发本次产物。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
