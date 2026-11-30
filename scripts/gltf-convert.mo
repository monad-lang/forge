// `gltf-convert`: write a `.gltf` or `.glb` document as a `.glb` file.
//
//   monad script gltf-convert -- <in.gltf|in.glb> [out.glb]
//
// The work is `forge_scripts::gltf_convert`; this file is the argv entry.

use forge_scripts::gltf_convert {gltf_convert_run}

def main (args : List String) : IO I64 := gltf_convert_run args
