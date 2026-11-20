# Non-flake entry point: lets a checkout be consumed with plain Nix
# (`nix-build -A cdda-tiles .`, `nix-shell .`) without the flake CLI or an
# `experimental-features = nix-command flakes` setting.
#
# flake-compat itself is taken from flake.lock, so this file carries no
# revision of its own and cannot drift from the lock the build uses.
#
# flake-compat's `defaultNix` keeps the flake's own shape, where every
# package lives under `packages.<system>`, so package names are flattened to
# the top level here: `-A cdda-tiles` rather than
# `-A packages.x86_64-linux.cdda-tiles`. The nested attributes stay
# reachable, so nothing the flake exposes is lost.
let
  lock = builtins.fromJSON (builtins.readFile ./flake.lock);
  flake-compat = lock.nodes.${lock.nodes.root.inputs.flake-compat};
  system = builtins.currentSystem;

  compat = import (fetchTarball {
    url = "https://github.com/edolstra/flake-compat/archive/${flake-compat.locked.rev}.tar.gz";
    sha256 = flake-compat.locked.narHash;
  }) { src = ./.; };
in
compat.defaultNix // (compat.defaultNix.packages.${system} or { })
