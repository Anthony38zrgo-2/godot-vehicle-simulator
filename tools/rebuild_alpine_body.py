"""Blender -b --disable-autoexec <source.blend> -P tools/rebuild_alpine_body.py -- <staging-dir> [--install]."""
from pathlib import Path
import hashlib
import json
import shutil
import sys
import subprocess

import bpy

sys.path.insert(0, str(Path(__file__).resolve().parent))
import build_alpine_a110 as base

args = sys.argv[sys.argv.index("--") + 1:]
work = Path(args[0]).resolve()
work.mkdir(exist_ok=True)
base.EXTERIOR_OBJECTS += ("Seats", "Interior")
base.prepare_objects_and_apply_mirror()
base.rotate_all_180_z_and_apply()
wheels = base.separate_wheels_by_quadrant(bpy.data.objects[base.WHEEL_SOURCE_OBJECT])
parts = [bpy.data.objects[name] for name in base.EXTERIOR_OBJECTS]
dims = base.align_geometry_from_blender_measurements(parts, wheels)
for obj in wheels.values():
    bpy.data.objects.remove(obj, do_unlink=True)
assert dims["wheelbase"] == 2.1 and dims["front_track"] == dims["rear_track"] == 1.3
for obj in parts:
    obj.vertex_groups.clear()
body = base.join_exterior(parts)
body.name = "Alpine_A110_1600_Carroceria"
names = [slot.material.name for slot in body.material_slots]
original = base.resolve_material_bake_color


def color(mat):
    if mat.name.startswith("Interior") or mat.name == "Black Paint":
        return (.023, .021, .025, 1), .76
    if mat.name == "Paint (metallic)":
        return (1, 1, 1, 1), .72
    return original(mat)


base.resolve_material_bake_color = color
base.bake_f250_emit_atlas(body, 1024, work / "neutral.png", island_margin=.0025)
# Bake IDs on the same UV islands, including padding for nearest sampling.
ids = bpy.data.images.new("paint_glass", width=1024, height=1024, alpha=False)
ids.colorspace_settings.name = "Non-Color"
for name, slot in zip(names, body.material_slots):
    tree = slot.material.node_tree
    emit = next(n for n in tree.nodes if n.type == "EMISSION")
    ao = next(n for n in tree.nodes if n.type == "AMBIENT_OCCLUSION")
    dot = next(n for n in tree.nodes if n.type == "VECT_MATH")
    encode = tree.nodes.new("ShaderNodeMath")
    encode.operation = "MULTIPLY_ADD"
    encode.inputs[1].default_value = encode.inputs[2].default_value = .5
    tree.links.new(dot.outputs["Value"], encode.inputs[0])
    packed = tree.nodes.new("ShaderNodeCombineColor")
    packed.inputs[0].default_value = {"Paint (metallic)": 1., "Glass": .5}.get(name, 0.)
    tree.links.new(ao.outputs["AO"], packed.inputs[1])
    tree.links.new(encode.outputs[0], packed.inputs[2])
    tree.links.new(packed.outputs[0], emit.inputs[0])
    target = tree.nodes.new("ShaderNodeTexImage")
    target.image = ids
    tree.nodes.active = target
bpy.context.scene.cycles.samples = 8
bpy.ops.object.bake(type="EMIT", margin=9, margin_type="EXTEND", use_clear=True)
ids.filepath_raw = str(work / "ids.png")
ids.file_format = "PNG"
ids.save()
subprocess.run(["python", str(Path(__file__).with_name("alpine_body_atlas.py")), str(work)], check=True)
mat = base.make_psx_material("AlpineA110_Stylized_PSX", work / "alpine_azul_frances.png", .64, .08)
# Use the original glass covers and reflectors, independent of the paint UVs.
mesh = body.data
lenses = [(p.index, names[p.material_index]) for p in mesh.polygons
          if names[p.material_index] in ("Shade", "Headlight") and p.center.y > 1.25]
base.apply_single_material(body, mat)
texture = Path(__file__).parent / "assets/alpine/a110_lenses.png"
mesh.materials.append(base.make_psx_material("A110_Lenses", texture, .24, .18))
uv = mesh.uv_layers["Atlas"].data
for index, name in lenses:
    face = mesh.polygons[index]
    face.material_index = 1
    side = 1 if face.center.x > 0 else -1
    main = abs(face.center.x) > .42
    for loop in face.loop_indices:
        x, y, z = mesh.vertices[mesh.loops[loop].vertex_index].co
        if name == "Shade":
            # The aerodynamic outer cover sweeps back toward the fender.
            u = (x - side * .557) / .102
            v = ((z - .582) - .44 * (y - 1.47)) / .165
        elif main:
            u, v = (x - side * .553) / .082, (z - .574) / .082
        else:
            u, v = (x - side * .3275) / .0645, (z - .5145) / .0645
        radius = max(1., (u*u + v*v)**.5)
        center = .258 if main else .741
        uv[loop].uv = (center - .238 * u / radius, .507 + .258 * v / radius)
mesh.update()
base.export_single_glb(body, work / "chassis.glb")
base.patch_glb_nearest_samplers(work / "chassis.glb")

if "--install" in args:
    rally = base.PROJECT_ROOT / "game/assets/rally"
    manifest = base.OUTPUT_DIR / "manifest.json"
    meta = json.loads(manifest.read_bytes())
    raw = (work / "chassis.glb").read_bytes()
    meta["chassis"].update(sha256=hashlib.sha256(raw).hexdigest(), size_bytes=len(raw),
                           exported_nodes=[body.name])
    meta["source"]["runtime_visuals"]["blend_sha256"] = base.sha256_file(Path(bpy.data.filepath))
    for suffix in ("livery_data", "glass_reflection"):
        name = f"rt-alpine-a110_{suffix}.png"
        shutil.copyfile(work / name, rally / "liveries" / name)
    for name in ("chassis_alpine_azul_frances.png", "chassis_exterior_psx.png"):
        shutil.copyfile(work / "alpine_azul_frances.png", base.OUTPUT_DIR / name)
    (base.OUTPUT_DIR / "chassis.glb").write_bytes(raw)
    manifest.write_bytes((json.dumps(meta, indent=2, ensure_ascii=False) + "\n").encode())
