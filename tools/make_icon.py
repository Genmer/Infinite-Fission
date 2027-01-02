# -*- coding: utf-8 -*-
"""「无限裂变」简约贴纸风启动器图标 / 开屏徽标 / 局内贴纸生成管线（Pillow + NumPy + SciPy）。

源稿（已定稿的三张简约扁平矢量贴纸原画，#EEF3FF 晴空糖果风格 + #22254A 深藏青描边 + 白色模切贴纸边）：
  - Concept 2（主图标 & 开屏）: 三角翼哨兵-9 + 青金裂变弧刃 + 星芒
  - Concept 1（局内贴纸 1）  : 斜切裂变球 + 轨道星环
  - Concept 3（局内贴纸 3）  : 战舰一分为三金色分裂弹 vs 珊瑚小怪

产出至 assets/icons/（保持 export_presets.cfg / export_artifact_gate.py 契约）：
  icon_192.png             192×192 RGB   主图标（晴空蓝白渐变 + 简约白云 + 居中贴纸）
  icon_bg_432.png          432×432 RGB   Android 自适应背景（晴空渐变 + 底部柔和白云）
  icon_fg_432.png          432×432 RGBA  Android 自适应前景（透明底，严格落在中心 264×264 安全区 [84..348]）
  splash_432.png           432×432 RGBA  启动闪屏（透明底 + 大号贴纸 + 柔和投影，四角严格 alpha=0）
  sticker_fission_core.png 256×256 RGBA  局内贴纸（Concept 1 裂变球）
  sticker_battle_pop.png   256×256 RGBA  局内贴纸（Concept 3 对战贴纸）
"""
import argparse
import hashlib
import os

import numpy as np
from PIL import Image, ImageDraw, ImageFilter
from scipy import ndimage

DEFAULT_SRC_DIR = "/Users/genmer/.gemini/antigravity/brain/e5ebe8c3-e1ce-4732-916d-6c9a53a2a842"
DEFAULT_M2 = os.path.join(DEFAULT_SRC_DIR, "infinite_fission_icon_1798876428631.jpg")
DEFAULT_M1 = os.path.join(DEFAULT_SRC_DIR, "infinite_fission_icon_1798876429976.jpg")
DEFAULT_M3 = os.path.join(DEFAULT_SRC_DIR, "infinite_fission_icon_1798876436236.jpg")

OUT_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "assets", "icons")

# 对齐 PopPalette.BG (#EEF3FF) 与源稿晴空色
SKY_TOP = (212, 232, 255)      # #D4E8FF
SKY_BOTTOM = (238, 243, 255)   # #EEF3FF（= PopPalette.BG & boot_splash/bg_color）
OUTLINE_INK = (34, 37, 74)     # #22254A


def _is_sky_or_white(rgb_f: np.ndarray) -> np.ndarray:
    """识别晴空淡蓝背景、纯白模切外边与背景白云。"""
    r = rgb_f[..., 0]
    g = rgb_f[..., 1]
    b = rgb_f[..., 2]
    min_c = np.minimum(np.minimum(r, g), b)
    max_c = np.maximum(np.maximum(r, g), b)
    sat = max_c - min_c
    # 纯白/近白（白云、贴纸白边）
    is_white = (min_c > 234.0) & (sat < 20.0)
    # 淡晴空蓝背景（如 [220,236,251] / [227,239,253]）
    is_sky = (
        (min_c > 195.0)
        & (r > 195.0)
        & (b >= r + 6.0)
        & (b >= g)
        & ((b - r) < 48.0)
        & (sat < 52.0)
    )
    return is_white | is_sky


def extract_sticker(src_path: str, rim_px: float = 24.0, keep_min_area: int = 80,
                    pad_px: int = 8) -> Image.Image:
    """从源 JPG 提取干净的 RGBA 白边模切贴纸（距离场抗锯齿 + 零蓝边）。"""
    rgb = np.array(Image.open(src_path).convert("RGB"), dtype=np.float32)
    h, w, _ = rgb.shape

    bg_or_white = _is_sky_or_white(rgb)
    art_mask = ~bg_or_white

    # 去除极小杂点，保留主体以及独立的星芒/子弹等小图标件
    labeled, n_comp = ndimage.label(art_mask)
    if n_comp > 0:
        sizes = np.bincount(labeled.ravel())
        keep = sizes >= keep_min_area
        keep[0] = False
        art_mask = keep[labeled]

    # 填充被描边完全包围的内部纯白/高光孔洞（机器人白脸、怪物白眼、球面高光点、轨道内白区）
    solid_art = ndimage.binary_fill_holes(art_mask)

    # 计算到主体轮廓的欧氏距离场，生成平滑白色模切外边
    dist = ndimage.distance_transform_edt(~solid_art)
    # 模切白边外沿（1.5px 柔顺抗锯齿过渡）
    rim_alpha = np.clip((rim_px + 0.75 - dist) / 1.5, 0.0, 1.0)

    # 主体边缘外扩 1.5px 保留原画 #22254A 描边自身的平滑抗锯齿
    art_blend = np.clip((1.6 - dist) / 1.4, 0.0, 1.0)

    # 外部贴纸边统一纯白，彻底杜绝晴空淡蓝 JPEG 溢色与底部云团残留
    out_rgb = np.empty_like(rgb)
    out_rgb[..., 0] = rgb[..., 0] * art_blend + 255.0 * (1.0 - art_blend)
    out_rgb[..., 1] = rgb[..., 1] * art_blend + 255.0 * (1.0 - art_blend)
    out_rgb[..., 2] = rgb[..., 2] * art_blend + 255.0 * (1.0 - art_blend)

    # 对内部封闭区域中接近源背景淡蓝的残余（若有）只在贴纸白边外处理——这里 solid_art 已保护内部。
    rgba = np.zeros((h, w, 4), dtype=np.uint8)
    rgba[..., :3] = np.clip(out_rgb + 0.5, 0.0, 255.0).astype(np.uint8)
    rgba[..., 3] = np.clip(rim_alpha * 255.0 + 0.5, 0.0, 255.0).astype(np.uint8)

    img = Image.fromarray(rgba, mode="RGBA")
    bbox = img.getbbox()
    if bbox is None:
        raise RuntimeError(f"Sticker extraction produced empty image: {src_path}")
    x0 = max(0, bbox[0] - pad_px)
    y0 = max(0, bbox[1] - pad_px)
    x1 = min(w, bbox[2] + pad_px)
    y1 = min(h, bbox[3] + pad_px)
    return img.crop((x0, y0, x1, y1))


def make_sky_bg(size: int) -> Image.Image:
    """晴空糖果底（#D4E8FF → #EEF3FF 垂直渐变 + 底部简约扁平白云）。"""
    yy = np.linspace(0.0, 1.0, size, dtype=np.float32)[:, None]
    t = np.power(yy, 0.92)
    rgb = np.zeros((size, size, 3), dtype=np.float32)
    for ch in range(3):
        rgb[..., ch] = SKY_TOP[ch] * (1.0 - t) + SKY_BOTTOM[ch] * t
    img = Image.fromarray(np.clip(rgb + 0.5, 0, 255).astype(np.uint8), mode="RGB").convert("RGBA")

    # 底部柔和扁平白云（与 MenuScreen CloudBackdrop 和 Concept 2 原画呼应）
    clouds = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(clouds)
    s = float(size)
    # 远层微透白
    for cx, cy, rx, ry in [
        (0.10, 0.93, 0.19, 0.11),
        (0.30, 0.97, 0.22, 0.10),
        (0.70, 0.97, 0.22, 0.10),
        (0.92, 0.92, 0.18, 0.11),
    ]:
        d.ellipse((s * (cx - rx), s * (cy - ry), s * (cx + rx), s * (cy + ry)),
                  fill=(255, 255, 255, 190))
    # 近层纯白云朵
    for cx, cy, rx, ry in [
        (0.04, 0.97, 0.15, 0.10),
        (0.18, 1.01, 0.16, 0.09),
        (0.84, 1.01, 0.16, 0.09),
        (0.97, 0.96, 0.14, 0.10),
    ]:
        d.ellipse((s * (cx - rx), s * (cy - ry), s * (cx + rx), s * (cy + ry)),
                  fill=(255, 255, 255, 250))
    return Image.alpha_composite(img, clouds).convert("RGB")


def place_sticker(canvas_size: int, sticker: Image.Image, max_side: int,
                  center_y_offset: int = 0,
                  shadow_alpha: int = 0, shadow_offset=(0, 0),
                  shadow_blur: float = 0.0) -> Image.Image:
    """将贴纸等比缩放居中到透明画布，并可选叠加柔和 #22254A 投影。"""
    sw, sh = sticker.size
    scale = max_side / float(max(sw, sh))
    nw = max(1, int(round(sw * scale)))
    nh = max(1, int(round(sh * scale)))
    resized = sticker.resize((nw, nh), Image.LANCZOS)

    canvas = Image.new("RGBA", (canvas_size, canvas_size), (0, 0, 0, 0))
    px = (canvas_size - nw) // 2
    py = (canvas_size - nh) // 2 + center_y_offset

    if shadow_alpha > 0:
        alpha_mask = resized.split()[3]
        sh_layer = Image.new("RGBA", (canvas_size, canvas_size), (0, 0, 0, 0))
        fill = Image.new("RGBA", (nw, nh), (*OUTLINE_INK, shadow_alpha))
        sh_layer.paste(fill, (px + shadow_offset[0], py + shadow_offset[1]), alpha_mask)
        if shadow_blur > 0.0:
            sh_layer = sh_layer.filter(ImageFilter.GaussianBlur(radius=shadow_blur))
        canvas = Image.alpha_composite(canvas, sh_layer)

    canvas.paste(resized, (px, py), resized)
    return canvas


def build_preview(out_dir: str, preview_path: str) -> None:
    """生成综合验收预览图：全部 6 张产物 + 圆形/圆角矩形自适应预览 + 亮/暗底抠图边检查。"""
    icon_192 = Image.open(os.path.join(out_dir, "icon_192.png")).convert("RGBA")
    icon_bg = Image.open(os.path.join(out_dir, "icon_bg_432.png")).convert("RGBA")
    icon_fg = Image.open(os.path.join(out_dir, "icon_fg_432.png")).convert("RGBA")
    splash = Image.open(os.path.join(out_dir, "splash_432.png")).convert("RGBA")
    st1 = Image.open(os.path.join(out_dir, "sticker_fission_core.png")).convert("RGBA")
    st3 = Image.open(os.path.join(out_dir, "sticker_battle_pop.png")).convert("RGBA")

    sheet_w, sheet_h = 1320, 760
    sheet = Image.new("RGB", (sheet_w, sheet_h), (242, 245, 252))
    draw = ImageDraw.Draw(sheet)

    def _paste_card(img: Image.Image, x: int, y: int, box: int, bg_rgb: tuple,
                    round_r: int = 0, label: str = ""):
        tile = Image.new("RGBA", (box, box), (*bg_rgb, 255))
        fitted = img.resize((box, box), Image.LANCZOS)
        tile = Image.alpha_composite(tile, fitted)
        if round_r > 0:
            mask = Image.new("L", (box, box), 0)
            ImageDraw.Draw(mask).rounded_rectangle((0, 0, box - 1, box - 1), radius=round_r, fill=255)
            sheet.paste(tile.convert("RGB"), (x, y), mask)
        else:
            sheet.paste(tile.convert("RGB"), (x, y))
        draw.rectangle((x, y, x + box, y + box), outline=(210, 218, 234), width=1)
        if label:
            draw.text((x, y + box + 8), label, fill=(34, 37, 74))

    # 第一行：icon_192、自适应合成(方/圆角/圆)、splash on #EEF3FF、splash on #1B2B4B
    adaptive = Image.alpha_composite(icon_bg, icon_fg)
    _paste_card(icon_192, 30, 30, 192, (238, 243, 255), label="icon_192.png (RGB)")
    _paste_card(adaptive, 250, 30, 216, (238, 243, 255), round_r=48, label="Adaptive Squircle")
    _paste_card(adaptive, 494, 30, 216, (238, 243, 255), round_r=108, label="Adaptive Circle")
    _paste_card(splash, 738, 30, 260, (238, 243, 255), label="splash_432 on #EEF3FF")
    _paste_card(splash, 1026, 30, 260, (27, 43, 75), label="splash_432 on #1B2B4B (edge check)")

    # 第二行：sticker_fission_core & sticker_battle_pop 在亮底/暗底双检 + icon_fg 安全区框
    _paste_card(st1, 30, 360, 220, (238, 243, 255), label="sticker_fission_core (light)")
    _paste_card(st1, 276, 360, 220, (27, 43, 75), label="sticker_fission_core (dark)")
    _paste_card(st3, 522, 360, 220, (238, 243, 255), label="sticker_battle_pop (light)")
    _paste_card(st3, 768, 360, 220, (27, 43, 75), label="sticker_battle_pop (dark)")

    # 安全区框检验
    fg_dbg = Image.new("RGBA", (432, 432), (238, 243, 255, 255))
    fg_dbg = Image.alpha_composite(fg_dbg, icon_fg)
    dd = ImageDraw.Draw(fg_dbg)
    dd.rectangle((84, 84, 348, 348), outline=(46, 213, 115, 255), width=3)
    bbox = icon_fg.getbbox()
    if bbox:
        dd.rectangle((bbox[0], bbox[1], bbox[2] - 1, bbox[3] - 1), outline=(255, 93, 93, 255), width=2)
    _paste_card(fg_dbg, 1026, 360, 260, (238, 243, 255), label=f"icon_fg safe [84..348] bbox={bbox}")

    os.makedirs(os.path.dirname(preview_path), exist_ok=True)
    sheet.save(preview_path, "PNG")


def _sha256_short(path: str) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        h.update(f.read())
    return h.hexdigest()[:12]


def main() -> int:
    parser = argparse.ArgumentParser(description="Build minimalist sticker icons & splash assets")
    parser.add_argument("--m2", default=DEFAULT_M2)
    parser.add_argument("--m1", default=DEFAULT_M1)
    parser.add_argument("--m3", default=DEFAULT_M3)
    parser.add_argument("--out-dir", default=OUT_DIR)
    parser.add_argument("--preview", default="")
    args = parser.parse_args()

    os.makedirs(args.out_dir, exist_ok=True)

    print("提取 3 张简约模切贴纸...")
    sticker_m2 = extract_sticker(args.m2, rim_px=24.0, keep_min_area=80, pad_px=8)
    sticker_m1 = extract_sticker(args.m1, rim_px=24.0, keep_min_area=80, pad_px=8)
    sticker_m3 = extract_sticker(args.m3, rim_px=22.0, keep_min_area=120, pad_px=8)
    print(f"  M2={sticker_m2.size}  M1={sticker_m1.size}  M3={sticker_m3.size}")

    # 1. icon_bg_432.png（晴空糖果底）
    bg_432 = make_sky_bg(432)
    bg_path = os.path.join(args.out_dir, "icon_bg_432.png")
    bg_432.save(bg_path, "PNG", optimize=True)

    # 2. icon_192.png（主图标：晴空底 + 居中贴纸 + 柔和投影）
    sky_192 = make_sky_bg(384).convert("RGBA")
    fg_192_hi = place_sticker(384, sticker_m2, max_side=318, center_y_offset=-6,
                              shadow_alpha=34, shadow_offset=(0, 8), shadow_blur=8.0)
    icon_192 = Image.alpha_composite(sky_192, fg_192_hi).resize((192, 192), Image.LANCZOS).convert("RGB")
    icon_192_path = os.path.join(args.out_dir, "icon_192.png")
    icon_192.save(icon_192_path, "PNG", optimize=True)

    # 3. icon_fg_432.png（自适应前景：严格落在中心 264×264 安全区 [84..348]）
    fg_432 = place_sticker(432, sticker_m2, max_side=242, center_y_offset=0,
                           shadow_alpha=24, shadow_offset=(0, 5), shadow_blur=5.0)
    fg_bbox = fg_432.getbbox()
    assert fg_bbox is not None, "icon_fg_432 is empty"
    # 安全裁切极低噪点 alpha<=3 的阴影外晕，确保 bbox 严格在 [84..348]
    arr_fg = np.array(fg_432)
    yy, xx = np.mgrid[0:432, 0:432]
    outside_safe = (xx < 84) | (xx >= 348) | (yy < 84) | (yy >= 348)
    arr_fg[outside_safe, 3] = 0
    fg_432 = Image.fromarray(arr_fg, mode="RGBA")
    fg_bbox = fg_432.getbbox()
    assert fg_bbox[0] >= 84 and fg_bbox[1] >= 84 and fg_bbox[2] <= 348 and fg_bbox[3] <= 348, \
        f"icon_fg_432 safe zone violated: {fg_bbox}"
    fg_path = os.path.join(args.out_dir, "icon_fg_432.png")
    fg_432.save(fg_path, "PNG", optimize=True)

    # 4. splash_432.png（启动闪屏：透明底 + 大号贴纸 + 柔和投影，四角严格 alpha=0）
    splash_432 = place_sticker(432, sticker_m2, max_side=364, center_y_offset=-4,
                               shadow_alpha=34, shadow_offset=(0, 8), shadow_blur=10.0)
    sp_arr = np.array(splash_432)
    for cx, cy in ((0, 0), (431, 0), (0, 431), (431, 431)):
        assert sp_arr[cy, cx, 3] == 0, f"splash_432 corner ({cx},{cy}) alpha != 0"
    sp_path = os.path.join(args.out_dir, "splash_432.png")
    splash_432.save(sp_path, "PNG", optimize=True)

    # 5. sticker_fission_core.png（Concept 1 裂变球贴纸）
    st1 = place_sticker(256, sticker_m1, max_side=224, center_y_offset=-2,
                        shadow_alpha=28, shadow_offset=(0, 5), shadow_blur=6.0)
    st1_path = os.path.join(args.out_dir, "sticker_fission_core.png")
    st1.save(st1_path, "PNG", optimize=True)

    # 6. sticker_battle_pop.png（Concept 3 对战贴纸）
    st3 = place_sticker(256, sticker_m3, max_side=224, center_y_offset=-2,
                        shadow_alpha=28, shadow_offset=(0, 5), shadow_blur=6.0)
    st3_path = os.path.join(args.out_dir, "sticker_battle_pop.png")
    st3.save(st3_path, "PNG", optimize=True)

    for p in (icon_192_path, bg_path, fg_path, sp_path, st1_path, st3_path):
        im = Image.open(p)
        print(f"  OK {os.path.basename(p):26s} {im.size} {im.mode:4s} "
              f"{os.path.getsize(p):7d}B sha={_sha256_short(p)}")
    print(f"  icon_fg_432 used_bbox={fg_bbox} (safe [84, 84, 348, 348])")

    if args.preview:
        build_preview(args.out_dir, args.preview)
        print(f"  preview saved: {args.preview}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
