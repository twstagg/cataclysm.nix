{
  description = ''
    cataclysm.nix: Nix packaging for the Cataclysm family of game
    forks. Each fork gets its own self-contained directory under this
    flake, contributing its own packages, checks, and pin tooling to a
    shared nixpkgs/flake-parts base.
  '';

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    flake-parts.url = "github:hercules-ci/flake-parts";
    # flake-parts carries its own nixpkgs-lib input (nix-community's
    # nixpkgs.lib, a separate source). Point it at our nixpkgs so the
    # flake pulls exactly one nix tree: lib comes from the same revision
    # the packages are built against.
    flake-parts.inputs.nixpkgs-lib.follows = "nixpkgs";

    # Git hooks + the pre-commit check. Pinned by flake.lock like every
    # other input; its own nixpkgs follows ours so the hook tools are
    # built from the same revision as the games.
    git-hooks-nix = {
      url = "github:cachix/git-hooks.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Non-flake entry points (./default.nix, ./shell.nix). `flake = false`
    # because only its source is imported, and it brings no inputs of its
    # own into the lock.
    flake-compat = {
      url = "github:edolstra/flake-compat";
      flake = false;
    };

    # Fork sources, one input per game (or game track). Each fork
    # directory consumes its own input and owns how it gets bumped:
    #
    #   cdda/  CleverRaven/Cataclysm-DDA, the upstream they all fork
    #          from. Two tracks:
    #
    #            cataclysm-dda         stable, pinned to the 0.I-1
    #                                   release tag (immutable, so nix
    #                                   flake update leaves it alone;
    #                                   bump by editing the ref)
    #            cataclysm-dda-master  0.J development, follows the
    #                                   master branch, so nix flake
    #                                   update moves it like any other
    #                                   input
    #
    #   ctlg/   Cataclysm-TLG/Cataclysm-TLG, an independent fork with
    #          its own release cadence, pinned to a dated tag for the
    #          same reason.
    #
    #   cbn/   cataclysmbn/Cataclysm-BN, a third fork with the same
    #          no-AI policy. Two tracks for the same reason as CDDA's:
    #
    #            cataclysm-bn         stable, pinned to the v0.13.0
    #                                 release tag
    #            cataclysm-bn-master  development, follows the master
    #                                 branch, so nix flake update moves
    #                                 it
    cataclysm-dda = {
      url = "github:CleverRaven/Cataclysm-DDA/0.I-1";
      flake = false;
    };
    cataclysm-dda-master = {
      url = "github:CleverRaven/Cataclysm-DDA";
      flake = false;
    };
    cataclysm-tlg = {
      url = "github:Cataclysm-TLG/Cataclysm-TLG/cataclysm-tlg-1.0-2026-11-22-1125";
      flake = false;
    };
    cataclysm-bn = {
      url = "github:cataclysmbn/Cataclysm-BN/v0.13.0";
      flake = false;
    };
    cataclysm-bn-master = {
      url = "github:cataclysmbn/Cataclysm-BN";
      flake = false;
    };

    # Content inputs: moved out of inline pins so `nix flake update`
    # bumps them and the probe-hash updaters retire. Tilesets is a full
    # clone (sparse checkout dropped for simplicity); soundpacks carry
    # their music submodules.
    cdda-tilesets = {
      url = "github:I-am-Erk/CDDA-Tilesets";
      flake = false;
    };
    cdda-cuteclysm = {
      url = "github:pixel-32/CDDA-tileset";
      flake = false;
    };
    cdda-soundpacks = {
      url = "git+https://github.com/Fris0uman/CDDA-Soundpacks?submodules=1";
      flake = false;
    };
    ctlg-soundpacks = {
      url = "git+https://github.com/Cataclysm-TLG/CTLG-Soundpacks?submodules=1";
      flake = false;
    };
  };

  # Public binary cache for the flake packages and checks. Nix applies this
  # config only after `--accept-flake-config` or an explicit approval
  # prompt; CI accepts it in its nix setup. Without it everything still
  # works, just from source.
  nixConfig = {
    extra-substituters = [ "https://cataclysm-nix.cachix.org" ];
    extra-trusted-public-keys = [
      "cataclysm-nix.cachix.org-1:EjFgb8mu1y0xM6pgPQyZEnL/PfkEZ2D0uhYUg9qHaI0="
    ];
  };

  outputs =
    inputs@{ flake-parts, nixpkgs, ... }:
    let
      inherit (nixpkgs) lib;

      # Shared lock helpers: read a fork's requested ref out of
      # flake.lock so no chunk hardcodes a version banner. Passed to
      # every chunk via specialArgs. A tag pin yields its tag (minus a
      # leading 'v'); a branch pin yields null and the chunk keeps a
      # label.
      lock = builtins.fromJSON (builtins.readFile ./flake.lock);
      nodeOf = name: lock.nodes.${lock.nodes.root.inputs.${name}};
      refOf = name: (nodeOf name).original.ref or null;
      bannerPrefix =
        name: fallback:
        let
          r = refOf name;
        in
        if r == null then fallback else lib.removePrefix "v" r;
      lockHelpers = {
        inherit
          lock
          nodeOf
          refOf
          bannerPrefix
          ;
      };
    in
    flake-parts.lib.mkFlake
      {
        inherit inputs;
        specialArgs = { inherit lockHelpers; };
      }
      {
        # One directory per game fork. Each default.nix contributes its
        # packages (no name collisions by convention), checks, dev
        # shells, and updater apps.
        imports = [
          ./cdda
          ./ctlg
          ./cbn
          # git-hooks.nix contributes `perSystem.pre-commit` and turns
          # the resulting run into `checks.pre-commit`.
          inputs.git-hooks-nix.flakeModule
        ];

        systems = [
          "x86_64-linux"
          "aarch64-linux"
        ];

        perSystem =
          { pkgs, ... }:
          {
            # `nix fmt` formats the whole repository: nixfmt-tree walks
            # the tree (treefmt with a nixfmt formatter) instead of
            # needing an explicit file list. The pre-commit hook below
            # uses the same pinned nixfmt, so `nix fmt` output and what
            # the hook enforces cannot drift apart.
            formatter = pkgs.nixfmt-tree;

            # The chunks splice `config.pre-commit.shellHook` into their
            # dev shells, so a plain `nix develop .#cdda` (or .#ctlg or
            # .#cbn) writes .pre-commit-config.yaml into the work tree as
            # an indirect GC root and installs .git/hooks/pre-commit.
            # Entering a shell is therefore the only install step a fresh
            # clone needs; without it the hooks below are configured but
            # never run. addGcRoot stays at its default (true) for the
            # same reason: a plain symlink leaves the hook binaries
            # collectable, and a collected hook fails every commit. Both
            # paths are why .gitignore lists .pre-commit-config.yaml.
            pre-commit.settings.hooks = {
              nixfmt.enable = true;
              statix.enable = true;
              deadnix.enable = true;
              # check-json/check-yaml default to pkgs.pre-commit-hooks,
              # which current nixpkgs only exposes as a python package;
              # point both at it explicitly rather than forcing the
              # placeholder that git-hooks.nix installs for a missing
              # attribute.
              check-json = {
                enable = true;
                package = pkgs.python3Packages.pre-commit-hooks;
              };
              check-yaml = {
                enable = true;
                package = pkgs.python3Packages.pre-commit-hooks;
              };
            };
          };
      };
}
