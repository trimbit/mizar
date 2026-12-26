"""Key visual: the light of Mizar and Alcor as stacked plates, one per quarter magnitude.

node plates.mjs /tmp/plates.json
blender -b --factory-startup -P keyvisual.py -- /tmp/plates.json out.png 2560 1280 96 wide
"""
import json
import sys

import bpy
from mathutils import Vector

plates_path, out, width, height, samples, view = sys.argv[sys.argv.index("--") + 1:]
bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene

BASE = -7.0  # magnitude at ground level; fainter plates sink towards the horizon
RISE = 0.30  # height per magnitude
THICKNESS = 0.052
STOPS = [(-11, "020110"), (-7, "04031A"), (-4.5, "0B0838"), (-3.0, "1A1080"), (-1.6, "2A14C8"),
         (-0.6, "3D2BFF"), (0.35, "1E8BFF"), (1.1, "3FE3FF"), (2.0, "C8F8FF")]
VIEWS = {  # location, target, focal length
    "hero": ((-2.9, -6.4, 4.5), (0.62, 0, 1.72), 47),
    "wide": ((-2.9, -6.4, 4.7), (-1.0, 0, 1.78), 44),
    "tall": ((-2.2, -7.2, 6.2), (0.42, 0, 1.5), 46),
}


def linear(code):
    channels = [int(code[i:i + 2], 16) / 255 for i in (0, 2, 4)]
    return [c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in channels]


def colour(magnitude):
    for (a, low), (b, high) in zip(STOPS, STOPS[1:]):
        if magnitude <= b:
            t = (magnitude - a) / (b - a)
            return [x + (y - x) * t for x, y in zip(linear(low), linear(high))]
    return linear(STOPS[-1][1])


def principled(name, **values):
    material = bpy.data.materials.new(name)
    material.use_nodes = True
    node = material.node_tree.nodes["Principled BSDF"]
    for key, value in values.items():
        node.inputs[key.replace("_", " ")].default_value = value
    return material


def add(name, data, location=(0, 0, 0), target=None):
    item = bpy.data.objects.new(name, data)
    item.location = location
    if target:
        item.rotation_euler = (Vector(target) - Vector(location)).to_track_quat("-Z", "Y").to_euler()
    scene.collection.objects.link(item)
    return item


for plate in json.load(open(plates_path)):
    m = plate["m"]
    curve = bpy.data.curves.new("plate", "CURVE")
    curve.dimensions, curve.fill_mode = "2D", "BOTH"
    spline = curve.splines.new("POLY")
    spline.points.add(len(plate["points"]) - 1)
    for point, (x, y) in zip(spline.points, plate["points"]):
        point.co = (x, y, 0, 1)
    spline.use_cyclic_u = True
    curve.extrude, curve.bevel_depth, curve.bevel_resolution, curve.offset = THICKNESS / 2, 0.009, 2, -0.009
    rgb = (*colour(m), 1)
    curve.materials.append(principled(
        "plate", Base_Color=rgb, Roughness=0.38, Subsurface_Weight=0.55,
        Subsurface_Radius=(0.05, 0.08, 0.25), Subsurface_Scale=0.35,
        Coat_Weight=0.35, Coat_Roughness=0.12, Emission_Color=rgb,
        Emission_Strength=0.34 * max(0, (m + 5.5) / 7.5) ** 2))
    add("plate", curve, (0, 0, (m - BASE) * RISE))


def star(x, magnitude, radius):
    z = (magnitude - BASE) * RISE + 0.055
    bpy.ops.mesh.primitive_cylinder_add(vertices=160, radius=radius, depth=0.05, location=(x, 0, z))
    disc = bpy.context.object
    bevel = disc.modifiers.new("bevel", "BEVEL")
    bevel.width, bevel.segments = 0.012, 3
    disc.data.materials.append(principled("star", Emission_Color=(0.93, 0.97, 1, 1), Emission_Strength=9))
    glow = bpy.data.lights.new("glow", "POINT")
    glow.energy, glow.color, glow.shadow_soft_size = 26 * (radius / 0.18) ** 2, (0.62, 0.84, 1), radius
    add("glow", glow, (x, 0, z + 0.42))


def area(location, target, size, energy, colour_, glossy=True):
    lamp = bpy.data.lights.new("area", "AREA")
    lamp.shape, lamp.size, lamp.energy, lamp.color = "DISK", size, energy, colour_
    item = add("area", lamp, location, target)
    item.visible_glossy, item.visible_camera = glossy, False


star(0, 2.0, 0.155)
star(1, 1.25, 0.092)
area((-8, -3.5, 2.6), (0, 0, 1.0), 3, 900, (0.45, 0.28, 1))
area((8, -4.2, 1.9), (0.8, 0, 1.1), 2.2, 1050, (1, 0.03, 0.12))  # H-alpha rim
area((22, 40, 34), (0, 0, 0), 130, 12500, (0.30, 0.26, 1))
area((-2, -6, 9), (0, 0, 1), 5, 160, (0.5, 0.55, 1), glossy=False)

world = bpy.data.worlds.new("night")
world.use_nodes = True
world.node_tree.nodes["Background"].inputs[0].default_value = (0.004, 0.003, 0.016, 1)
scene.world = world

location, target, lens = VIEWS[view]
camera = bpy.data.cameras.new("camera")
camera.lens = lens
camera.dof.use_dof = True
camera.dof.focus_distance = (Vector((0.3, 0, 2.4)) - Vector(location)).length
camera.dof.aperture_fstop = 0.45
scene.camera = add("camera", camera, location, target)

scene.render.engine = "CYCLES"
preferences = bpy.context.preferences.addons["cycles"].preferences
preferences.compute_device_type = "METAL"
preferences.get_devices()
for device in preferences.devices:
    device.use = True
scene.cycles.device = "GPU"
scene.cycles.samples = int(samples)
scene.cycles.use_denoising = True
scene.render.resolution_x, scene.render.resolution_y = int(width), int(height)
scene.view_settings.view_transform = "Khronos PBR Neutral"
scene.view_settings.exposure = 0.15
scene.render.image_settings.file_format = "PNG"
scene.render.filepath = out
bpy.ops.render.render(write_still=True)
