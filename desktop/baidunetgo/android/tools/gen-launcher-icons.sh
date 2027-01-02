#!/usr/bin/env bash
# Generates the launcher-icon mipmap PNGs for the 启动图标 setting.
#
# Five launcher choices ship as activity-aliases in the manifest:
#   classic (default, composed from the official netdisk logo)
#   intl    (国际版 element art)   svip (144 px element art, Mitchell upscale)
#   op      (新年余朵 element art)  original (the existing vector adaptive icon,
#           no PNGs — its alias points straight at @mipmap/ic_launcher)
#
# For every PNG variant we emit the legacy launcher sizes
# (mipmap-{m,h,xh,xxh,xxxh}dpi/ic_launcher_<variant>.png = 48/72/96/144/192)
# and the adaptive foreground bitmaps
# (…/ic_launcher_<variant>_fg.png = 108/162/216/324/432).
#
# The adaptive foreground carries only the art: the cloud, plus the 国际版 /
# 新年余朵 badge and sparkles where the art has them. The white or dark square
# background now lives in the adaptive icon's <background> colour
# (values/colors.xml: ic_launcher_bg_*), so the launcher mask crops the art
# rather than a shrunken square tile, and the art is centred at 55.6 % of the
# 108 dp layer (240 px of the 432 px xxxhdpi layer, 83 % of the 72 dp a launcher
# shows). 原版云朵 is the vector adaptive icon and ships no foreground PNGs.
#
# The 国际版 / 新年余朵 foregrounds are cut out of the art's white background;
# the SVIP cloud takes its silhouette from the crisp 320 px netdisk logo and its
# gold/orange colours from the SVIP art, so it stays sharp at every density.
#
# Usage: gen-launcher-icons.sh <dir-with-source-pngs>
# Sources (read-only, extracted from the installed Baidu Netdisk app):
#   netdisk_logo.png (320x253, transparent cloud)
#   ic_element_appicon_netdisk.png ic_element_appicon_svip.png ic_element_appicon_op.png
# Needs ImageMagick (legacy icons) and Python 3 with Pillow (foregrounds).
set -euo pipefail

SRC="${1:?usage: gen-launcher-icons.sh <source-dir-with-pngs>}"
RES="$(cd "$(dirname "$0")/../app/src/main/res" && pwd)"
MAGICK="${MAGICK:-magick}"

LEGACY=(mdpi:48 hdpi:72 xhdpi:96 xxhdpi:144 xxxhdpi:192)

emit() { # emit <name> <size> <file>
    local name="$1" size="$2" file="$3"
    local dir="$RES/mipmap-$name/ic_launcher_$variant.png"
    mkdir -p "$(dirname "$dir")"
    "$MAGICK" "$file" -resize "${size}x${size}!" -strip -depth 8 "PNG32:$dir"
}

compose_classic() { # compose_classic <size> <outfile>
    local size="$1" out="$2"
    local cloud=$((size * 246 / 432))
    local lift=$((size * 8 / 432))
    local r=$((size * 96 / 432))
    "$MAGICK" -size "${size}x${size}" xc:none \
        -fill white -draw "roundrectangle 0,0 $((size - 1)),$((size - 1)) $r,$r" \
        \( "$SRC/netdisk_logo.png" -resize "${cloud}x" \) \
        -gravity center -geometry "+0-${lift}" -compose over -composite \
        -strip -depth 8 "PNG32:$out"
}

# Legacy launcher icons: the complete rounded-square art, one per density.
for variant in classic intl svip op; do
    tmp="$(mktemp -d)"
    trap 'rm -rf "$tmp"' RETURN
    case "$variant" in
        classic) compose_classic 432 "$tmp/legacy.png" ;;
        intl) cp "$SRC/ic_element_appicon_netdisk.png" "$tmp/legacy.png" ;;
        svip)
            # 144 px source: Mitchell keeps the upscale smooth without ringing.
            "$MAGICK" "$SRC/ic_element_appicon_svip.png" -filter Mitchell \
                -resize 432x432! -strip -depth 8 "PNG32:$tmp/legacy.png" ;;
        op) cp "$SRC/ic_element_appicon_op.png" "$tmp/legacy.png" ;;
    esac
    for e in "${LEGACY[@]}"; do emit "${e%%:*}" "${e##*:}" "$tmp/legacy.png"; done
done

# Adaptive foregrounds: art only, centred at 55.6 % of the 108 dp layer.
python3 - "$SRC" "$RES" <<'PY'
from PIL import Image
import numpy as np
import os, sys

SRC, RES = sys.argv[1], sys.argv[2]
DENSITIES = [('mdpi', 108), ('hdpi', 162), ('xhdpi', 216), ('xxhdpi', 324), ('xxxhdpi', 432)]
FRACTION = 0.5556  # max dimension of the art, relative to the layer

def premul_resize(img, size):
    arr = np.asarray(img.convert('RGBA')).astype('float32') / 255.0
    arr[..., :3] *= arr[..., 3:4]
    pm = Image.fromarray((arr * 255 + 0.5).astype('uint8'), 'RGBA').resize(size, Image.LANCZOS)
    a = np.asarray(pm).astype('float32') / 255.0
    al = a[..., 3:4]
    rgb = np.where(al > 1e-6, a[..., :3] / np.maximum(al, 1e-6), 0)
    out = np.concatenate([np.clip(rgb, 0, 1), al], axis=-1)
    return Image.fromarray((out * 255 + 0.5).astype('uint8'), 'RGBA')

def alpha_bbox(img, thr=10):
    a = np.asarray(img)[..., 3]
    ys, xs = np.where(a > thr)
    return (int(xs.min()), int(ys.min()), int(xs.max()) + 1, int(ys.max()) + 1)

def matte_white(img, bg):
    a = np.asarray(img).astype('float32') / 255.0
    rgb, al = a[..., :3], a[..., 3:4]
    B = np.array(bg, dtype='float32') / 255.0
    diff = (B[None, None, :] - rgb) / np.maximum(B[None, None, :], 1e-6)
    a2 = np.clip(diff.max(axis=-1, keepdims=True), 0, 1)
    a2 = np.where(al < 0.03, 0.0, a2)
    F = np.clip((rgb - (1 - a2) * B[None, None, :]) / np.maximum(a2, 1e-6), 0, 1)
    F = np.where(a2 < 1e-4, 0, F)
    out = np.concatenate([F, np.where(al < 0.03, 0.0, np.minimum(a2, al))], axis=-1)
    return Image.fromarray((out * 255 + 0.5).astype('uint8'), 'RGBA')

def cloud_piece():
    src = Image.open(f'{SRC}/netdisk_logo.png').convert('RGBA')
    return src.crop(alpha_bbox(src, 8))

def svip_piece():
    # The SVIP art ships at 144 px: sample its gold/orange palette on the
    # 432 grid, dilate the solid interior colours outwards over the blended
    # edge pixels, then use them as the colours of the crisp netdisk cloud.
    art = Image.open(f'{SRC}/ic_element_appicon_svip.png').convert('RGBA')
    art = premul_resize(art, (432, 432))
    arr = np.asarray(art).astype('float32')
    bright = (arr[..., 0] > 90) & (arr[..., 3] > 128)
    ys, xs = np.where(bright)
    x0, x1, y0, y1 = xs.min(), xs.max() + 1, ys.min(), ys.max() + 1
    cloud = arr[y0:y1, x0:x1]
    solid = (cloud[..., 0] > 180) & (cloud[..., 1] > 95) & (cloud[..., 3] > 250)
    rgb = cloud[..., :3].copy()
    filled = solid.copy()
    for _ in range(400):
        if filled.all():
            break
        acc = np.zeros_like(rgb)
        cnt = np.zeros(filled.shape, dtype='float32')
        for dy, dx in ((1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (1, -1), (-1, 1), (-1, -1)):
            sh = np.roll(rgb, (dy, dx), (0, 1))
            shf = np.roll(filled, (dy, dx), (0, 1))
            if dy == 1: shf[0, :] = False
            if dy == -1: shf[-1, :] = False
            if dx == 1: shf[:, 0] = False
            if dx == -1: shf[:, -1] = False
            acc += sh * shf[..., None]
            cnt += shf
        newfill = (~filled) & (cnt > 0)
        rgb[newfill] = acc[newfill] / cnt[newfill][:, None]
        filled |= newfill
    field = Image.fromarray(np.clip(rgb, 0, 255).astype('uint8'), 'RGB')
    alpha = cloud_piece().split()[3]
    # Same silhouette (aspect 1.263 at both sizes): sample the colours at the
    # matching normalised positions.
    col = field.resize(alpha.size, Image.BICUBIC)
    return Image.merge('RGBA', (*col.split(), alpha))

def art_piece(name):
    if name == 'classic':
        return cloud_piece()
    if name == 'svip':
        return svip_piece()
    src = {'intl': 'ic_element_appicon_netdisk.png', 'op': 'ic_element_appicon_op.png'}[name]
    art = Image.open(f'{SRC}/{src}').convert('RGBA')
    # The white background of the art is now the adaptive <background> colour;
    # unmatte it so the cloud, badge and sparkles keep their clean edges.
    mat = matte_white(art, (255, 255, 255))
    # 24/255 keeps near-white noise (the art has off-white pixels along its
    # edges) from adding empty rows to the crop while every cream/blue part of
    # the pattern stays well above it.
    return mat.crop(alpha_bbox(mat, 24))

def place(piece, canvas, out_path):
    target = round(canvas * FRACTION)
    pw, ph = piece.size
    if pw >= ph:
        tw = target
        th = max(1, round(tw * ph / pw))
    else:
        th = target
        tw = max(1, round(th * pw / ph))
    scaled = premul_resize(piece, (tw, th))
    out = Image.new('RGBA', (canvas, canvas), (0, 0, 0, 0))
    out.alpha_composite(scaled, ((canvas - tw) // 2, (canvas - th) // 2))
    out.save(out_path)

for name in ['classic', 'intl', 'svip', 'op']:
    piece = art_piece(name)
    for density, canvas in DENSITIES:
        place(piece, canvas, f'{RES}/mipmap-{density}/ic_launcher_{name}_fg.png')
PY

echo "done: $RES/mipmap-*"
