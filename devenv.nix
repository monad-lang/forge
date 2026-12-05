{
  pkgs,
  lib,
  config,
  inputs,
  ...
}:

let
  # `monad` links Boehm GC STATICALLY on Linux
  # (`-Wl,-Bstatic -lgc -Wl,-Bdynamic`, see the toolchain's llvm/src/link.mo),
  # so the link needs `libgc.a`. The plain `pkgs.boehmgc` ships only the
  # shared library (`libgc.so`), which is why `monad test`/`monad run` died
  # with "cannot find -lgc ... have you installed the static version of the
  # gc library ?". The packaged `monad` and the project's own dev shell both
  # use this override.
  boehmgc-static = pkgs.boehmgc.override { enableStatic = true; };
in
{

  # https://devenv.sh/packages/
  packages = with pkgs; [
    shellcheck
    lld
    llvm
    # `mlir-opt`, `mlir-translate` and `mlir-runner`, for `#[kernel]` lowering
    # (`motes/forge-soft/src/kernel.mo`). `llc` comes from `llvm` above.
    llvmPackages_21.mlir
    clang
    boehmgc-static
    # The online broker verifies atproto tokens and provider signatures with
    # `jsonwebtoken`/`crypto`, which link OpenSSL (`-lcrypto`).
    openssl
    pkg-config
    # SDL3 for `motes/sdl3`'s `#[extern "c"]` binding, which `canopy_desktop`
    # presents through. The dev output supplies the `sdl3.pc` that the mote's
    # `[link] pkg-config = ["sdl3"]` reads; the shared library is put on
    # `LD_LIBRARY_PATH` by `monad script native-smoke` (and documented for a
    # direct run of the binary).
    sdl3
  ];

  # The web profile (`--target wasm32-unknown-unknown`) compiles the C
  # runtime and links with clang. The nix-WRAPPED `clang` above injects
  # hardening flags (`-fzero-call-used-regs=used-gpr`) and a glibc
  # `-dynamic-linker`, both of which the wasm target rejects; `monad`
  # honours `MONAD_WEB_CC` for exactly this (llvm/src/target.mo,
  # `TargetPlan.web_cc`). wasm-ld comes from `lld` on PATH.
  env.MONAD_WEB_CC = "${pkgs.llvmPackages.clang-unwrapped}/bin/clang";

  # The `.glb` open/convert path builds a `Buf U8` from a file
  # (`IO.read_file_buf`), and the web Studio builds one from a fetch
  # (`Buf.of_bytebuf`). The constructors are the off-by-default `init/buf`
  # feature; `std/buf` gates the `std/io.mo` readers built on them, so the
  # two move together (`init/mote.toml`, `std/mote.toml`). The active
  # nightly (74d9b3cf) codegens them; its pure `_own` surface is ungated.
  # The gltf and Studio builds below exercise that path. The pure
  # forge-gltf library compiles without it.
  env.MONAD_FEATURES = "init/buf,std/buf";

  # https://devenv.sh/basics/
  enterShell = "";

  # https://devenv.sh/tests/
  # NB: Do not use for CI tests. this is run every time devenv is loaded
  enterTest = "";

  # https://devenv.sh/git-hooks/
  git-hooks.hooks = {
  };

  # See full reference at https://devenv.sh/reference/options/
}
