"""Builds the 3D versions of the watercolor backgrounds and renders them into the asset catalog.

    blender -b --factory-startup -P art/backgrounds/build.py            all scenes, and saves backgrounds.blend
    blender -b --factory-startup -P art/backgrounds/build.py -- town    only the named scenes

Every scene renders twice: "flat" is plain color, "outlined" adds grease pencil lines.
Points are pixels in the original 786 x 1704 art plus a depth, so shapes match the painting.
The camera then zooms in on the main element, to fill the space between the disc and the song title.
"""
import json
import math
import sys
from pathlib import Path

import bmesh
import bpy
from mathutils import Vector

HERE = Path(__file__).resolve().parent
ASSETS = HERE.parents[1] / "LittleRoute/Assets.xcassets/background"
W, H = 786, 1704
EYE = 1000  # Distance from the camera to depth 0, in pixels. Depth grows away from the camera.
UNIT = 100  # Pixels per Blender unit.


# Points

def curve(points, closed=False, steps=6):
    """A smooth line through the points."""
    n, out = len(points), []
    for i in range(n if closed else n - 1):
        a, b, c, d = (points[j % n] if closed else points[min(max(j, 0), n - 1)] for j in range(i - 1, i + 3))
        for s in range(steps):
            t = s / steps
            out.append(tuple(0.5 * (2 * q + (r - p) * t + (2 * p - 5 * q + 4 * r - s_) * t * t
                                    + (3 * q - p - 3 * r + s_) * t ** 3) for p, q, r, s_ in zip(a, b, c, d)))
    return out if closed else out + [tuple(points[-1])]


def ellipse(cx, cy, rx, ry=None, tilt=0, n=72):
    ry, c, s = ry or rx, math.cos(math.radians(tilt)), math.sin(math.radians(tilt))
    ring = [(rx * math.cos(2 * math.pi * i / n), ry * math.sin(2 * math.pi * i / n)) for i in range(n)]
    return [(cx + x * c - y * s, cy + x * s + y * c) for x, y in ring]


def rounded(x0, y0, x1, y1, r, n=8):
    corners = [(x1 - r, y1 - r, 0), (x0 + r, y1 - r, 90), (x0 + r, y0 + r, 180), (x1 - r, y0 + r, 270)]
    return [(x + r * math.cos(math.radians(a + 90 * i / n)), y + r * math.sin(math.radians(a + 90 * i / n)))
            for x, y, a in corners for i in range(n + 1)]


def arch(x0, top, x1, bottom):
    r = (x1 - x0) / 2
    return [(x0, bottom)] + [(x0 + r - r * math.cos(math.pi * i / 16), top + r - r * math.sin(math.pi * i / 16))
                             for i in range(17)] + [(x1, bottom)]


# Colors

def linear(hex_, white=0.0, deep=0.0):
    """Linear RGB, mixed toward white or made deeper without turning gray."""
    out = []
    for i in (0, 2, 4):
        c = int(hex_[i:i + 2], 16) / 255
        c = c ** (1 + deep) * (1 - deep / 2)
        c += (1 - c) * white
        out.append(c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4)
    return (*out, 1)


def paint(hex_, look="box"):
    """Unlit color with one tone for each way a face points.

    box:    the front keeps the color, the top is lighter and the sides are darker
    round:  like box, with nothing on the sides
    level:  the top keeps the color and the front is darker
    ground: the front keeps the color and the top is darker
    flat:   one color all over
    """
    name = f"{hex_} {look}"
    if name in bpy.data.materials:
        return bpy.data.materials[name]
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nodes, link = m.node_tree.nodes, m.node_tree.links.new
    nodes.clear()
    glow, out = nodes.new("ShaderNodeEmission"), nodes.new("ShaderNodeOutputMaterial")
    link(glow.outputs[0], out.inputs[0])
    glow.inputs[0].default_value = linear(hex_)
    if look == "flat":
        return m
    axes = nodes.new("ShaderNodeSeparateXYZ")
    link(nodes.new("ShaderNodeNewGeometry").outputs["Normal"], axes.inputs[0])

    def math_node(op, a, b):
        n = nodes.new("ShaderNodeMath")
        n.operation = op
        link(a, n.inputs[0])
        if isinstance(b, float):
            n.inputs[1].default_value = b
        else:
            link(b, n.inputs[1])
        return n.outputs[0]

    def mix(factor, a, b):
        n = nodes.new("ShaderNodeMix")
        n.data_type = "RGBA"
        link(factor, n.inputs[0])
        for socket, value in ((n.inputs[6], a), (n.inputs[7], b)):
            if isinstance(value, tuple):
                socket.default_value = value
            else:
                link(value, socket)
        return n.outputs[2]

    tone = linear(hex_, deep=0.1 if look == "level" else 0)
    top = {"level": linear(hex_), "ground": linear(hex_, deep=0.12)}.get(look, linear(hex_, white=0.25))
    if look != "round":
        side = math_node("GREATER_THAN", math_node("ABSOLUTE", axes.outputs[0], 0.0), 0.7)
        tone = mix(side, tone, linear(hex_, deep=0.24))
    link(mix(math_node("GREATER_THAN", axes.outputs[2], 0.6), tone, top), glow.inputs[0])
    return m


# Models

class Stage:
    """One scene. The eye point is the pixel straight ahead of the camera, where depth recedes to.

    The camera enlarges everything by `zoom`, and moves the painted pixel `pin` to the pixel `to`.
    """

    def __init__(self, name, eye, ink, zoom=1, pin=(0, 0), to=(0, 0)):
        self.name, self.eye, self.ink = name, eye, ink
        self.zoom, self.pin, self.to = zoom, pin, to
        self.scene = bpy.data.scenes.new(name)
        self.groups = {}
        for group, use in (("Solids", "INCLUDE"), ("Fine", "INCLUDE"), ("Strokes", "OCCLUSION_ONLY"), ("Glow", "EXCLUDE"),
                           ("Lines", "EXCLUDE")):
            c = bpy.data.collections.new(f"{name} {group}")
            c.lineart_usage = use
            self.scene.collection.children.link(c)
            self.groups[group] = c
        self._camera()

    def _camera(self):
        data = bpy.data.cameras.new(self.name)
        data.sensor_fit, data.sensor_width = "HORIZONTAL", 36
        data.lens = 36 * EYE * self.zoom / W
        x, y = (t + (e - p) * self.zoom for e, p, t in zip(self.eye, self.pin, self.to))
        data.shift_x, data.shift_y = (W / 2 - x) / W, (y - H / 2) / W
        camera = bpy.data.objects.new(f"{self.name} camera", data)
        camera.location = self.at(*self.eye, -EYE)
        camera.rotation_euler = (math.pi / 2, 0, 0)
        self.scene.collection.objects.link(camera)
        self.scene.camera = camera

    def at(self, x, y, d=0):
        """The point that shows up at pixel (x, y) when it sits at depth d."""
        k, (vx, vy) = 1 + d / EYE, self.eye
        return Vector(((vx + (x - vx) * k - W / 2) / UNIT, d / UNIT, (H / 2 - vy - (y - vy) * k) / UNIT))

    def grown(self, points, grow, pivot):
        """Points enlarged around a pixel by their own amount instead of the camera's."""
        return [tuple(p + (v + (q - v) * grow - t) / self.zoom for q, v, p, t in zip(point, pivot, self.pin, self.to))
                for point in points]

    def add(self, bm, color, group="Solids", look="box", creases=True):
        bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-4)
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        mesh = bpy.data.meshes.new(color)
        bm.to_mesh(mesh)
        bm.free()
        mesh.materials.append(paint(color, look))
        mesh.polygons.foreach_set("use_smooth", [True] * len(mesh.polygons))
        mesh.set_sharp_from_angle(angle=math.radians(35))
        o = bpy.data.objects.new(f"{self.name} {group.lower()}", mesh)
        if not creases:
            o.lineart.use_crease_override, o.lineart.crease_threshold = True, 0
        self.groups[group].objects.link(o)

    def loft(self, rings, color, **kw):
        """Joins rings of world points, and closes both ends."""
        bm = bmesh.new()
        rings = [[bm.verts.new(p) for p in ring] for ring in rings]
        n = len(rings[0])
        for a, b in zip(rings, rings[1:]):
            for i in range(n):
                bm.faces.new((a[i], a[(i + 1) % n], b[(i + 1) % n], b[i]))
        bm.faces.new(rings[0])
        bm.faces.new(rings[-1])
        self.add(bm, color, **kw)

    def slab(self, points, near, far, color, bevel=0, keep=None, **kw):
        """A flat shape with thickness. It matches the pixels at its near side, or at depth `keep`."""
        data = bpy.data.curves.new("slab", "CURVE")
        data.dimensions, data.fill_mode = "2D", "BOTH"
        data.extrude = (far - near) / 2 / UNIT - bevel / UNIT
        data.bevel_depth, data.offset, data.bevel_resolution = bevel / UNIT, -bevel / UNIT, 5
        self._spline(data, [self.at(*p, near + bevel if keep is None else keep).xz for p in points], True)
        bm = self._mesh(data)
        middle = (near + far) / 2 / UNIT
        for v in bm.verts:
            v.co = Vector((v.co.x, middle - v.co.z, v.co.y))
        self.add(bm, color, creases=not bevel, **kw)

    def tube(self, points, r, color, d=0, group="Strokes", look="flat", smooth=True, closed=False):
        """A round bar along pixels. Points may carry their own depth."""
        points = [p if len(p) == 3 else (*p, d) for p in points]
        data = bpy.data.curves.new("tube", "CURVE")
        data.dimensions, data.bevel_depth, data.bevel_resolution, data.use_fill_caps = "3D", r / UNIT, 4, True
        self._spline(data, [self.at(*p) for p in (curve(points, closed) if smooth else points)], closed)
        self.add(self._mesh(data), color, group, look)

    def plate(self, points, y, thick, color, **kw):
        """A level disc whose top is at the height of pixel row y at depth 0."""
        top = [self.at(px, py, EYE * ((y - self.eye[1]) / (py - self.eye[1]) - 1)) for px, py in points]
        self.loft([top, [p - Vector((0, 0, thick / UNIT)) for p in top]], color, look="level", **kw)

    def turned(self, cx, profile, color, squash=1.0, tilt=0, n=64, **kw):
        """A round body from (radius, row) pairs. `squash` flattens it front to back."""
        c, s, (_, y0) = math.cos(math.radians(tilt)), math.sin(math.radians(tilt)), profile[0]
        rings = []
        for r, y in profile:
            ring = []
            for i in range(n):
                a = 2 * math.pi * i / n
                x, dy = r * math.cos(a), y - y0
                p = self.at(cx + x * c - dy * s, y0 + x * s + dy * c)
                ring.append(p + Vector((0, squash * r * math.sin(a) / UNIT, 0)))
            rings.append(ring)
        self.loft(rings, color, look="round", **kw)

    def ball(self, cx, cy, r, color, d=0):
        bm = bmesh.new()
        bmesh.ops.create_uvsphere(bm, u_segments=64, v_segments=32, radius=r * (1 + d / EYE) / UNIT)
        bmesh.ops.translate(bm, verts=bm.verts, vec=self.at(cx, cy, d))
        self.add(bm, color, look="round")

    def hill(self, points, near, far, color, look="ground", grow=1, pivot=(0, H)):
        """Ground that keeps the painted skyline along its back edge."""
        self.slab(self.grown([(-300, 2300), *points, (1100, 2300)], grow, pivot), near, far, color, keep=far, look=look)

    @staticmethod
    def _spline(data, points, closed):
        s = data.splines.new("POLY")
        s.points.add(len(points) - 1)
        for p, q in zip(s.points, points):
            p.co = (*q, *[0] * (3 - len(q)), 1)
        s.use_cyclic_u = closed

    @staticmethod
    def _mesh(data):
        o = bpy.data.objects.new("temp", data)
        bm = bmesh.new()
        bm.from_mesh(o.to_mesh())
        o.to_mesh_clear()
        bpy.data.objects.remove(o)
        bpy.data.curves.remove(data)
        return bm

    # Output

    def outline(self, name, radius, silhouette):
        """Grease pencil lines traced from the models by Line Art."""
        data = bpy.data.grease_pencils_v3.new(f"{self.name} {name}")
        layer = data.layers.new(name)
        layer.frames.new(1)
        layer.use_lights = False
        ink = bpy.data.materials.new(f"{self.name} ink")
        bpy.data.materials.create_gpencil_data(ink)
        ink.grease_pencil.color = linear(self.ink)
        data.materials.append(ink)
        o = bpy.data.objects.new(f"{self.name} {name}", data)
        o.show_in_front = True
        self.groups["Lines"].objects.link(o)
        m = o.modifiers.new("Line Art", "LINEART")
        m.source_type, m.target_layer, m.target_material = "SCENE", name, ink
        if silhouette:
            m.source_type, m.source_collection, m.use_invert_collection = "COLLECTION", self.groups["Fine"], True
        m.radius = radius / UNIT
        m.use_contour, m.use_loose, m.use_material = True, False, False
        m.use_crease = m.use_intersection = not silhouette
        m.silhouette_filtering = "INDIVIDUAL" if silhouette else "NONE"
        m.crease_threshold = math.radians(140)

    def render(self):
        self.outline("edges", 2, silhouette=False)
        self.outline("silhouettes", 4, silhouette=True)
        r = self.scene.render
        r.engine, r.film_transparent = "BLENDER_EEVEE_NEXT", True
        r.resolution_x, r.resolution_y, r.resolution_percentage = W, H, 100
        r.image_settings.file_format, r.image_settings.color_mode, r.image_settings.compression = "PNG", "RGBA", 90
        r.dither_intensity = 0
        self.scene.view_settings.view_transform = "Standard"
        self.scene.eevee.taa_render_samples = 32
        self.scene.grease_pencil_settings.aa_samples = 16
        for style in ("flat", "outlined"):
            self.groups["Lines"].hide_render = style == "flat"
            folder = ASSETS / f"background-{style}-{self.name}.imageset"
            folder.mkdir(exist_ok=True)
            file = f"{style}-{self.name}.png"
            r.filepath = str(folder / file)
            bpy.ops.render.render(write_still=True, scene=self.scene.name)
            info = {"images": [{"filename": file, "idiom": "universal", "scale": "2x"}],
                    "info": {"author": "xcode", "version": 1}}
            (folder / "Contents.json").write_text(json.dumps(info, indent=2) + "\n", newline="\n")


# Scenes

def all_():
    s = Stage("all", (150, 330), "2E2E2E", 1.35, (792, 972), (792, 1066))
    ink, body, grey = "3F3F3F", "F6F4EE", "B9B7AE"
    s.hill(curve([(-300, 1600), (-100, 1540), (-45, 1500), (0, 1462), (45, 1436), (100, 1427), (150, 1425), (250, 1427),
                  (320, 1431), (400, 1441), (450, 1449), (530, 1455), (580, 1449), (610, 1440), (650, 1428),
                  (680, 1417), (710, 1409), (755, 1400), (786, 1406), (900, 1440), (1100, 1500)]), -30, 0, "C8C5BE", grow=1.25, pivot=(W, H))
    s.plate(ellipse(577, 941, 216, 28), 941, 12, "C0BDB4")
    front = -45
    s.slab([(412, 679), (720, 656), (734, 898), (423, 917)], front, 45, body)
    s.slab(ellipse(512, 794, 78), front - 8, front, grey)
    s.slab(ellipse(513, 794, 52), front - 14, front - 8, body)
    s.slab(ellipse(512, 794, 17.5), front - 24, front - 14, ink)
    s.slab([(617, 702), (702, 697), (706, 742), (621, 749)], front - 10, front, "FFFFFF")
    s.tube([(672, 705), (673, 740)], 1.8, ink, front - 11)
    s.slab(ellipse(641.5, 803, 20), front - 14, front, "FF4FBF")
    s.slab(ellipse(693, 798, 15), front - 14, front, "A19F98")
    for left, right in ((841, 836), (851, 846), (862, 859), (874, 870), (887, 881)):
        s.tube([(622, left), (712, right)], 1.5, ink, front - 1)
    s.tube([(452, 677), (446, 655), (447, 640), (457, 629), (480, 622), (535, 613), (600, 612), (625, 610), (650, 615),
            (660, 625), (664, 640), (662, 660)], 4, ink)
    s.tube([(689, 657), (697, 630), (716, 595), (723, 575), (732, 555), (743, 528)], 2.4, ink)
    s.tube(ellipse(745.5, 521, 6.5, n=24), 1.8, ink, closed=True)
    s.tube([(341, 710), (322, 745), (314, 775), (317, 800), (322, 833)], 2.2, "8E8E8B")
    s.tube([(378, 733), (363, 760), (359, 780), (361, 800), (366, 815)], 2.2, "8E8E8B")
    return s


def home():
    s = Stage("home", (330, 330), "26393A", 1.45, (767, 918), (772, 1075))
    ink, teal, cream, coral = "2C3E3F", "74BDBB", "F7EEE7", "FF8B6B"
    for ring, y, thick, color in ((ellipse(463, 1584, 356, 93.5, -1.7), 1584, 14, "F1E6DD"),
                                  (ellipse(464, 1583, 300, 69, -1.7), 1580, 3, "FBF3ED")):
        *ring, (_, y) = s.grown([*ring, (0, y)], 1.2, (463, 1684))
        s.plate(ring, y, thick, color)
    s.slab(ellipse(459, 717, 92, 118), 80, 90, "D9ECE8", group="Glow", look="flat")
    s.turned(459, [(30, 591), (52, 659)], coral, squash=0.35, tilt=-2.8)
    s.tube([(458, 655), (456, 760), (458, 910)], 3.6, ink, group="Solids")
    s.plate(ellipse(458, 912, 33, 9), 912, 5, ink)
    s.tube([(489, 650), (489.5, 691)], 1.3, ink)
    for x in (584, 726):
        s.slab([(x, 862), (x + 13, 862), (x + 12, 889), (x + 1, 889)], -25, -12, cream)
    back = [(600, 815), (585, 800), (580, 775), (586, 740), (590, 710), (591, 670), (594, 643), (603, 626), (620, 617),
            (640, 612.5), (660, 611), (680, 613), (700, 619), (718, 628), (730, 645), (736, 670), (737, 715), (738, 740),
            (744, 770), (741, 797), (725, 812)]
    s.slab(curve(back, True), 15, 75, teal, bevel=8)
    s.slab(rounded(574, 802, 746, 866, 14), -34, 60, teal, bevel=3)
    s.slab(rounded(573, 763, 747, 816, 24), -40, 15, cream, bevel=6)
    s.slab(rounded(552.5, 735, 600, 861, 20), -50, 55, teal, bevel=6)
    s.slab(rounded(720, 735, 766.5, 861, 20), -50, 55, teal, bevel=6)
    pillow = [(620, 700), (630, 690), (645, 688), (660, 686.5), (672, 690), (680, 701), (683, 720), (685, 737),
              (675, 749), (660, 755), (637, 758.5), (627, 750), (619, 730), (617, 716)]
    s.slab(curve(pillow, True), -14, 18, coral, bevel=6)
    return s


def restaurant():
    s = Stage("restaurant", (400, 300), "38191A", 1.5, (745, 968), (765, 1070))
    red, bowl, noodle, wood = "F0594E", "FFD8CC", "E3C93C", "7A3A35"
    s.hill(curve([(-300, 1580), (-100, 1520), (-40, 1470), (0, 1432), (30, 1409), (60, 1402), (110, 1400), (150, 1400),
                  (200, 1403), (250, 1403), (300, 1406), (350, 1413), (400, 1418), (450, 1425), (490, 1428),
                  (530, 1425), (560, 1421), (600, 1410), (640, 1400), (665, 1395), (690, 1385), (720, 1379),
                  (750, 1375), (786, 1383), (900, 1420), (1100, 1480)]), -30, 0, "F5665C", grow=1.25, pivot=(W, H))
    s.plate(ellipse(589, 930, 156, 27.5), 930, 10, "EE6058")
    squash = 0.52
    s.turned(585, [(41, 880), (47, 899)], "F6CBBE", squash)
    wall = curve([(124.5, 757.8), (129.5, 762.8), (133, 769.5), (127, 784), (118, 799), (109, 818), (98, 840), (83, 861),
                  (64, 878), (44, 886)])
    s.turned(585, [(106, 790), (106, 752), (119, 752), *wall], bowl, squash)
    band = [(r + 1.2, y) for r, y in wall if 797 <= y <= 828]
    s.turned(585, [(80, band[0][1]), *band, (80, band[-1][1])], red, squash)
    s.plate(ellipse(585.5, 754.5, 105, 24), 755, 5, red, group="Strokes")
    s.plate(ellipse(540, 751, 22, 11.5), 754, 3, "FFFFFF", group="Fine")
    s.plate(ellipse(540, 750, 9, 5.2), 751, 2, "E8CB3A", group="Fine")
    for x, strand in ((-6, [(613, 651), (605, 675), (604, 695), (609, 715), (606, 740), (608, 760)]),
                      (2, [(617, 650), (612, 680), (611, 700), (614, 720), (612, 745), (615, 760)]),
                      (-4, [(621, 649), (618, 680), (619, 700), (620, 725), (618, 745), (621, 757)]),
                      (4, [(626, 648), (626, 680), (627, 705), (628, 725), (627, 750)]),
                      (-6, [(630, 647), (631, 680), (634, 705), (636, 725), (635, 754)]),
                      (0, [(633, 646), (634, 675), (637, 700), (640, 725), (639, 752)])):
        s.tube(strand, 3, noodle, x, group="Fine", look="round")
    for d, strand in ((-10, [(563, 756), (575, 748), (590, 744), (610, 746)]),
                      (-14, [(572, 757), (590, 751), (612, 749)]), (-18, [(584, 757), (600, 753), (622, 753)]),
                      (-10, [(620, 748), (645, 748), (656, 752), (668, 756)]), (-15, [(628, 755), (650, 756), (661, 753)])):
        s.tube(strand, 3, noodle, d, group="Fine", look="round")
    s.slab([(590, 649), (596, 639), (732, 588), (732, 599)], -2, 8, wood)
    s.slab([(588, 662), (594, 653), (732, 617), (732, 627)], -18, -8, wood)
    s.tube([(418, 663), (428, 677), (433, 688), (425, 698), (415, 713), (420, 727), (428, 737)], 1.6, "A34C48")
    s.tube([(450, 659), (458, 673), (459, 684), (450, 695), (445, 702), (450, 715), (458, 727)], 1.6, "A34C48")
    return s


def town():
    s = Stage("town", (393, 740), "3A3127")
    cream, red, tile, slate, pane, dark = "FFF4DF", "F2604A", "DDA768", "6E604C", "CDB08A", "4A3F33"
    s.hill(curve([(-300, 905), (-100, 888), (0, 872), (20, 869), (50, 869), (75, 877), (110, 888), (140, 892),
                  (200, 889), (250, 880), (300, 868), (350, 865), (400, 868), (450, 865), (500, 856), (560, 850),
                  (600, 844), (650, 840), (700, 838), (755, 834), (772, 800), (786, 785), (850, 770), (1100, 740)]), -60, 90, "E8BE84")

    def house(walls, wall, near, windows, door, depth=80):
        s.slab(walls, near, near + depth, wall)
        for box in windows:
            s.slab(rounded(*box, 3), near - 3, near, pane)
        s.slab(arch(*door), near - 4, near, dark)

    def hip(a, b, c, e, near, depth=92):
        """A roof that slopes in on all four sides: left eave, left ridge, right ridge, right eave."""
        far = Vector((0, depth / UNIT, 0))
        left, right = s.at(*a, near), s.at(*e, near)
        ridge = [s.at(*p, near + depth / 2 + n) for p, n in ((b, -8), (c, -8))]
        tuck = Vector((0, 16 / UNIT, 0))
        s.loft([[left, right, right + far, left + far], [*ridge, ridge[1] + tuck, ridge[0] + tuck]], slate, look="level")

    house([(137, 752), (241, 745), (241, 901), (136, 905)], cream, -45,
          [(154, 774, 177, 805), (203, 777, 225, 804)], (178, 852, 201, 903))
    s.slab([(126, 751), (182, 693), (254, 742)], -52, 42, tile)
    house([(252, 716), (342, 709), (344, 874), (253, 881)], red, 0,
          [(268, 739, 290, 767), (305, 740, 327, 768)], (286, 824, 310, 877))
    hip((244, 715), (267, 667), (337, 662), (353, 707), -6)
    house([(498, 736), (595, 728), (596, 861), (495, 866)], cream, -45,
          [(513, 758, 534, 787), (556, 760, 578, 786)], (534, 812, 557, 863))
    s.slab([(485, 736), (536, 677), (607, 726)], -52, 42, tile)
    house([(601, 640), (664, 636), (666, 845), (600, 849)], cream, 0, [(618, 664, 638, 692)], (622, 794, 644, 847), 70)
    s.tube(ellipse(632.5, 690, 9.5, n=24), 1.6, "3F362B", -5, closed=True)
    left, right, far, top = s.at(594, 641, -6), s.at(674, 635, -6), Vector((0, 0.82, 0)), s.at(632, 516, 35)
    s.loft([[left, right, right + far, left + far], [top + 0.001 * p for p in (left, right, right + far, left + far)]],
           tile)
    house([(673, 722), (767, 718), (769, 842), (671, 846)], red, 0,
          [(689, 748, 710, 777), (731, 749, 751, 778)], (710, 792, 733, 844))
    hip((666, 723), (686, 678), (763, 672), (778, 716), -8)
    s.ball(372, 850, 23, "DEB076", 20)
    s.ball(447, 843, 24.5, "DEB076", 20)
    s.ball(404.5, 828, 35, tile)
    s.tube([(406, 832), (406, 845), (408, 862), (406, 884)], 2.2, "3F362B", -36)
    left = [(392, 878), (380, 902), (370, 925), (362, 948), (358, 978), (368, 1003), (385, 1027), (403, 1051), (413, 1078),
            (416, 1100), (410, 1128), (395, 1158), (370, 1195), (345, 1222), (323, 1250), (303, 1280), (278, 1312),
            (250, 1362), (239, 1402), (237, 1445), (241, 1490), (250, 1545), (265, 1600), (280, 1655), (296, 1702),
            (312, 1760)]
    right = [(423, 878), (418, 905), (414, 938), (420, 970), (435, 997), (462, 1022), (490, 1052), (512, 1078), (523, 1108),
             (522, 1145), (515, 1178), (498, 1222), (482, 1262), (468, 1310), (460, 1360), (459, 1395), (462, 1425),
             (475, 1455), (490, 1497), (510, 1540), (532, 1590), (552, 1630), (572, 1665), (592, 1702), (618, 1760)]
    s.slab(curve(left) + curve(right)[::-1], -66, -60, "F3D3A4", look="flat")
    s.tube([(214, 606), (218, 597), (228, 591), (233, 596), (240, 605), (248, 598), (254, 593), (262, 598), (267, 604)],
           1.9, "6E5F4A")
    s.tube([(286, 637), (296, 626), (304, 637), (314, 625), (327, 634)], 1.9, "6E5F4A")
    return s


def work():
    s = Stage("work", (393, 250), "35262A", 1.35, (786, 886), (786, 1080))
    ink, skin, strap = "3B2B2F", "E98BA2", "7B4634"
    s.hill(curve([(-300, 1540), (-100, 1480), (-40, 1430), (0, 1393), (30, 1368), (60, 1358), (100, 1355), (150, 1353),
                  (200, 1355), (230, 1358), (270, 1364), (320, 1375), (370, 1381), (415, 1383), (460, 1379),
                  (500, 1369), (540, 1356), (600, 1344), (650, 1338), (700, 1333), (740, 1329), (765, 1335),
                  (786, 1349), (900, 1400), (1100, 1450)]), -30, 0, "FCE4E6", look="box")
    for line in ([(69, 1519), (100, 1514), (150, 1507), (200, 1498), (240, 1493), (281, 1488)],
                 [(69, 1574), (100, 1566), (140, 1560), (207, 1551)]):
        s.tube(s.grown(line, 1, (0, H)), 2.2, "9C8A8E", -31)
    arm = [(-150, 370), (0, 443), (50, 470), (92, 493), (130, 503), (170, 517), (200, 522), (255, 539), (300, 544), (345, 551),
           (400, 562), (430, 573), (480, 590), (520, 602), (553, 616), (567, 624), (573, 633), (571, 643), (562, 650),
           (548, 652), (520, 648), (490, 640), (460, 633), (440, 630), (430, 633), (426, 643), (423, 653), (410, 667),
           (397, 672), (385, 667), (370, 660), (360, 661), (350, 670), (335, 676), (318, 678), (290, 674), (240, 664),
           (200, 655), (150, 642), (100, 633), (50, 626), (0, 623), (-150, 616)]
    s.slab(curve(arm, True), -75, -15, skin, bevel=6, look="ground")
    s.slab(curve([(541, 619), (554, 620), (566, 626), (570, 632), (564, 641), (553, 643), (542, 639), (538, 629)], True),
           -77, -70, "F6B9C6", bevel=1)
    fist = [(580, 636), (593, 633), (606, 636), (620, 645), (640, 660), (660, 680), (690, 710), (702, 735), (713, 760),
            (720, 780), (717, 797), (705, 817), (690, 835), (672, 852), (655, 867), (640, 873), (630, 876), (618, 872),
            (609, 868), (602, 876), (592, 883), (580, 886), (566, 881), (560, 873), (556, 865), (549, 861), (542, 864),
            (535, 869), (522, 867), (511, 858), (508, 845), (506, 830), (500, 820), (486, 809), (479, 795), (475, 775),
            (477, 750), (484, 728), (497, 705), (515, 688), (530, 671), (550, 658), (565, 648)]
    s.slab(curve(fist, True), -15, 45, skin, bevel=6, look="ground")
    for line in ([(535, 762), (533, 778), (527, 795), (519, 809), (510, 826)],
                 [(572, 790), (570, 805), (568, 820), (560, 840), (557, 859)],
                 [(618, 817), (613, 835), (611, 850), (609, 865)]):
        s.tube(line, 1.8, ink, -14)
    s.slab([(580, 627), (617, 606), (631, 626), (727, 783), (702, 817)], -26, -15, strap)
    case, face = ellipse(645.5, 680, 53.5, 50, 10), ellipse(645, 679, 50.5, 37.5, 6)
    s.loft([[s.at(*p, d) for p in ring] for ring, d in ((case, -26), (case, -34), (face, -52))], "D9D3D3")
    s.slab(face, -54, -52, "FFFFFF")
    s.tube([(652, 647), (645, 675), (672, 683)], 2.4, ink, -56, smooth=False)
    edge = [(690, 608), (703, 615), (720, 635), (735, 670), (745, 710), (752, 750), (757, 800), (757, 838)]
    s.slab(curve([(680, 607), (700, 596), (720, 580), (742, 572), (765, 562), (786, 551), (900, 500)])
           + [(900, 912), (786, 866), (753, 853)] + curve(edge)[::-1], -40, 0, "5BD45A")
    middle = [(680, 608), (700, 650), (718, 695), (730, 730), (742, 780), (750, 825), (753, 841)]
    s.slab(curve([(680, 607), (672, 618), (673, 640), (684, 665), (697, 690), (706, 720), (714, 755), (720, 790),
                  (727, 815), (738, 832), (753, 841)]) + curve(middle)[-2::-1], -24, 0, "8FBDE6")
    s.slab(curve(middle) + curve(edge)[::-1], -34, 0, "A6D2F5")
    return s


SCENES = {"all": all_, "home": home, "restaurant": restaurant, "town": town, "work": work}

names = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
for name in names or SCENES:
    SCENES[name]().render()
if not names:
    bpy.data.scenes.remove(bpy.data.scenes["Scene"])
    bpy.context.preferences.filepaths.save_version = 0
    bpy.ops.wm.save_as_mainfile(filepath=str(HERE / "backgrounds.blend"), compress=True)
