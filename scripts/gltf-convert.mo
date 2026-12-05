// `gltf-convert`: write a `.gltf` or `.glb` document as a `.glb` file.
//
//   monad script gltf-convert -- <in.gltf|in.glb> [out.glb]
//
// The work is `forge_scripts::gltf_convert`; this file declares the clap spec
// and decodes the two positionals.

use clap::spec {
    Cli.CommandSpec, Cli.command, Cli.with_args, Cli.positional, Cli.positional_optional,
    Cli.flag, Cli.flag_set, Cli.Parsed, Cli.positional_value, Cli.command_name
}
use clap::parse {Cli.run}
use forge_scripts::gltf_convert {gltf_convert_file, gltf_default_output}

def gltf_convert_spec : Cli.CommandSpec :=
    Cli.with_args
        [Cli.positional "input" "a .gltf or .glb document",
         Cli.positional_optional "output" "the .glb to write (default: input with .glb)"]
        (Cli.command "gltf-convert" "Write a .gltf or .glb document as a .glb file")

def gltf_convert_args (p : Cli.Parsed) : Result String (Pair String String) :=
    match Cli.positional_value 0i64 p {
        Option.none => Result.err "missing input file",
        Option.some i0 =>
            let input : String := i0 in
            match Cli.positional_value 1i64 p {
                Option.some o0 => Result.ok (Pair.pair input o0),
                Option.none =>
                    if String.ends_with input ".glb"
                    then Result.err "a .glb input needs an explicit output path"
                    else Result.ok (Pair.pair input (gltf_default_output input))
            }
    }

def gltf_convert_apply (a : Pair String String) : IO I64 :=
    match a {
        Pair.pair input output => gltf_convert_file input output
    }

def main (args : List String) : IO I64 :=
    Cli.run gltf_convert_spec args gltf_convert_args gltf_convert_apply
