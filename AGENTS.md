# AGENTS.md

Working notes for agents and humans editing this repository. Read this before
changing a derivation; most of it exists because a specific mistake was made.
Why a non-default choice is what it is, and what changing it would break, is in
[`DECISIONS.md`](DECISIONS.md).

## What this is

One flake packaging three Cataclysm forks, each in its own directory that
contributes packages, checks, dev shells and updater apps:

| Directory | Fork | Output prefix |
|---|---|---|
| `cdda/` | Cataclysm: Dark Days Ahead (upstream), stable `0.I` + `0.J` master tracks | `cdda-*` |
| `ctlg/` | Cataclysm: The Last Generation | `ctlg-*` |
| `cbn/` | Cataclysm: Bright Nights, stable `0.13.0` + master tracks | `cbn-*` |

`flake.nix` is a thin root: inputs, `systems`, and the three imports. Pins are
flake inputs; `flake.lock` is the record. There is no default package and no
default dev shell: five game tracks across three toolchains, so the one you
want is always named.

## Source filtering, and the one rule that follows from it

Each chunk wraps its upstream input in `cleanSourceWith` and drops `docs/`,
`.git` and `.github/` so a docs-only upstream commit does not invalidate a
build. It is a deny-list rather than an allow-list on purpose: with an
allow-list a new upstream directory would go missing silently. Sites:
`cdda/default.nix:40`, `ctlg/default.nix:29`, `cbn/default.nix:45` (the filter
itself at `:48`, `:37` and `:53` respectively).

**Eval-time readers must use the raw input, not the filtered source.** A
`cleanSourceWith` result is a store path that does not exist until it is
built, so anything read *during evaluation* — `builtins.readFile`,
`builtins.fromJSON`, `import`, `lib.importJSON` — has to read from the input
directly. Build steps may use the filtered source; evaluation may not.

The live example is `cbn/default.nix:74`: the registry bundle parses a
lockfile at eval time (`./registry-mods.nix`), so it passes
`src = inputs.cataclysm-bn` while the build itself uses `gameSource …`. The
comment at `cbn/default.nix:71` states the reason. The same rule applies to
anything that reads `shortRev`, `rev`, `lastModified` or file contents while
evaluating.

## Wrapping the game runs

The game binaries are wrapped, not raw: `ctlg`'s version is read from a
CWD-relative `VERSION.txt`, so `ctlg/package.nix` writes that file into the
data dir and runs the binary from there with `wrapProgram --chdir`. Keep the
wrapper when touching `postFixup`/`postInstall`, or the banner reads
`unknown`.

## Local workflow

```sh
# evaluate (cheap; catches undefined variables and bad attrs)
nix eval .#packages.x86_64-linux --apply builtins.attrNames
nix eval .#ctlg-tiles.drvPath

# build one output
nix build .#cdda-tiles
nix build .#ctlg-tiles
nix build .#cbn-tiles

# format / lint (whole tree; same definitions the pre-commit check uses)
nix fmt
nix develop .#cdda   # or .#ctlg, .#cbn — there is no default shell

# non-flake clients
nix-build -A cdda-tiles .
nix-shell .                     # the cdda shell
nix-shell . --argstr shell cbn
```

### Checks

`nix flake check` runs everything; individual checks are cheaper:

```sh
nix build .#checks.x86_64-linux.pre-commit      # hooks only: fast
nix build .#checks.x86_64-linux.cbn-updater-tests
nix build .#checks.x86_64-linux.cdda-soundpacks-validate
```

Some checks compile a game or compose tilesets (`cdda-tilesets-validate`,
`cbn-check-mods`, `ctlg-json-check`), so a cold `nix flake check` is an hour-
scale job, not a lint pass. The full list is whatever
`nix eval .#checks.x86_64-linux --apply builtins.attrNames` prints.

## Binary cache

Packages and checks are published to the public Cachix cache
`cataclysm-nix` (declared in `flake.nix` under `nixConfig`, so
`--accept-flake-config` or an approval prompt is enough to use it).

- `.github/workflows/nix-cache.yml` is the only publisher. Its `plan` job
  classifies every package via `scripts/ci-matrix.sh` (a new output the
  planner cannot classify fails the run), then one `publish` job per bucket
  builds and pushes with `CACHIX_AUTH_TOKEN`.
- `.github/workflows/nix.yml` runs `nix flake check` *after* a successful
  publish (`workflow_run`), so it substitutes rather than rebuilds. It is
  skipped, not failed, when the publish run fails — a red publish hides a
  missing flake check.
- `.github/workflows/nightly.yml` bumps the pinned inputs at 06:00 UTC and
  pushes with `NIGHTLY_PUSH_TOKEN` (a `GITHUB_TOKEN` push would not trigger
  the publish chain).

## Pins and nightly bumps

`scripts/detect-release-bumps.sh` moves the CDDA stable and CTLG tags to the
newest tag each upstream publishes, then locks the changed inputs and asserts
the flake still evaluates; if either step fails it restores `flake.nix` and
`flake.lock` instead of committing.

It does not decide whether a tag is *good enough* to pin, and it keeps no
list of forbidden tags. There is no cheap signal for that judgement:
upstream's own CI does not track whether this repository builds (the header
of the script records the measurement, and the job counts are printed for
context with that caveat attached). This repository's publish run is the
test that matters, so a tag that fails it is handled by opening or linking an
upstream issue and naming it in the change, not by adding the tag to a
deny-list here — such a list goes stale the moment upstream fixes the tag.

## House rules that bite

- `callPackage` files: every attribute used must be a declared function
  argument. `nix eval .#<attr>.drvPath` catches this in seconds; a CI publish
  run catches it an hour later.
- No `git add -A`/`commit -a`; commit per logical change.
- Public prose carries no internal vocabulary — no tracking ids, no internal
  hostnames, no cross-repository precedent. State the reason, not the citation.
