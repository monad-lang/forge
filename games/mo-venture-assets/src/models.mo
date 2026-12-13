// Mo Venture's character and object models, as one Binary glTF file
// (`web/models/models.glb`).
//
// The game does not build heroes, robots or puzzle props out of code any
// more: this module is the single source for their parts. Each model is a
// root node tagged with its runtime name (`hero_xiaozhu`, `robot_scout`,
// `crate`, ...) and one child node per part, with a unit mesh (cube, sphere
// or cylinder) scaled by the part's local TRS. A part's material is named
// after the mb_palette the game already loads (`wood`, `stone`, `dark`, ...),
// so the loader can bind it to the mb_textured material it has; the glTF
// material also carries the colour and (for the mb_textured ones) the image
// URI, so the file reads correctly on its own in a glTF viewer such as
// Forge Studio.
//
// `export-models` writes the file; `games/mo-venture/src/model.mo` reads it.

use std::map {HashMap, Map}
use init::shared {Shared}
use forge_math {Vec3, vec3, Quat, quat_identity, quat_mul, quat_from_axis_angle}
use forge_render {mesh_cube, mesh_sphere, mesh_cylinder, MeshData}
use forge_gltf {
    Jv, GltfOut, Added, gltf_empty, gltf_add_mesh, gltf_add_material,
    gltf_add_image_uri, gltf_add_texture, gltf_add_material_textured,
    gltf_node, gltf_add_node, gltf_glb
}

/// One part of a model: a name, which unit primitive draws it, the palette
/// material's name, and its local TRS. `Copy` (all fields are).
pub struct ModelPartSpec {
    name : String,
    prim : I64,
    mat : String,
    at : Vec3,
    rot : Quat,
    scale : Vec3
}

pub instance Copy ModelPartSpec {
    def copy (p : ModelPartSpec) : Pair ModelPartSpec ModelPartSpec := Pair.pair p p
}

def mpart (name : String) (prim : I64) (mat : String) (at : Vec3) (s : Vec3) : ModelPartSpec :=
    { name := name, prim := prim, mat := mat, at := at, rot := quat_identity, scale := s : ModelPartSpec }

def mpart_rot (name : String) (prim : I64) (mat : String) (at : Vec3) (r : Quat) (s : Vec3) : ModelPartSpec :=
    { name := name, prim := prim, mat := mat, at := at, rot := r, scale := s : ModelPartSpec }

def prim_cube : I64 := 0

def prim_sphere : I64 := 1

def prim_cylinder : I64 := 2

/// The builder: the glTF document, plus the mesh and material already
/// written (one per primitive/material pair). `Copy` (identity).
pub struct ModelBuild {
    g : GltfOut,
    meshes : HashMap String I64,
    mats : HashMap String I64
}

instance Copy ModelBuild {
    def copy (b : ModelBuild) : Pair ModelBuild ModelBuild := Pair.pair b b
}

def mb_empty : ModelBuild := { g := gltf_empty, meshes := Map.empty, mats := Map.empty : ModelBuild }

def mb_pair_key (prim : I64) (mat : String) : String :=
    String.concat (I64.to_string prim) (String.concat "/" mat)

/// The unit mesh for `prim`, shared by every part with the same material.
def mb_mesh_for (b : ModelBuild) (prim : I64) (mat : String) : Pair ModelBuild I64 :=
    match Map.lookup (mb_pair_key prim mat) b.meshes {
        Option.some i => Pair.pair b i,
        Option.none =>
            match Map.lookup mat b.mats {
                Option.none => Pair.pair b (0 - 1),
                Option.some mi0 =>
                    let mi : I64 := mi0 in
                    let md : MeshData :=
                        if prim == prim_sphere then mesh_sphere 0.5 10 16
                        else if prim == prim_cylinder then mesh_cylinder 0.5 1.0 10
                        else mesh_cube 0.5 in
                    let a : Added := gltf_add_mesh b.g (mb_pair_key prim mat) md mi in
                    Pair.pair { b with g := a.g, meshes := Map.insert (mb_pair_key prim mat) a.index b.meshes }
                        a.index
            }
    }

def mb_textured (mat : String) : Option (Pair String (Pair F64 F64)) :=
    if mat == "grass" then Option.some (Pair.pair "/textures/grass.png" (Pair.pair 1.0 1.0))
    else if mat == "stone" then Option.some (Pair.pair "/textures/stone.png" (Pair.pair 1.0 1.0))
    else if mat == "wood" then Option.some (Pair.pair "/textures/wood.png" (Pair.pair 1.0 1.0))
    else if mat == "brick" then Option.some (Pair.pair "/textures/brick.png" (Pair.pair 1.0 1.0))
    else if mat == "metal" then Option.some (Pair.pair "/textures/metal.png" (Pair.pair 1.0 1.0))
    else if mat == "ice" then Option.some (Pair.pair "/textures/ice.png" (Pair.pair 1.0 1.0))
    else if mat == "green" then Option.some (Pair.pair "/textures/grass.png" (Pair.pair 0.55 0.95))
    else if mat == "crumble" then Option.some (Pair.pair "/textures/wood.png" (Pair.pair 0.9 0.76))
    else Option.none

/// A mb_palette colour: (r, g, b, unlit).
def mb_palette (mat : String) : List F64 :=
    if mat == "pink" then [1.0, 0.68, 0.75, 0.0]
    else if mat == "snout" then [0.93, 0.5, 0.6, 0.0]
    else if mat == "ginger" then [1.0, 0.6, 0.22, 0.0]
    else if mat == "ginger_dark" then [0.78, 0.38, 0.12, 0.0]
    else if mat == "white" then [0.97, 0.97, 0.97, 0.0]
    else if mat == "dark" then [0.14, 0.15, 0.2, 0.0]
    else if mat == "spark" then [1.0, 0.92, 0.35, 0.0]
    else if mat == "gold" then [0.95, 0.78, 0.26, 0.0]
    else if mat == "flag_off" then [0.85, 0.25, 0.25, 0.0]
    else if mat == "flag_on" then [0.25, 0.9, 0.4, 0.0]
    else if mat == "board" then [0.93, 0.88, 0.72, 0.0]
    else if mat == "beacon" then [0.45, 0.95, 1.0, 1.0]
    else if mat == "sun" then [1.0, 0.96, 0.78, 1.0]
    else if mat == "hazard" then [1.0, 0.32, 0.22, 1.0]
    else [1.0, 1.0, 1.0, 0.0]

def mb_f64_at (xs : List F64) (i : I64) (d : F64) : F64 :=
    match List.get i xs {
        Option.some v => v,
        Option.none => d
    }

/// Add material `mat` once; answers its glTF index.
def mb_material_for (b : ModelBuild) (mat : String) : Pair ModelBuild I64 :=
    match Map.lookup mat b.mats {
        Option.some i => Pair.pair b i,
        Option.none =>
            match mb_textured mat {
                Option.some t0 =>
                    match t0 {
                        Pair.pair uri tint0 =>
                            match tint0 {
                                Pair.pair tr tg =>
                                    let img : Added := gltf_add_image_uri b.g uri in
                                    let tex : Added := gltf_add_texture img.g img.index in
                                    let col : Shared (List F64) := Shared.of (mb_palette mat) in
                                    let a : Added :=
                                        gltf_add_material_textured tex.g mat tex.index
                                            (mb_f64_at (Shared.get col) 0 1.0) (mb_f64_at (Shared.get col) 1 1.0)
                                            (mb_f64_at (Shared.get col) 2 1.0) 1.0 tr tg in
                                    Pair.pair { b with g := a.g, mats := Map.insert mat a.index b.mats } a.index
                            }
                    },
                Option.none =>
                    let col : Shared (List F64) := Shared.of (mb_palette mat) in
                    let unlit : Bool := mb_f64_at (Shared.get col) 3 0.0 > 0.5 in
                    let a : Added :=
                        gltf_add_material b.g mat (mb_f64_at (Shared.get col) 0 1.0)
                            (mb_f64_at (Shared.get col) 1 1.0) (mb_f64_at (Shared.get col) 2 1.0)
                            1.0 unlit 0.55 in
                    Pair.pair { b with g := a.g, mats := Map.insert mat a.index b.mats } a.index
            }
    }

/// A leaf node: a unit mesh with its own TRS. Answers the node index.
def mb_part_node (b : ModelBuild) (p : ModelPartSpec) : Pair ModelBuild I64 :=
    match mb_material_for b p.mat {
        Pair.pair b1 mi =>
            match mb_mesh_for b1 p.prim p.mat {
                Pair.pair b2 mesh_ix =>
                    let bb : ModelBuild := b2 in
                    let n : Jv := gltf_node p.name mesh_ix p.at p.rot p.scale List.empty Jv.jnull in
                    let a : Added := gltf_add_node bb.g n in
                    Pair.pair { bb with g := a.g } a.index
            }
    }

#[terminating]
def mb_part_nodes (b : ModelBuild) (ps : List ModelPartSpec) (kids : List I64) : Pair ModelBuild (List I64) :=
    match ps {
        List.empty => Pair.pair b kids,
        List.cons p rest =>
            match mb_part_node b p {
                Pair.pair b1 i => mb_part_nodes b1 rest (List.cons i kids)
            }
    }

/// A model: one tagged root node with `ps` as its children.
def mb_model_node (b : ModelBuild) (tag : String) (ps : List ModelPartSpec) : Pair ModelBuild I64 :=
    match mb_part_nodes b ps List.empty {
        Pair.pair b1 kids =>
            let bb : ModelBuild := b1 in
            let n : Jv := gltf_node tag (0 - 1) (vec3 0.0 0.0 0.0) quat_identity (vec3 1.0 1.0 1.0)
                kids Jv.jnull in
            let a : Added := gltf_add_node bb.g n in
            Pair.pair { bb with g := a.g } a.index
    }

// ── The models ──────────────────────────────────────────────────────

def mb_x_axis : Vec3 := vec3 1.0 0.0 0.0

def mb_z_axis : Vec3 := vec3 0.0 0.0 1.0

def mb_scale1 : Vec3 := vec3 1.0 1.0 1.0

def hero_xiaozhu_parts : List ModelPartSpec :=
    let ear : Quat := quat_from_axis_angle mb_x_axis 0.5 in
    [ mpart "body" prim_sphere "pink" (vec3 0.0 (0.0 - 0.12) 0.0) (vec3 1.0 0.95 1.0),
      mpart "snout" prim_sphere "snout" (vec3 0.0 (0.0 - 0.1) 0.46) (vec3 0.34 0.24 0.16),
      mpart "nostril_r" prim_cube "dark" (vec3 0.06 (0.0 - 0.1) 0.54) (vec3 0.05 0.08 0.02),
      mpart "nostril_l" prim_cube "dark" (vec3 (0.0 - 0.06) (0.0 - 0.1) 0.54) (vec3 0.05 0.08 0.02),
      mpart "eye_r" prim_sphere "dark" (vec3 0.15 0.1 0.42) (vec3 0.09 0.11 0.06),
      mpart "eye_l" prim_sphere "dark" (vec3 (0.0 - 0.15) 0.1 0.42) (vec3 0.09 0.11 0.06),
      mpart_rot "ear_r" prim_cube "snout" (vec3 0.22 0.36 0.12) (quat_mul (quat_from_axis_angle mb_z_axis (0.0 - 0.35)) ear) (vec3 0.2 0.22 0.06),
      mpart_rot "ear_l" prim_cube "snout" (vec3 (0.0 - 0.22) 0.36 0.12) (quat_mul (quat_from_axis_angle mb_z_axis 0.35) ear) (vec3 0.2 0.22 0.06),
      mpart "hoof_r" prim_cube "snout" (vec3 0.2 (0.0 - 0.62) 0.06) (vec3 0.22 0.14 0.3),
      mpart "hoof_l" prim_cube "snout" (vec3 (0.0 - 0.2) (0.0 - 0.62) 0.06) (vec3 0.22 0.14 0.3),
      mpart "tail" prim_sphere "snout" (vec3 0.0 0.0 (0.0 - 0.52)) (vec3 0.12 0.12 0.12),
      mpart "tail_tip" prim_sphere "snout" (vec3 0.05 0.09 (0.0 - 0.56)) (vec3 0.08 0.08 0.08) ]

def hero_xiaomao_parts : List ModelPartSpec :=
    let ear : Quat := quat_from_axis_angle mb_z_axis 0.785 in
    [ mpart "body" prim_sphere "ginger" (vec3 0.0 (0.0 - 0.12) 0.0) (vec3 0.95 1.0 0.95),
      mpart "muzzle" prim_sphere "white" (vec3 0.0 (0.0 - 0.14) 0.4) (vec3 0.36 0.24 0.2),
      mpart "nose" prim_sphere "pink" (vec3 0.0 (0.0 - 0.05) 0.5) (vec3 0.08 0.06 0.05),
      mpart "eye_r" prim_sphere "green" (vec3 0.15 0.1 0.41) (vec3 0.11 0.15 0.06),
      mpart "eye_l" prim_sphere "green" (vec3 (0.0 - 0.15) 0.1 0.41) (vec3 0.11 0.15 0.06),
      mpart "pupil_r" prim_cube "dark" (vec3 0.15 0.1 0.44) (vec3 0.03 0.11 0.02),
      mpart "pupil_l" prim_cube "dark" (vec3 (0.0 - 0.15) 0.1 0.44) (vec3 0.03 0.11 0.02),
      mpart "whisker_r" prim_cube "white" (vec3 0.24 (0.0 - 0.1) 0.44) (vec3 0.26 0.015 0.015),
      mpart "whisker_l" prim_cube "white" (vec3 (0.0 - 0.24) (0.0 - 0.1) 0.44) (vec3 0.26 0.015 0.015),
      mpart_rot "ear_r" prim_cube "ginger_dark" (vec3 0.22 0.36 0.05) (quat_mul (quat_from_axis_angle mb_z_axis (0.0 - 0.3)) ear) (vec3 0.2 0.2 0.08),
      mpart_rot "ear_l" prim_cube "ginger_dark" (vec3 (0.0 - 0.22) 0.36 0.05) (quat_mul (quat_from_axis_angle mb_z_axis 0.3) ear) (vec3 0.2 0.2 0.08),
      mpart "paw_r" prim_cube "white" (vec3 0.2 (0.0 - 0.62) 0.06) (vec3 0.22 0.14 0.3),
      mpart "paw_l" prim_cube "white" (vec3 (0.0 - 0.2) (0.0 - 0.62) 0.06) (vec3 0.22 0.14 0.3),
      mpart_rot "tail" prim_cylinder "ginger" (vec3 0.0 0.05 (0.0 - 0.62)) (quat_from_axis_angle mb_x_axis (0.0 - 0.55)) (vec3 0.09 0.65 0.09),
      mpart "tail_tip" prim_sphere "ginger_dark" (vec3 0.0 0.36 (0.0 - 0.8)) (vec3 0.11 0.11 0.11) ]

def robot_parts_fixed (s : F64) : List ModelPartSpec :=
    [ mpart "torso" prim_cube "dark" (vec3 0.0 (0.15 * s) 0.0) (vec3 (0.9 * s) (0.8 * s) (0.55 * s)),
      mpart "chest" prim_cube "stone" (vec3 0.0 (0.18 * s) (0.31 * s)) (vec3 (0.55 * s) (0.36 * s) (0.08 * s)),
      mpart "head" prim_cube "dark" (vec3 0.0 (0.76 * s) 0.0) (vec3 (0.46 * s) (0.4 * s) (0.44 * s)),
      mpart "visor" prim_cube "beacon" (vec3 0.0 (0.79 * s) (0.24 * s)) (vec3 (0.34 * s) (0.1 * s) (0.04 * s)),
      mpart "antenna" prim_cylinder "hazard" (vec3 (0.13 * s) (1.03 * s) 0.0) (vec3 (0.05 * s) (0.22 * s) (0.05 * s)),
      mpart "arm_r" prim_cube "dark" (vec3 (0.6 * s) (0.16 * s) 0.0) (vec3 (0.18 * s) (0.56 * s) (0.18 * s)),
      mpart "arm_l" prim_cube "dark" (vec3 (0.0 - 0.6 * s) (0.16 * s) 0.0) (vec3 (0.18 * s) (0.56 * s) (0.18 * s)),
      mpart "leg_r" prim_cube "dark" (vec3 (0.26 * s) (0.0 - 0.48 * s) 0.0) (vec3 (0.22 * s) (0.5 * s) (0.24 * s)),
      mpart "leg_l" prim_cube "dark" (vec3 (0.0 - 0.26 * s) (0.0 - 0.48 * s) 0.0) (vec3 (0.22 * s) (0.5 * s) (0.24 * s)),
      mpart "foot_r" prim_cube "stone" (vec3 (0.26 * s) (0.0 - 0.78 * s) (0.05 * s)) (vec3 (0.28 * s) (0.12 * s) (0.38 * s)),
      mpart "foot_l" prim_cube "stone" (vec3 (0.0 - 0.26 * s) (0.0 - 0.78 * s) (0.05 * s)) (vec3 (0.28 * s) (0.12 * s) (0.38 * s)) ]

def switch_parts : List ModelPartSpec :=
    [ mpart "pad" prim_cylinder "stone" (vec3 0.0 0.1 0.0) (vec3 1.0 0.2 1.0),
      mpart "orb" prim_sphere "beacon" (vec3 0.0 0.75 0.0) (vec3 0.45 0.45 0.45) ]

def post_parts : List ModelPartSpec :=
    [ mpart "pole" prim_cylinder "white" (vec3 1.8 1.0 0.0) (vec3 0.12 2.0 0.12),
      mpart "flag" prim_cube "flag_off" (vec3 2.15 1.75 0.0) (vec3 0.6 0.4 0.05) ]

def goal_parts : List ModelPartSpec :=
    [ mpart "pad" prim_cylinder "beacon" (vec3 0.0 0.05 0.0) (vec3 2.2 0.1 2.2),
      mpart "gem" prim_cube "gold" (vec3 0.0 2.0 0.0) (vec3 0.7 0.7 0.7) ]

def sign_parts : List ModelPartSpec :=
    [ mpart "pole" prim_cube "wood" (vec3 0.0 0.6 0.0) (vec3 0.1 1.2 0.1),
      mpart "board" prim_cube "board" (vec3 0.0 1.25 0.0) (vec3 1.1 0.7 0.08),
      mpart "mark" prim_cube "beacon" (vec3 0.0 1.95 0.0) (vec3 0.22 0.22 0.22) ]

def cannon_parts : List ModelPartSpec :=
    [ mpart "pad" prim_cylinder "stone" (vec3 0.0 0.1 0.0) (vec3 1.4 0.2 1.4),
      mpart "orb" prim_sphere "beacon" (vec3 0.0 0.9 0.0) (vec3 0.5 0.5 0.5) ]

def unit_cube_parts (mat : String) : List ModelPartSpec :=
    [ mpart "body" prim_cube mat (vec3 0.0 0.0 0.0) mb_scale1 ]

/// Every model, in file order: the tag and its parts.
pub struct ModelSpec {
    tag : String,
    parts : List ModelPartSpec
}

pub instance Copy ModelSpec {
    def copy (m : ModelSpec) : Pair ModelSpec ModelSpec := Pair.pair m m
}

pub def all_models : List ModelSpec :=
    [ { tag := "hero_xiaozhu", parts := hero_xiaozhu_parts : ModelSpec },
      { tag := "hero_xiaomao", parts := hero_xiaomao_parts : ModelSpec },
      { tag := "robot_scout", parts := robot_parts_fixed 1.0 : ModelSpec },
      { tag := "robot_brute", parts := robot_parts_fixed 1.25 : ModelSpec },
      { tag := "crate", parts := unit_cube_parts "wood" : ModelSpec },
      { tag := "spark", parts := unit_cube_parts "spark" : ModelSpec },
      { tag := "gate", parts := unit_cube_parts "stone" : ModelSpec },
      { tag := "hazard", parts := unit_cube_parts "hazard" : ModelSpec },
      { tag := "prop", parts := unit_cube_parts "wood" : ModelSpec },
      { tag := "switch", parts := switch_parts : ModelSpec },
      { tag := "post", parts := post_parts : ModelSpec },
      { tag := "goal", parts := goal_parts : ModelSpec },
      { tag := "sign", parts := sign_parts : ModelSpec },
      { tag := "cannon", parts := cannon_parts : ModelSpec } ]

/// The model tags, in file order.
#[terminating]
pub def model_tags (ms : List ModelSpec) (acc : List String) : List String :=
    match ms {
        List.empty => List.reverse acc,
        List.cons m rest => model_tags rest (List.cons m.tag acc)
    }

#[terminating]
def mb_model_nodes (b : ModelBuild) (ms : List ModelSpec) (roots : List I64) : Pair ModelBuild (List I64) :=
    match ms {
        List.empty => Pair.pair b roots,
        List.cons m rest =>
            match mb_model_node b m.tag m.parts {
                Pair.pair b1 i => mb_model_nodes b1 rest (List.cons i roots)
            }
    }

/// `models.glb`: every model as a scene root tagged by name.
pub def models_glb : List U8 :=
    match mb_model_nodes mb_empty all_models List.empty {
        Pair.pair b roots => gltf_glb b.g roots Jv.jnull
    }
