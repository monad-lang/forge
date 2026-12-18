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

  # The runtime search path for a native Forge binary, in loader order.
  #
  # `pkgs.sdl3`'s closure links SDL3 against `libjack2` and pipewire 1.6.9 and
  # records them on its DT_RUNPATH, which is enough on a clean host. It is not
  # enough here: a NixOS desktop with pipewire's JACK front end enabled exports
  # its own shim on `LD_LIBRARY_PATH` (`/etc/set-environment`), and
  # `LD_LIBRARY_PATH` outranks DT_RUNPATH -- so `libjack.so.0` became a
  # pipewire 1.6.12 shim needing `pw_thread_loop_set_thread_utils` while SDL3
  # still pulled the 1.6.9 `libpipewire-0.3.so.0` from its RUNPATH. The binary
  # then aborted at startup with a `symbol lookup error` in `libjack.so.0`,
  # and the same mismatch made `ld.bfd` fail the link.
  #
  # Prepending SDL3's libdir and the `libjack2` from this devshell's nixpkgs
  # pins the pair together: they come from the same closure as the `sdl3.pc`
  # the mote's `[link] pkg-config = ["sdl3"]` reads, so the link and the run
  # agree. Prepending (not replacing) keeps the ambient path, so a desktop's
  # `/etc/sane-libs` stays reachable. README.md and AGENTS.md document the
  # diagnosis (`ldd` shows which `libjack.so.0` won).
  sdl_runtime_libdirs = lib.makeLibraryPath [ pkgs.sdl3 pkgs.libjack2 ];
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
    # `[link] pkg-config = ["sdl3"]` reads; its libdir (and the `libjack2` of
    # the same closure, see `sdl_runtime_libdirs` above) is put on
    # `LD_LIBRARY_PATH` by `enterShell` below.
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

  # `env` here is a plain attrset (this devenv has no `prepend` form), so the
  # native runtime path is composed in `enterShell`, which runs *after* devenv
  # has exported its own `LD_LIBRARY_PATH` and the shell's inherited one. SDL3
  # and its `libjack2` go in front; the ambient entries (a desktop's
  # `/etc/sane-libs` and its pipewire JACK shim) stay behind. See
  # `sdl_runtime_libdirs` for the mismatch this pins down, and note it is
  # applied on every entry, so a shell started from this host's
  # `/etc/set-environment` cannot put the shim back in front.
  enterShell = ''
    case ":$LD_LIBRARY_PATH:" in
      *":${sdl_runtime_libdirs}:"*) ;;
      *) export LD_LIBRARY_PATH="${sdl_runtime_libdirs}''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" ;;
    esac
  '';

  # https://devenv.sh/tests/
  # NB: Do not use for CI tests. this is run every time devenv is loaded
  enterTest = "";

  # https://devenv.sh/git-hooks/
  git-hooks.hooks = {
  };

  # See full reference at https://devenv.sh/reference/options/
}
