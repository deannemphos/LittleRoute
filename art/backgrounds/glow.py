"""Cuts the lit areas out of every background and brightens them, for Pulse with Music.

    blender -b --factory-startup -P art/backgrounds/glow.py

Run it after build.py. It writes the glow folder of the asset catalog and Components/GlowFrames.swift.
Points are pixels in the 786 x 1704 art.
"""
import json
import shutil
from pathlib import Path

import bpy
import numpy as np

APP = Path(__file__).resolve().parents[2] / "LittleRoute"
ART = APP / "Assets.xcassets/background"
GLOW = APP / "Assets.xcassets/glow"
W, H = 786, 1704
X, Y = np.meshgrid(np.arange(W) + 0.5, np.arange(H) + 0.5)


# Areas

def box(x0, y0, x1, y1):
    return (X >= x0) & (X < x1) & (Y >= y0) & (Y < y1)


def ellipse(cx, cy, rx, ry):
    return ((X - cx) / rx) ** 2 + ((Y - cy) / ry) ** 2 <= 1


def polygon(*points):
    inside = np.zeros((H, W), bool)
    for (x0, y0), (x1, y1) in zip(points, points[1:] + points[:1]):
        if y0 != y1:
            inside ^= ((Y < y0) != (Y < y1)) & (X < (x1 - x0) * (Y - y0) / (y1 - y0) + x0)
    return inside


def boxes(*all_):
    return np.any([box(*b) for b in all_], axis=0)


EVERYWHERE = box(0, 0, W, H)


def rgb(hex_):
    return np.array([hex_ >> 16, hex_ >> 8 & 255, hex_ & 255]) / 255


def light(area, tint, key=None, mix=0.7, reach=0.25, alpha=1.5):
    """Moves an area toward `tint`. With `key`, only pixels close to that color."""
    return area, rgb(tint), None if key is None else rgb(key), mix, reach, alpha


WINDOWS = boxes((151, 770, 182, 808), (200, 773, 229, 807), (264, 736, 294, 771), (302, 736, 330, 771),
                (509, 755, 538, 791), (554, 757, 582, 789), (614, 661, 642, 695), (686, 745, 715, 780),
                (728, 746, 755, 781))
TOWN = [light(WINDOWS, 0xFFC63A, key=0xCFAF88, mix=0.9)]

LIGHTS = {
    "all": [light(box(305, 700, 385, 840), 0xFF4FBF, mix=2.5), light(ellipse(642, 804, 23, 25), 0xFF1FA8, key=0xFF4FBF, reach=0.6)],
    "beach": [light(EVERYWHERE, 0xFFC21A, key=0xFFF04D),
              light(polygon((0, 420), (596, 632), (596, 676), (0, 742)) | box(690, 645, 786, 722), 0xFFF3A0, alpha=1.8)],
    "city": [light(EVERYWHERE, 0xFFA51F, key=0xFFD84D)],
    "driving": [light(polygon((234, 870), (274, 866), (288, 903), (246, 908)), 0xFFFFF0),
                light(polygon((426, 858), (472, 853), (484, 892), (438, 896)), 0xFFFFF0),
                light(box(580, 795, 786, 908), 0xFFFFF0, key=0xFFE9A6)],
    "gym": [light(ellipse(216, 835, 33, 35) | ellipse(491, 835, 66, 66), 0xFFFF1A, key=0xFFF04D, alpha=2)],
    "home": [light(ellipse(459, 717, 95, 121), 0xFFE08A), light(box(404, 588, 513, 666), 0xFF5A2A, key=0xFF8B6B, reach=0.6)],
    "mountain": [light(boxes((120, 740, 280, 885), (450, 625, 660, 885), (395, 478, 462, 492)), 0xFFC07A, key=0xFBF6EE)],
    "nightlife": [light(box(0, 455, W, 1278) & ~ellipse(605, 765, 135, 150) & ~box(585, 0, 630, 640), 0xFF4DC0),
                  light(EVERYWHERE, 0xE6FF1A, key=0xC2FF3D)],
    "park": [light(EVERYWHERE, 0xFF4FAE, key=0xFF9CCB)],
    "rainy": [light(box(598, 918, W, 1003), 0xFFC21A, key=0xFFD84D, reach=0.5)],
    "restaurant": [light(box(410, 655, 464, 742), 0xFFF0D0, mix=2.5),
                   light(ellipse(588, 756, 108, 24), 0xFF2A1A, key=0xEE5A50)],
    "snowy": [light(polygon((106, 805), (60, 930), (152, 930)) | polygon((240, 910), (216, 985), (264, 985))
                    | polygon((450, 882), (426, 960), (474, 960)) | polygon((600, 692), (548, 860), (652, 860))
                    | polygon((681, 823), (662, 910), (704, 910)), 0xFFE17A, key=0xFFFFFF),
              light(EVERYWHERE, 0xFF2A1A, key=0xFF6B5E)],
    "store": [light(box(0, 605, W, 850), 0x7038FF, key=0x8E7DF0, mix=0.5, reach=0.2),
              light(EVERYWHERE, 0xFFB800, key=0xFFE100)],
    "street": [light(polygon((590, 862), (0, 1058), (0, 1376), (476, 1376), (632, 895)) & ~box(576, 590, 745, 896),
                     0xFFE98A, mix=0.4, alpha=1.1),
               light(EVERYWHERE, 0xFFC61A, key=0xFFF04D)],
    "town": TOWN,
    "traveling": [light(polygon((225, 780), (318, 780), (170, 965), (0, 1128), (0, 925)), 0xFFFFF0, alpha=2),
                  light(box(190, 670, 318, 778), 0xFF2FA6, key=0xFF7AC6)],
    "water": [light(boxes((175, 645, W, 780), (0, 645, 126, 682)), 0xFFE98A),
              light(EVERYWHERE, 0xFFC61A, key=0xFFF04D)],
    "work": [light(ellipse(645, 673, 52, 44), 0xFFE070, key=0xFAF6F4)],
}
# The 3D art is zoomed in, so its areas sit elsewhere. Both 3D styles share them.
LIGHTS_3D = {
    "all": [light(box(140, 705, 240, 886), 0xFF4FBF, mix=1.2), light(ellipse(584, 833, 36, 36), 0xFF1FA8, key=0xFF4FBF, reach=0.6)],
    "home": [light(ellipse(325, 782, 137, 175), 0xFFE9A8, key=0xD9EBE6, reach=0.12),
             light(box(250, 592, 410, 712), 0xFF5A2A, key=0xFF8B6B, reach=0.3)],
    "restaurant": [light(box(262, 600, 344, 730), 0xFFF0D0, mix=1.4),
                   light(ellipse(527, 750, 161, 38), 0xFF2A1A, key=0xF0594E)],
    "town": TOWN,
    "work": [light(ellipse(596, 800, 71, 53), 0xFFE070, key=0xFFFFFF)],
}
SPEAKER = ellipse(513, 795, 80, 80)
SPEAKER_3D = ellipse(412, 823, 109, 110)


# Images

def load(path):
    image = bpy.data.images.load(str(path))
    pixels = np.empty(W * H * 4, np.float32)
    image.pixels.foreach_get(pixels)
    bpy.data.images.remove(image)
    return pixels.reshape(H, W, 4)[::-1].copy()


def lit(art, lights):
    out = np.zeros_like(art)
    for area, tint, key, mix, reach, alpha in lights:
        color, a = art[..., :3], art[..., 3]
        weight = area.astype(float)
        if key is not None:
            weight *= np.clip(2 - 2 * np.linalg.norm(color - key, axis=-1) / reach, 0, 1)
        # Dark ink keeps its color, so outlines stay.
        amount = np.minimum(mix * color.max(-1, keepdims=True), 1)
        chosen = weight * a > 0
        out[chosen, :3] = (color + (tint - color) * amount)[chosen]
        out[chosen, 3] = (np.clip(a * alpha, 0, 1) * weight)[chosen]
    return out


frames = {}


def save(name, pixels):
    ys, xs = np.nonzero(pixels[..., 3] > 0.02)
    x0, x1, y0, y1 = xs.min(), xs.max() + 1, ys.min(), ys.max() + 1
    frames[name] = [round(float(v), 5) for v in (x0 / W, y0 / H, (x1 - x0) / W, (y1 - y0) / H)]
    folder = GLOW / f"{name}.imageset"
    folder.mkdir(parents=True)
    image = bpy.data.images.new(name, int(x1 - x0), int(y1 - y0), alpha=True)
    image.pixels.foreach_set(pixels[y0:y1, x0:x1][::-1].astype(np.float32).ravel())
    image.file_format = "PNG"
    image.save(filepath=str(folder / f"{name}.png"))
    info = {"images": [{"filename": f"{name}.png", "idiom": "universal", "scale": "2x"}],
            "info": {"author": "xcode", "version": 1}}
    (folder / "Contents.json").write_text(json.dumps(info, indent=2) + "\n", newline="\n")


shutil.rmtree(GLOW, ignore_errors=True)
GLOW.mkdir()
shutil.copy(ART / "Contents.json", GLOW)
arts = [(name, lights, SPEAKER) for name, lights in LIGHTS.items()]
arts += [(f"{style}-{name}", lights, SPEAKER_3D) for style in ("flat", "outlined") for name, lights in LIGHTS_3D.items()]
for name, lights, speaker in arts:
    art = load(ART / f"background-{name}.imageset/{name}.png")
    save(f"glow-{name}", lit(art, lights))
    if name.endswith("all"):
        art[..., 3] *= speaker
        save(f"swell-{name}", art)

rows = "\n".join(f'        "{name}": CGRect(x: {x}, y: {y}, width: {w}, height: {h}),' for name, (x, y, w, h) in frames.items())
(APP / "Components/GlowFrames.swift").write_text(f"""import CoreGraphics

/// Where each cutout sits in its background, as fractions of the art. Written by art/backgrounds/glow.py.
enum GlowFrames {{
    static let all: [String: CGRect] = [
{rows}
    ]
}}
""", newline="\n")
