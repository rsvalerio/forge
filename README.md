# forge

Shared CI, release and lint machinery for `ops`, `oxydraw`, `event0` and `my-cloud`.

A software forge is the build-and-release layer, which is what this is: reusable workflows,
composite actions, the tool pins they install and community templates, in one place
instead of copy-pasted into every repository.

## Why

The copies had already drifted, and the drift was never intentional configuration — it was
fixes that landed in one repo and silently did not land in the other:

- **oxydraw's `bump.yml` omitted `repositories:`** on the App-token mint, so it minted
  tokens scoped to *every repository in the App installation*. The least-privilege fix
  (SEC-18 / TASK-1654) existed in ops only.
- **ops lacked the App-bot attribution** oxydraw had, and still committed as
  `github-actions[bot]`; its Homebrew job still committed as `"axo bot"`.
- **ops's `docs/verified-bump/README.md` described oxydraw's state**, not its own — and its
  central recommendation was wrong anyway (see [docs/verified-bump.md](docs/verified-bump.md)).
- **`event0` has no `.github` directory at all**: a 26-crate workspace with encryption and
  key-custody crates and zero automated verification.

Consolidating is not cleanup. It is the fix for a class of bug that has already bitten
three times.

## Layout

```
actions/                      # composite actions — step-level, run inside the caller's job
  signed-commit/              #   GitHub-signed commits via GraphQL createCommitOnBranch
  mint-app-token/             #   App tokens with mandatory least-privilege scoping
  app-bot-identity/           #   resolve ${APP_SLUG}[bot] and configure git
  apt-pool-push/              #   commit .debs to the apt pool in one commit, with retention
  deb-from-dist/              #   cargo-dist linux-gnu tarballs, or a local binary, into per-arch .debs
  deb-service-smoke/          #   install, start, reload, upgrade and purge a service .deb
  image-smoke/                #   build a Dockerfile, run the image and require it healthy
  move-major-tag/             #   repoint the moving major tag (v1), never across a major
  cog-bump/                   #   bump.yml's `cog bump --auto`: nothing to release vs a failure
  ops-bump/                   #   bump.yml's `ops bump`, for a repository without cog.toml
  bump-engine/                #   which of the two bump.yml runs, and what it installs
  lint-commits/               #   commits.yml's messages: the event's range, and the title
  secret-scan/                #   commits.yml's gitleaks run, which fails when it scans nothing
  setup-ops/                  #   install a pinned, sha256-verified ops release
  setup-tools/                #   install tools at mise.toml's pins: the one install method
  private-git-deps/           #   read-only App token for private git dependencies (cargo)
.github/workflows/            # reusable workflows — job-level, own runner
  rust-ci.yml                 #   Rust CI: `ops verify` and `ops qa`, as run locally
  commits.yml                 #   secret scan, commit messages and the pull request's title
  bump.yml                    #   version bump (cocogitto or `ops bump`), signed commit + tag
  publish-homebrew.yml
  publish-deb.yml             #   build a .deb with the consumer's command, then apt-pool-push
  publish-deb-dist.yml        #   dist custom publish job: deb-from-dist, then apt-pool-push
  publish-ghcr.yml            #   dist custom publish job: multi-arch image on ghcr.io
  publish-crates.yml          #   real publish is a per-crate opt-in (PLAN.md §5)
  test-self.yml               #   forge's own CI
  test-commits.yml            #   commits.yml on forge's own commits and pull request titles
ci/lint.sh                    # static checks that `ops verify` runs
ci/release-gate.sh            # the runs release.yml wants on the commit it tags
ci/fixtures/rust-ci/ops/      # the crate test-self runs rust-ci.yml against
ci/fixtures/rust-ci/private-* # crates with a private git dependency (private-git-deps)
ci/fixtures/setup-tools/      # the caller's mise.toml test-self runs `pins: repo` against
ci/fixtures/deb-service-smoke/ # the service package test-self runs deb-service-smoke against
ci/fixtures/image-smoke/      # the image test-self runs image-smoke against
ci/fixtures/publish-ghcr/     # the Dockerfiles test-self builds through publish-ghcr.yml (dry run)
ci/fixtures/deb-from-dist/    # the unit, conffiles, fragments and spec of deb-from-dist's service-mode tests
templates/                    # SECURITY, CONTRIBUTING, CODE_OF_CONDUCT, issue + PR templates
docs/                         # foundation.md: the gate contract and shared Rust config (from ops)
mise.toml                     # every tool version: forge's workflows, and the local gates
plans/                        # design docs
```

forge has the two gates of the [foundation
contract](docs/foundation.md#the-gate-contract): `ops verify` (every lint) and `ops qa`
(the local shell tests). Run both before you push; test-self runs each as its own check
under the same name, so their check lists live only in `.ops.toml`. The tools they need,
ops included, are pinned in `mise.toml` (`mise install`), and so is every other tool a
forge workflow installs: `actions/setup-tools` is how they install anything, and it reads
only that file (ops through `actions/setup-ops`, at the `ops` pin). So test-self lints
with the same actionlint, shellcheck and ops you run locally, and `bump` runs the
ops, or the cocogitto and cargo-edit, of the forge ref it is called at, unless its caller passes
`tool-pins: repo` for the versions in its own `mise.toml`. `rust-ci`
is the exception: it installs from the caller's own `mise.toml`, and its fixtures' `mise.toml` files
(`ci/fixtures/rust-ci/*/`) keep forge's pins.

Those pins move by hand: Dependabot bumps `jdx/mise-action`'s SHA but reads neither
`mise.toml` nor the mise binary version `actions/setup-tools` and `rust-ci.yml` pass the
action (`version:`). Bump them together, in one PR, whenever a Dependabot PR moves
`jdx/mise-action` and at least once a month otherwise: `mise latest <tool>` for each tool
in `mise.toml` and the rust-ci fixtures' (the newest [ops release](https://github.com/rsvalerio/ops/releases) for
`ops`), and the newest [jdx/mise release](https://github.com/jdx/mise/releases) for
`version:`. Then `mise install`, `ops verify` and `ops qa` before pushing, so a new actionlint or
shellcheck check lands together with its fixes.

Composite actions and reusable workflows are not interchangeable: an action is a *step*
inside the caller's job; a reusable workflow is a whole *job* with its own runner.

## Using it

See **[docs/consuming.md](docs/consuming.md)** for a wrapper per capability, and
**[docs/versioning.md](docs/versioning.md)** for the pinning rules.

The short version — pin a tag, never `main`:

```yaml
jobs:
  rust:
    uses: rsvalerio/forge/.github/workflows/rust-ci.yml@v1
```

## Design rules

1. **Every publishing workflow takes `dry-run` and a target override.** A hardcoded
   `rsvalerio/homebrew-tap` or `rsvalerio/apt` makes the capability untestable without
   polluting production. This is the cheapest design mistake to avoid and the most likely
   one to make.
2. **`publish-crates` never really publishes from a fixture.** crates.io publication is
   irreversible, so it carries two independent interlocks and defaults to `--dry-run`.
3. **Prefer explicit `secrets:` blocks over `secrets: inherit`**, which passes everything
   the caller holds.
4. **Migrate fixes *as* you extract.** Extracting either repo's copy verbatim would freeze
   that repo's regression into the shared version.
5. **Reusable workflow nesting is capped at 4 levels.** The wrapper-calls-shared pattern
   uses 2. Do not stack further.
6. **Third-party actions are pinned to a full commit SHA, with the version in a comment**
   (`uses: actions/checkout@<40-hex sha> # v6.1.0`). These workflows hold the App private
   key and publish releases, and every consumer inherits them, so a moved tag would run
   unreviewed code with those credentials everywhere at once. Local `./` refs and forge's
   own refs are exempt (the latter follow [docs/versioning.md](docs/versioning.md)).
   `ops lint-actions` enforces this in test-self and `ops verify`. Dependabot
   (`.github/dependabot.yml`) proposes bumps weekly, for workflows and every composite
   action, moving the SHA and its version comment together: minor and patch bumps as one
   grouped PR, and each major version as its own PR, because a major can change what every
   consumer runs and needs its own review. A hand bump resolves the new tag's commit.
   forge's pins do not have to match ops's SHA for the same action. Each repo's Dependabot
   moves its own pins on its own schedule, so a rule to match would be broken by every bump
   in either repo and enforced by nothing. Once ops's CI runs on forge's workflows, most of
   the pins ops relies on are forge's anyway.

## Status

Everything in [plans/PLAN.md](plans/PLAN.md) that lives *inside this repository* is
implemented: the composite actions, the six reusable workflows, `test-self.yml`,
the templates and the docs. The shared Rust configs moved to ops's foundation templates
([docs/foundation.md](docs/foundation.md)).

`v1` is published (currently at `v0.4.0`), and these repos call forge today:

| Workflow | Callers |
|---|---|
| `bump.yml` | `ops@v1`, `dbsec@v1`, `forge-testbed@main` |
| `rust-ci.yml` | `dbsec@v1`, `ops@v1`, `forge-testbed@main` |
| `publish-crates.yml` | `dbsec@v1` (real publish behind a manual opt-in), `forge-testbed@main` |
| `publish-deb-dist.yml` | `ops@v1` |
| `publish-deb.yml`, `publish-homebrew.yml` | `forge-testbed@main` only |
| `commits.yml` | none yet (`test-commits.yml`, on forge's own commits) |
| `publish-ghcr.yml` | none yet (test-self dry run; extracted from valycheck's local copy) |

Deliberately not done yet:

| | |
|---|---|
| `terraform/github/forge.tf` in `my-cloud` | Repo, ruleset and App credentials are still manual. |
| Consumer adoption (`oxydraw`, `event0`) | Neither calls these workflows yet. |
| crates.io prerequisites | Explicitly out of scope (PLAN.md §5) — irreversible, so it waits for a deliberate per-crate decision. |
