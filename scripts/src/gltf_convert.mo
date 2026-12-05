// `gltf-convert`: turn a `.gltf` (or `.glb`) document into a `.glb` file.
//
//   monad script gltf-convert -- games/mo-venture/web/levels/1.gltf /tmp/1.glb
//   monad script gltf-convert -- scene.gltf          # writes scene.glb
//
// The conversion is `forge-gltf`'s document bridge: parse the input (the GLB
// magic selects the container, anything else is UTF-8 JSON), then re-emit the
// single buffer as the BIN chunk. A `.glb` input needs an explicit output so
// the tool never overwrites the file it just read.
//
// `IO.read_file_buf` is the `std/buf` reader over `init/buf`'s `Buf`
// natives, so the script's own build needs the devshell's
// `MONAD_FEATURES=init/buf,std/buf`.

use std::path {Path}
use init::shared {Shared}
use forge_gltf::gltf {gltf_read_buf, gltf_doc_to_glb}
use forge_scripts::repo {say, fail_as}

// ── Arguments ────────────────────────────────────────────────────────

/// The output a one-argument invocation writes: `x.gltf` becomes `x.glb`, and
/// anything else gets `.glb` appended.
pub def gltf_default_output (input : String) : String :=
    if String.ends_with input ".gltf"
    then String.concat (String.slice input 0i64 (I64.sub (String.length input) 5i64)) ".glb"
    else String.concat input ".glb"

// ── The conversion ────────────────────────────────────────────────────

pub def gltf_convert_file (input : String) (output : String) : IO I64 := do {
    let read <- IO.read_file_buf (Path.unsafe input);
    match read {
        Result.err e =>
            fail_as "gltf-convert"
                (String.concat "cannot read " (String.concat input
                    (String.concat ": " e.message))) 1i64,
        Result.ok b =>
            let parsed : Result String (List U8) :=
                match (gltf_read_buf (Shared.of b)) {
                    Result.err why => Result.err why,
                    Result.ok g =>
                        match (gltf_doc_to_glb g) {
                            Result.err why => Result.err why,
                            Result.ok bytes => Result.ok bytes
                        }
                } in
            match parsed {
                Result.err why => fail_as "gltf-convert" why 1i64,
                Result.ok bytes => do {
                    let wrote <- IO.write_file_bytes (Path.unsafe output) bytes;
                    match wrote {
                        Result.err e =>
                            fail_as "gltf-convert"
                                (String.concat "cannot write " (String.concat output
                                    (String.concat ": " e.message))) 1i64,
                        Result.ok _ => do {
                            let _ <- say (String.concat "gltf-convert: wrote " output);
                            IO.pure 0i64
                        }
                    }
                }
            }
    }
}

// ── Tests ─────────────────────────────────────────────────────────────

#[test]
def test_gltf_default_output_replaces_gltf : Bool :=
    gltf_default_output "levels/1.gltf" == "levels/1.glb"

#[test]
def test_gltf_default_output_appends_glb : Bool :=
    gltf_default_output "scene" == "scene.glb"
