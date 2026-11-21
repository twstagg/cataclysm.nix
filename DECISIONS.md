# Decision register

The non-default choices in this repository: why each one is what it is, and
what a change would break. Ordinary conventions (nixfmt, flake-parts, one
directory per fork) are not listed — an entry is here because the obvious
alternative looks fine and fails quietly, or because someone already tried
the other way.

Each entry names the reason and the failure mode, because the choice itself is
already visible in the code. Add an entry when a choice survives a mistake or a
near miss; a comment next to the code can say *what* it does, this file says
*why*.

## The packaged fileset is a deny-list, not an allow-list

Each chunk wraps its upstream input in `cleanSourceWith` dropping `docs/`,
`.git` and `.github/`.

**Reason.** Derivations are keyed by source content, so with those directories
gone a docs-only upstream commit leaves the packaged path untouched and
nothing rebuilds. An allow-list ("keep only what the build reads") saves the
same rebuilds, but a directory upstream adds later would then be silently
absent from the build.

**Changing it breaks.** Switching to an allow-list reintroduces that silent
missing-directory failure — it surfaces as a missing game asset at runtime,
not as a failed build. Adding an entry to the drop list changes what every
package in that chunk installs.

## Anything read during evaluation uses the raw flake input

`cbn/default.nix` passes `inputs.cataclysm-bn` to the registry bundle while the
build itself uses the filtered `gameSource`.

**Reason.** A `cleanSourceWith` result is a store path that does not exist
until a derivation realises it, so `builtins.readFile`, `import`,
`lib.importJSON` and `builtins.fromJSON` cannot run on it during evaluation.

**Changing it breaks.** Pointing an eval-time read at the filtered source stops
the flake evaluating at all: no `drvPath`, no build, and the error names a
store path rather than the mistake.

## TLG is wrapped with `--chdir` into its data directory

`ctlg/package.nix` writes `VERSION.txt` in `postInstall` and runs the binary
through `wrapProgram --chdir`.

**Reason.** TLG reads `VERSION.txt` relative to the working directory and falls
back to the literal `unknown` when it is missing; `make install` neither writes
that file nor keeps `bin/` beside the data directory.

**Changing it breaks.** Drop either half and the game still runs, but every
build reports itself as `unknown`, which is what a player pastes into a bug
report. There is no failing build to notice it.

## Every output is named; there is no default package

**Reason.** The checkout holds three games across five tracks, so an
unnamed `nix build` would have to pick one of them arbitrarily. Naming also
keeps the cache planner's invariant meaningful: `scripts/ci-matrix.sh` exits
non-zero on any package attribute it cannot classify, so a `default` alias
would be an unclassified package that fails the publish plan until it is
listed on purpose.

**Changing it breaks.** Adding `packages.default` fails the publish plan.
Teaching the planner about it means a bare `nix build` in a checkout now builds
one fork silently instead of asking which one was meant.

## One dev shell per game, and no default shell

**Reason.** The toolchains differ rather than overlap: CDDA's shell carries
SDL2 and SDL3 plus vips, BN needs cmake, ninja, sqlite and shadercross, TLG is
a plain Makefile build. A single shell would have to be their union.

**Changing it breaks.** A union shell lets a local build satisfy a dependency
its derivation does not have — cmake and shadercross in a CDDA tree, SDL2 in a
BN tree — so a local build stops reproducing what CI compiles. `shell.nix`
covers non-flake clients by naming `cdda` explicitly and taking
`--argstr shell`.

## Upstream release CI state is reported, never used to gate a pin

`scripts/detect-release-bumps.sh` prints upstream job counts for context and
pins the newest tag regardless.

**Reason.** Upstream's CI does not track whether *this* repository builds, so
its state cannot answer the question a gate would ask. Measured against the
tags this repository has built, the greener tag was the one that broke the
build here and the redder one was the fix: the job counts ordered them
backwards.

**Changing it breaks.** A gate on those counts blocks good bumps and admits bad
ones. A hand-maintained list of forbidden tags goes stale the moment upstream
fixes the tag. The test that decides is this repository's publish run, and a
failure is handled by naming the upstream issue in the change.

## Flake checks run after the publish, not inside the publish jobs

`.github/workflows/nix.yml` runs `nix flake check` on `workflow_run` after a
successful publish; the publish workflow itself only builds and pushes.

**Reason.** The publish jobs are per-bucket windows sized for game compiles,
while the hook check is whole-tree and identical for every bucket. Running it
after the publish lets it substitute from the cache instead of rebuilding.

**Changing it breaks.** Moving the check into the publish workflow pays for it
once per bucket and couples a formatting failure to a cache push. Reviving the
`push: main` trigger puts back the cold serial rebuild of every closure that
the post-publish ordering exists to avoid.

## The dev shells install the git hooks, and the generated config is a GC root

Each game's `shellHook` ends with `config.pre-commit.shellHook`, and
`git-hooks.nix`'s `addGcRoot` stays at its default.

**Reason.** Configured hooks install nothing by themselves: without the
shellHook a fresh clone entered a shell, got no `.git/hooks/pre-commit`, and
committed unformatted Nix with no check running. The install writes
`.pre-commit-config.yaml` at the work-tree root as an *indirect* GC root, which
is what keeps the hook binaries and their config out of `nix-collect-garbage`.

**Changing it breaks.** Dropping the line from a shell restores silent
unformatted commits. Setting `addGcRoot = false` leaves a plain symlink into
the store, so the first GC turns "the hook rejects the commit" into "the hook
cannot run at all".

## `check-json` and `check-yaml` name their package

Both hooks set `package = pkgs.python3Packages.pre-commit-hooks`.

**Reason.** The pinned nixpkgs exposes those scripts only under
`python3Packages`, so git-hooks.nix's default top-level lookup yields a
placeholder whose `outPath` throws.

**Changing it breaks.** Remove the explicit package and the flake stops
evaluating: each hook's `entry` interpolates git-hooks.nix's placeholder,
whose `outPath` throws that the package is not available in this nixpkgs
revision. The failure is loud but blames nixpkgs rather than the hook.

## flake-parts' `nixpkgs-lib` follows this flake's `nixpkgs`

**Reason.** flake-parts carries its own `nixpkgs-lib` input by default. Without
the `follows`, the flake evaluates against two nix trees: flake-parts' modules
run on one `lib` while `pkgs` comes from the other.

**Changing it breaks.** The two bump independently on `nix flake update`, so
the module machinery and the package set can disagree at evaluation time —
before anything is built, and in an error that names neither input.
