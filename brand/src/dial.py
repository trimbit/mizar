"""The Mizar dial: contours of equal light around Mizar and Alcor, cut into dark metal.

blender -b --factory-startup -P dial.py -- <out.png> <width> <height> <samples> [key=value ...]

Views: view=icon (transparent 1024 macOS canvas), view=square (full bleed), view=hero.
Options: star=1.42 for the small icon cut, count, turn (degrees the lights are rotated),
frames=N to write <out>0000.png ... with the lights going once around, lens, sx, sy, f, scale.
"""
import math
import re
import sys

import bpy
from mathutils import Vector

args = sys.argv[sys.argv.index("--") + 1:]
out, width, height, samples = args[0], int(args[1]), int(args[2]), int(args[3])
opt = dict(a.split("=") for a in args[4:])
number = lambda key, default: float(opt.get(key, default))  # noqa: E731
view = opt.get("view", "icon")

FLUX = 10 ** (0.4 * (3.99 - 2.04))  # real brightness ratio of the pair
UNIT = number("unit", 0.82)  # separation of the stars; the icon body spans -1..1
ORIGIN = (-0.285, -0.265)
MIZAR = ORIGIN
ALCOR = (ORIGIN[0] + UNIT * math.sqrt(0.5), ORIGIN[1] + UNIT * math.sqrt(0.5))
GROOVES = number("count", 96)
WARM, COOL = (1, 0.955, 0.89), (0.80, 0.88, 1)
# Same outline as SQUIRCLE in marks.mjs.
SQUIRCLE = ("M100 50V65.605C100 75.509 100 80.461 98.315 85.791C96.196 91.612 91.612 96.196 85.791 98.315C80.461 100 75.509 100 65.605 100"
            "H34.395C24.491 100 19.539 100 14.209 98.315C8.389 96.196 3.804 91.612 1.686 85.791C0 80.461 0 75.509 0 65.605V34.395"
            "C0 24.491 0 19.539 1.686 14.209C3.804 8.389 8.389 3.804 14.209 1.686C19.539 0 24.491 0 34.395 0H65.605"
            "C75.509 0 80.461 0 85.791 1.686C91.612 3.804 96.196 8.389 98.315 14.209C100 19.539 100 24.491 100 34.395Z")

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene


def outline():
    points, x, y = [], 0.0, 0.0
    for op, rest in re.findall(r"([MHVC])([^MHVCZ]*)", SQUIRCLE):
        v = [float(n) for n in re.findall(r"-?[\d.]+", rest)]
        if op == "M":
            x, y = v
            points.append((x, y))
        elif op == "H":
            x = v[0]
            points.append((x, y))
        elif op == "V":
            y = v[0]
            points.append((x, y))
        else:
            for i in range(1, 25):
                t = i / 24
                u = 1 - t
                k = (u ** 3, 3 * u * u * t, 3 * u * t * t, t ** 3)
                points.append((k[0] * x + k[1] * v[0] + k[2] * v[2] + k[3] * v[4],
                               k[0] * y + k[1] * v[1] + k[2] * v[3] + k[3] * v[5]))
            x, y = v[4:]
    return [((px - 50) / 50, -(py - 50) / 50) for px, py in points]


def add(name, data, location=(0, 0, 0), target=None):
    item = bpy.data.objects.new(name, data)
    item.location = location
    if target is not None:
        aim(item, target)
    scene.collection.objects.link(item)
    return item


def aim(item, target=(0, 0, 0)):
    item.rotation_euler = (Vector(target) - item.location).to_track_quat("-Z", "Y").to_euler()


def principled(name, **values):
    material = bpy.data.materials.new(name)
    material.use_nodes = True
    node = material.node_tree.nodes["Principled BSDF"]
    for key, value in values.items():
        node.inputs[key.replace("_", " ")].default_value = value
    return material


def maths(tree):
    """Return (op, distance²) helpers that build shader maths in world space."""
    def op(kind, a, b=0.0):
        node = tree.nodes.new("ShaderNodeMath")
        node.operation = kind
        for i, value in enumerate((a, b)):
            if isinstance(value, (int, float)):
                node.inputs[i].default_value = value
            else:
                tree.links.new(value, node.inputs[i])
        return node.outputs[0]

    axes = tree.nodes.new("ShaderNodeSeparateXYZ")
    tree.links.new(tree.nodes.new("ShaderNodeNewGeometry").outputs["Position"], axes.inputs[0])

    def squared(point):
        dx, dy = op("SUBTRACT", axes.outputs[0], point[0]), op("SUBTRACT", axes.outputs[1], point[1])
        return op("ADD", op("MULTIPLY", dx, dx), op("MULTIPLY", dy, dy))
    return op, squared


def dial_metal():
    material = principled("dial", Base_Color=(0.055, 0.059, 0.072, 1), Metallic=1, Roughness=0.23)
    tree = material.node_tree
    op, squared = maths(tree)
    light = op("ADD", op("DIVIDE", FLUX * UNIT ** 2, op("MAXIMUM", squared(MIZAR), 1e-7)),
               op("DIVIDE", UNIT ** 2, op("MAXIMUM", squared(ALCOR), 1e-7)))
    # Grooves follow equal light but are spaced by 1/sqrt(light), so the cut keeps an even pitch.
    phase = op("MULTIPLY", op("POWER", light, -0.5), 2 * math.pi * GROOVES)
    bump = tree.nodes.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value = 1
    bump.inputs["Distance"].default_value = 0.0062 * number("depth", 1) * 64 / GROOVES
    tree.links.new(op("MULTIPLY", op("SINE", phase), 0.5), bump.inputs["Height"])
    tree.links.new(bump.outputs[0], tree.nodes["Principled BSDF"].inputs["Normal"])
    if view == "hero":
        # Let the metal fall into darkness, so the lights never show up as shapes on the horizon.
        fade = tree.nodes.new("ShaderNodeMapRange")
        fade.interpolation_type = "SMOOTHERSTEP"
        fade.inputs["From Min"].default_value, fade.inputs["From Max"].default_value = number("near", 0.9), number("far", 3.4)
        tree.links.new(op("POWER", squared((0, 0)), 0.5), fade.inputs["Value"])
        black, mix = tree.nodes.new("ShaderNodeBsdfDiffuse"), tree.nodes.new("ShaderNodeMixShader")
        black.inputs["Color"].default_value = (0, 0, 0, 1)
        target = tree.nodes["Material Output"].inputs["Surface"]
        tree.links.new(fade.outputs["Result"], mix.inputs[0])
        tree.links.new(tree.nodes["Principled BSDF"].outputs[0], mix.inputs[1])
        tree.links.new(black.outputs[0], mix.inputs[2])
        tree.links.new(mix.outputs[0], target)
    return material


def lathe(centre, profile, material, sides=256):
    ring = [(math.cos(2 * math.pi * i / sides), math.sin(2 * math.pi * i / sides)) for i in range(sides)]
    vertices = [(centre[0] + r * c, centre[1] + r * s, z) for r, z in profile for c, s in ring]
    faces = [(a * sides + i, a * sides + (i + 1) % sides, (a + 1) * sides + (i + 1) % sides, (a + 1) * sides + i)
             for a in range(len(profile) - 1) for i in range(sides)]
    mesh = bpy.data.meshes.new("lathe")
    mesh.from_pydata(vertices, [], faces)
    mesh.polygons.foreach_set("use_smooth", [True] * len(faces))
    mesh.materials.append(material)
    # Seen at an angle, a star mirrored in the dial reads as a pillar holding it up.
    add("lathe", mesh).visible_glossy = view != "hero"


def star(centre, radius):
    wall = 0.012 + radius * 0.055
    arc = [i * math.pi / 14 for i in range(15)]
    bezel = [(radius + wall, -0.004)]
    bezel += [(radius + wall / 2 * (1 + math.cos(a)), 0.004 + radius * 0.05 + wall / 2 * math.sin(a)) for a in arc]
    bezel += [(radius, -0.004)]
    lathe(centre, bezel, principled("bezel", Base_Color=(0.86, 0.85, 0.83, 1), Metallic=1, Roughness=0.14))

    lume = principled("lume", Base_Color=(0.93, 0.92, 0.89, 1), Roughness=0.32, Coat_Weight=0.6,
                      Coat_Roughness=0.06, Emission_Color=(1, 0.965, 0.90, 1))
    op, squared = maths(lume.node_tree)
    edge = op("MULTIPLY", op("POWER", op("DIVIDE", squared(centre), radius ** 2), 2.2), 0.5)
    lume.node_tree.links.new(op("MULTIPLY", op("SUBTRACT", 1, edge), number("lume", 2.3)),
                             lume.node_tree.nodes["Principled BSDF"].inputs["Emission Strength"])
    dome = [i * math.pi / 48 for i in range(24, 0, -1)]
    lathe(centre, [(radius * 1.001 * math.sin(a), radius * (0.02 + 0.13 * math.cos(a))) for a in dome]
          + [(radius * 0.004, radius * 0.15)], lume)

    glow = bpy.data.lights.new("glow", "POINT")
    glow.energy, glow.color, glow.shadow_soft_size = 0.9 * (radius / 0.15) ** 2, (1, 0.95, 0.87), radius
    lamp = add("glow", glow, (*centre, radius * 1.6))
    lamp.visible_camera = False
    lamp.visible_glossy = view != "hero"


def softbox(location, size, energy, colour=(1, 1, 1)):
    lamp = bpy.data.lights.new("softbox", "AREA")
    lamp.shape, lamp.size, lamp.size_y, lamp.energy, lamp.color = "RECTANGLE", *size, energy, colour
    item = add("softbox", lamp, location, (0, 0, 0))
    item.visible_camera = False
    return item


def plate(material, z, thickness, scales, bevel=0.0):
    curve = bpy.data.curves.new("plate", "CURVE")
    curve.dimensions, curve.fill_mode = "2D", "BOTH"
    for i, scale in enumerate(scales):
        points = outline()[::-1] if i else outline()
        spline = curve.splines.new("POLY")
        spline.points.add(len(points) - 1)
        for point, (x, y) in zip(spline.points, points):
            point.co = (x * scale, y * scale, 0, 1)
        spline.use_cyclic_u = True
    curve.extrude, curve.bevel_depth, curve.bevel_resolution, curve.offset = thickness, bevel, 10, -bevel
    curve.materials.append(material)
    add("plate", curve, (0, 0, z))


metal = dial_metal()
if view == "icon":
    RIM = 0.017
    plate(metal, -0.02, 0.02, [0.985])
    plate(principled("case", Base_Color=(0.34, 0.345, 0.36, 1), Metallic=1, Roughness=0.24),
          -0.03, 0.03, [1, 1 - RIM * 2], RIM * 0.8)
else:
    bpy.ops.mesh.primitive_plane_add(size=60)
    bpy.context.object.data.materials.append(metal)

size = 0.148 * number("star", 1)
star(MIZAR, size)
star(ALCOR, size / math.sqrt(FLUX) * (1.35 if "star" in opt else 1.12))  # optical correction

world = bpy.data.worlds.new("dark")
world.use_nodes = True
scene.world = world
ambient = world.node_tree.nodes["Background"].inputs[0]
camera = bpy.data.cameras.new("camera")
moving = []
if view == "hero":
    ambient.default_value = (0.005, 0.0055, 0.008, 1)
    moving = [softbox((-2.5, 5.5, 3.2), (1.6, 6), 310, WARM), softbox((5, 1.5, 2.4), (1.0, 5), 135, COOL)]
    softbox((0, 2, 7), (6, 6), 36)
    position = (-1.75, -2.05, 1.02)
    camera.lens, camera.shift_x, camera.shift_y = number("lens", 52), number("sx", -0.21), number("sy", 0.015)
    camera.dof.use_dof = True
    camera.dof.focus_distance = (Vector((*MIZAR, 0)) - Vector(position)).length
    camera.dof.aperture_fstop = number("f", 1.8)
    scene.camera = add("camera", camera, position, (-0.02, 0.10, 0))
else:
    ambient.default_value = (0.010, 0.011, 0.015, 1)
    moving = [softbox((-3, 3, 4), (1.15, 5), 170, WARM), softbox((3.3, -2.4, 3.5), (0.95, 4), 105, COOL)]
    softbox((0, 0, 6), (7, 7), 30)
    camera.type = "ORTHO"
    camera.ortho_scale = number("scale", 2 if view == "square" else 2 * 1024 / 824)
    scene.camera = add("camera", camera, (0, 0, 8), (0, 0, 0))

scene.render.engine = "CYCLES"
preferences = bpy.context.preferences.addons["cycles"].preferences
preferences.compute_device_type = "METAL"
preferences.get_devices()
for device in preferences.devices:
    device.use = True
scene.cycles.device = "GPU"
scene.cycles.samples = samples
scene.cycles.use_denoising = True
scene.render.use_persistent_data = True
scene.render.film_transparent = view != "square"  # hero: black above the horizon
scene.render.resolution_x, scene.render.resolution_y = width, height
scene.view_settings.view_transform = "AgX"
scene.view_settings.look = "AgX - Medium High Contrast"
scene.render.image_settings.file_format = "PNG"
scene.render.image_settings.color_mode = "RGBA" if view == "icon" else "RGB"

home = [item.location.copy() for item in moving]
frames = int(opt.get("frames", 1))
for frame in range(frames):
    turn = math.radians(number("turn", 0)) + 2 * math.pi * frame / frames
    for item, start in zip(moving, home):
        item.location = (start.x * math.cos(turn) - start.y * math.sin(turn),
                         start.x * math.sin(turn) + start.y * math.cos(turn), start.z)
        aim(item)
    bpy.context.view_layer.update()
    scene.render.filepath = f"{out}{frame:04d}.png" if frames > 1 else out
    bpy.ops.render.render(write_still=True)
