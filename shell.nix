# Dev shell for non-flake clients: `nix-shell .`.
#
# The flake exposes one shell per game and deliberately no default (see the
# "Dev shells" section of README.md), so a non-flake entry point has to name
# one. It defaults to cdda, the project the other forks derive from, and can
# be pointed at any other:
#
#   nix-shell .                    # cdda
#   nix-shell . --argstr shell cbn
{
  shell ? "cdda",
}:
let
  flake = import ./default.nix;
  system = builtins.currentSystem;
in
flake.outputs.devShells.${system}.${shell}
