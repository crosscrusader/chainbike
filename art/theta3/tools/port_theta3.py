"""Port THETA3 (the Rigify-rigged model) to the game with THETA2's animations.

blender -b assets/characters/theta/THETA3_game.blend --factory-startup --python art/theta3/tools/port_theta3.py

THETA3_game.blend is only read, never saved. Steps:
  1. Build a deform-only "THETA_Skeleton" from rig.002's DEF- bones and bind every mesh to it
     (Godot can't use the Rigify rig or B-Bones).
  2. Carry the THETA_* actions over from THETA2's skeleton. Both models share the same rest-pose
     mesh, but rig.002 has its joints in different places (e.g. a higher knee), so the old bone
     rotations can't be replayed as they are. Each frame, every body part gets the same
     armature-space rotation it had on THETA2.
  3. Save art/theta3/THETA3_export.blend and write assets/characters/theta/theta3.glb.
"""
import bpy, os, re
from mathutils import Vector, Matrix

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, "..", "..", ".."))
T2 = os.path.join(ROOT, "art", "theta2", "THETA2_game.blend")
OUT_BLEND = os.path.join(ROOT, "art", "theta3", "THETA3_export.blend")
OUT_GLB = os.path.join(ROOT, "assets", "characters", "theta", "theta3.glb")
SKEL = "THETA_Skeleton"
sc = bpy.context.scene

rig = bpy.data.objects["rig.002"]
rig.data.pose_position = "REST"
bpy.context.view_layer.update()
deform = [b for b in rig.data.bones if b.use_deform]
deform_names = {b.name for b in deform}

# ------------------------------------------------------------ THETA2 skeleton + its actions
mine = {a.name for a in bpy.data.actions if a.name.startswith("THETA_")}
for n in mine:
    bpy.data.actions[n].name = "T3_" + n
with bpy.data.libraries.load(T2) as (src, dst):
    dst.objects = [SKEL]
    dst.actions = [a for a in src.actions if a.startswith("THETA_")]
old = dst.objects[0]
old.name = "OLD_Skeleton"
sc.collection.objects.link(old)
old_actions = {a.name: a for a in dst.actions}


def fcurves(act):
    for layer in act.layers:
        for strip in layer.strips:
            for bag in strip.channelbags:
                yield from bag.fcurves


def sig(act):
    return sorted((f.data_path, f.array_index,
                   tuple((round(k.co.x, 3), round(k.co.y, 4)) for k in f.keyframe_points))
                  for f in fcurves(act))


for n, a in sorted(old_actions.items()):
    t3 = bpy.data.actions.get("T3_" + n)
    print("ACTION", n, "same in THETA3 file:", t3 is not None and sig(t3) == sig(a))
for n in mine:
    bpy.data.actions.remove(bpy.data.actions["T3_" + n])

# ------------------------------------------------------------ new skeleton
old_parent = {b.name: (b.parent.name if b.parent else None) for b in old.data.bones}


def def_parent(b):
    if b.name in old_parent:
        return old_parent[b.name]        # same hierarchy as THETA2
    p = b.parent
    while p is not None and not p.use_deform:
        p = p.parent
    return p.name if p else "DEF-spine.006"   # the new bones are all face bones


data = bpy.data.armatures.new(SKEL)
skel = bpy.data.objects.new(SKEL, data)
sc.collection.objects.link(skel)
skel.matrix_world = rig.matrix_world.copy()
for o in bpy.context.selected_objects:
    o.select_set(False)
bpy.context.view_layer.objects.active = skel
skel.select_set(True)
bpy.ops.object.mode_set(mode="EDIT")
eb = data.edit_bones
root = eb.new("root")
root.head, root.tail, root.roll = Vector((0, 0, 0)), Vector((0, 0.25, 0)), 0
for b in deform:
    e = eb.new(b.name)
    e.head, e.tail = b.head_local, b.tail_local
    e.matrix = b.matrix_local
    e.bbone_segments = 1
for b in deform:
    e = eb[b.name]
    e.parent = eb[def_parent(b)]
    e.use_connect = False
root.use_deform = False
bpy.ops.object.mode_set(mode="OBJECT")
print("bones", len(data.bones), "missing vs THETA2:", sorted(set(old_parent) - set(data.bones.keys())))

# ------------------------------------------------------------ bind meshes
meshes = [o for o in bpy.data.objects if o.type == "MESH"
          and any(m.type == "ARMATURE" and m.object == rig for m in o.modifiers)]


def fill_unweighted(o):
    """Give verts with no deform weight the weights of the nearest weighted vert."""
    names = {g.index: g.name for g in o.vertex_groups}
    good, bad = [], []
    for v in o.data.vertices:
        w = {g.group: g.weight for g in v.groups if names[g.group] in deform_names and g.weight > 1e-4}
        (good if sum(w.values()) > 1e-2 else bad).append((v, w))
    for v, _ in bad:
        _, w = min(good, key=lambda gw: (gw[0].co - v.co).length_squared)
        for gi, x in w.items():
            o.vertex_groups[gi].add([v.index], x, "REPLACE")
    if bad:
        print("  filled unweighted verts", o.name, len(bad))


for o in meshes:
    mods = list(o.modifiers)
    first = next(i for i, m in enumerate(mods) if m.type == "ARMATURE" and m.object == rig)
    n_before = sum(1 for m in mods[:first] if m.type == "ARMATURE")
    for m in mods:
        if m.type == "ARMATURE":
            o.modifiers.remove(m)
    am = o.modifiers.new("Skeleton", "ARMATURE")
    am.object = skel
    bpy.context.view_layer.objects.active = o
    bpy.ops.object.modifier_move_to_index(modifier=am.name, index=first - n_before)
    mw = o.matrix_world.copy()
    o.parent, o.parent_type = skel, "OBJECT"
    o.matrix_world = mw
    fill_unweighted(o)
print("bound", [o.name for o in meshes])

# ------------------------------------------------------------ automatic-weight clean-up (export only)
def drop_weights(o, pattern, fallback):
    """Remove stray influences; verts left with nothing go to `fallback`."""
    names = {g.index: g.name for g in o.vertex_groups}
    for v in o.data.vertices:
        ws = [(g.group, g.weight) for g in v.groups if names[g.group] in deform_names and g.weight > 0]
        stray = [gi for gi, _ in ws if re.search(pattern, names[gi])]
        if not stray:
            continue
        keep = sum(w for gi, w in ws if gi not in stray)
        for gi in stray:
            o.vertex_groups[gi].remove([v.index])
        if keep < 0.05:
            (o.vertex_groups.get(fallback) or o.vertex_groups.new(name=fallback)).add([v.index], 1.0, "REPLACE")


def make_rigid(o, bone_for):
    for g in o.vertex_groups:
        if g.name in deform_names:
            g.remove([v.index for v in o.data.vertices])
    for v in o.data.vertices:
        n = bone_for(o.matrix_world @ v.co)
        (o.vertex_groups.get(n) or o.vertex_groups.new(name=n)).add([v.index], 1.0, "REPLACE")


# hard plates: the shin guards follow only their own shin (one vert was pulled by the other leg)
make_rigid(bpy.data.objects["Cube.002"], lambda p: "DEF-shin.L" if p.x > 0 else "DEF-shin.R")
make_rigid(bpy.data.objects["Cube.005"], lambda p: "DEF-shin.L")          # Mirror makes the .R copy
drop_weights(bpy.data.objects["Plane"], r"arm|shoulder", "DEF-spine.006")   # arms pulled the hair
drop_weights(bpy.data.objects["Cylinder"], r"thumb|palm", "DEF-forearm.L.001")  # thumb bent the gauntlet

# the pupil faces into the head; Blender shows it anyway but Godot culls back faces
bpy.data.objects["Cube.003"].data.flip_normals()

# ------------------------------------------------------------ retarget
for pb in skel.pose.bones:
    pb.rotation_mode = "QUATERNION"


def depth(b):
    return 0 if b.parent is None else 1 + depth(b.parent)


ORDER = sorted(data.bones, key=depth)
REST3 = {b.name: b.matrix_local.copy() for b in data.bones}
REST2 = {b.name: b.matrix_local.copy() for b in old.data.bones}
old.animation_data_create()
skel.animation_data_create()
sc.render.fps, sc.render.fps_base = 30, 1.0

for name, src_act in sorted(old_actions.items()):
    for pb in old.pose.bones:
        pb.matrix_basis.identity()
    old.animation_data.action = src_act
    old.animation_data.action_slot = src_act.slots[0]
    keyed = set()
    for f in fcurves(src_act):
        m = re.match(r'pose\.bones\["(.+?)"\]', f.data_path)
        if m:
            keyed.add(m.group(1))
    start, end = (int(round(x)) for x in src_act.frame_range)
    cyclic, use_range = src_act.use_cyclic, src_act.use_frame_range
    src_act.name = "OLD_" + name
    act = bpy.data.actions.new(name)
    act.use_fake_user = True
    skel.animation_data.action = act
    prev = {}
    for frame in range(start, end + 1):
        sc.frame_set(frame)
        bpy.context.view_layer.update()
        posed = {}
        for b in ORDER:
            rest = REST3[b.name]
            par = b.parent.name if b.parent else None
            # where the bone would be if it only followed its parent
            inherit = (posed[par] @ REST3[par].inverted() @ rest) if par else rest.copy()
            if b.name in keyed and b.name in REST2:
                opb = old.pose.bones[b.name]
                delta = opb.matrix @ REST2[b.name].inverted()      # what this body part did on THETA2
                q = (delta.to_quaternion() @ rest.to_quaternion()).normalized()
                loc = (delta @ rest.to_translation()) if b.name == "DEF-spine" else inherit.to_translation()
                m = Matrix.Translation(loc) @ q.to_matrix().to_4x4()
            else:
                m = inherit
            posed[b.name] = m
            if b.name not in keyed:
                continue
            basis = inherit.inverted() @ m
            pb = skel.pose.bones[b.name]
            q = basis.to_quaternion()
            if b.name in prev and prev[b.name].dot(q) < 0:
                q = -q
            prev[b.name] = q.copy()
            pb.rotation_quaternion = q
            pb.keyframe_insert("rotation_quaternion", frame=frame)
            if b.name == "DEF-spine":
                pb.location = basis.to_translation()
                pb.keyframe_insert("location", frame=frame)
    act.frame_range = (start, end)
    act.use_frame_range, act.use_cyclic = use_range, cyclic
    for f in fcurves(act):
        for k in f.keyframe_points:
            k.interpolation = "LINEAR"
    skel.animation_data.action = None
    print("retargeted", name, start, end, "bones", len(keyed))

# The joints moved, so the soles ended up a few cm off the floor plane. Shift the whole clip so the
# boots touch z = 0 on average (a constant per clip, the motion itself is unchanged).
boots = bpy.data.objects["Cube.004"]
spine_q = REST3["DEF-spine"].to_quaternion()
for name in ("THETA_Walk", "THETA_Run", "THETA_Crouch"):
    act = bpy.data.actions[name]
    skel.animation_data.action = act
    skel.animation_data.action_slot = act.slots[0]
    lows = []
    for frame in range(int(act.frame_range[0]), int(act.frame_range[1]) + 1):
        sc.frame_set(frame)
        ev = boots.evaluated_get(bpy.context.evaluated_depsgraph_get())
        lows.append(min((ev.matrix_world @ v.co).z for v in ev.data.vertices))
    shift = -sum(lows) / len(lows)
    off = spine_q.inverted() @ Vector((0, 0, shift))
    for f in fcurves(act):
        if f.data_path == 'pose.bones["DEF-spine"].location':
            for k in f.keyframe_points:
                k.co.y += off[f.array_index]
            f.update()
    print("floor shift", name, round(shift, 3))
skel.animation_data.action = None

# ------------------------------------------------------------ clean up, save
old.animation_data.action = None
bpy.data.objects.remove(old)
for a in list(bpy.data.actions):
    if a.name.startswith("OLD_"):
        bpy.data.actions.remove(a)
for pb in skel.pose.bones:
    pb.matrix_basis.identity()
for o in bpy.data.objects:
    if o.type == "ARMATURE" and o is not skel:
        o.hide_render = o.hide_viewport = True
bpy.ops.wm.save_as_mainfile(filepath=OUT_BLEND, copy=True)

# ------------------------------------------------------------ export (same options as THETA2)
for o in bpy.context.view_layer.objects:
    o.select_set(False)
for o in [skel] + [m for m in meshes if not m.hide_render]:
    o.hide_viewport = False
    o.hide_set(False)
    o.select_set(True)
bpy.context.view_layer.objects.active = skel
kw = dict(filepath=OUT_GLB, export_format="GLB", use_selection=True, export_apply=True, export_normals=True,
          export_tangents=False, export_texcoords=True, export_materials="EXPORT", export_image_format="AUTO",
          export_skins=True, export_all_influences=False, export_def_bones=False, export_animations=True,
          export_animation_mode="ACTIONS", export_force_sampling=True, export_frame_step=1,
          export_anim_single_armature=True, export_reset_pose_bones=True, export_morph=False, export_yup=True,
          export_extras=False, export_lights=False, export_cameras=False)
props = bpy.ops.export_scene.gltf.get_rna_type().properties.keys()
bpy.ops.export_scene.gltf(**{k: v for k, v in kw.items() if k in props})
print("wrote", OUT_GLB)
