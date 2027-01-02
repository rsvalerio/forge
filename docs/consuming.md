# Consuming forge

Every consumer follows the same shape: a **thin wrapper** in the consuming repo that calls
a reusable workflow here. The wrapper owns the trigger and the repo-specific inputs;
everything else lives in forge.

Pin a **tag**, never `main` — see [versioning.md](versioning.md) for why.

---

## rust-ci

`rust-ci` runs exactly what a developer runs before pushing: the two gates of the
[contract](foundation.md#the-gate-contract), through [ops](https://github.com/rsvalerio/ops).
`.github/workflows/ci.yml` in the consumer:

```yaml
name: CI
on:
  push:
    branches: [main]
  pull_request:
    branches: [main]

jobs:
  rust:
    uses: rsvalerio/forge/.github/workflows/rust-ci.yml@v1
```

| Check | Runs | By default |
|---|---|---|
| `verify` | `ops verify` | fmt-check, whitespace and end-of-file checks, clippy, build, JSON/YAML parse checks, doc |
| `qa` | `ops qa` | `ops deps` (cargo-deny, cargo-machete, and an upgrade survey that reports but never fails), the tests, the doctests, `ops sec` (Trivy) |
| `msrv` | `ops msrv --install` (below) | only with `run-msrv: true` |

Each check is named under the caller's job, e.g. `rust / verify` and `rust / qa`; those
two are what a branch ruleset should require.

What each gate covers is the ops Rust stack's default unless your `.ops.toml` overrides
it, so tune CI there — for example `[extend.clippy] args = [...]`, `[extend.qa]` to add a
step, or a `test` of your own — not through this workflow. A change there reaches your
pre-push hook and CI at once. Pin ops 0.77.0 or later: from that release `ops verify` is
check-only, while an older ops's `verify` rewrites files and so would pass on the runner.
For the same reason a repo that overrides or extends `verify` must keep it check-only.
The other inputs are `working-directory`, `runs-on` and `env-json` (extra environment for
the `qa` job).

The tools come from **your** `mise.toml`: every job runs `jdx/mise-action`, which
installs what it pins (cached), the same `mise install` your developers run. It needs ops
and every tool your gates call; pinning `rust` too makes CI use your toolchain instead
of the runner's stable one. For the default gates:

```toml
[tool_alias]
ops = "github:rsvalerio/ops"
cargo-machete = "github:bnjbvr/cargo-machete"
cargo-edit = "cargo:cargo-edit"

[tools]
rust = { version = "1.98.0", components = "rustfmt,clippy" }
ops = "0.77.0"
cargo-deny = "0.20.2"           # ops deps
cargo-machete = "0.9.2"         # ops deps
cargo-edit = "0.13.13"          # ops deps (upgrade survey); compiles, then cached
trivy = "0.70.0"                # ops sec
```

Add cargo-nextest (`[tool_alias] cargo-nextest = "github:nextest-rs/nextest"`) if your
`.ops.toml` runs `ops next`. [foundation.md](foundation.md#pipeline-tools) keeps these
versions current. mise reads `mise.toml` from `working-directory` and every directory
above it, so a root `mise.toml` serves a workspace in `backend/`.

What the default gates hold a repo to:

- **`--all-targets`**: clippy and build also cover tests, benches and examples, so lints
  in test code fail the gate.
- **`cargo doc`**: broken intra-doc links fail when the workspace denies them.
- **`--locked`**, if you want it: set `[cargo] locked = true` in `.ops.toml`, and every
  cargo command, local and CI, builds against the committed `Cargo.lock`. rust-ci sets
  nothing a local run does not, so it is never on in CI alone.

`target/` is cached with `Swatinem/rust-cache`. rust-ci loads nothing from forge unless
you list private git dependencies (below), so for most callers the `uses:` ref is the
whole pin; with them, `forge-ref` picks the ref `actions/private-git-deps` is loaded from.

### Moving off the cargo engine

Before forge v0.7.0, rust-ci defaulted to `engine: cargo`: six jobs of raw cargo commands
(`Format`, `Check`, `Lint`, `Build`, `Test`, `Deps`) tuned through `cargo-flags`,
`clippy-args` and `test-args`. That engine, those three inputs and `engine` itself are
gone (see [versioning.md](versioning.md#rust-ci-runs-on-ops-only)). A caller that still
passes any of them fails with an unknown-input error. The same release moved the tools
to your own `mise.toml`, removed `toolchain`, `use-sccache` and `forge-ref`, and
collapsed the gates into two jobs, `verify` and `qa`, removing `run-tests`, `run-deny`
and `run-sec`. So:

- Drop `engine`, `cargo-flags`, `clippy-args`, `test-args`, `toolchain`, `use-sccache`,
  `forge-ref`, `run-tests`, `run-deny` and `run-sec` from the `with:` block. Move what
  the flags carried into `.ops.toml`, and shape `qa` there instead of switching legs off.
- Add a `mise.toml` pinning the tools (above). The toolchain moves from `toolchain:` or
  `rust-toolchain.toml` to its `rust` entry.
- Update a branch ruleset to require `<job> / verify` and `<job> / qa`.
- Expect the first run to surface what the stricter gates catch (the list above), and fix
  it in the repository.

oxydraw's `frontend` job stays in its own `ci.yml` as a second job alongside the `uses:`
call — it is Bun/SPA-specific with one consumer.

### MSRV

`run-msrv: true` adds an `msrv` job running `ops msrv --install`: it
reads `rust-version` from `Cargo.toml` (`[workspace.package]`, else `[package]`), fails
unless `clippy.toml`'s `msrv` equals it, installs exactly that toolchain and runs
`cargo check --workspace --all-features --all-targets` on it. It catches what clippy's
`incompatible_msrv` cannot, such as language features newer than the floor. Off by
default, because a repo without both keys would fail it.

### Skipping the gates

`run-gates: false` skips every job, each under its own name, so a ruleset that requires
`rust / verify` and `rust / qa` still lets the pull request merge. Use it for changes that hold
no code. With required checks, neither `paths-ignore` on `pull_request` nor an `if:` on the
calling job works: the checks never appear, and the merge waits for them forever.

```yaml
name: CI # the name `bump`'s `workflow_run` listens for

on:
  push:
    branches: [main]
    paths-ignore: ["**.md"]
  pull_request:
    branches: [main]

jobs:
  changes:
    runs-on: ubuntu-latest
    outputs:
      code: ${{ steps.diff.outputs.code }}
    steps:
      - uses: actions/checkout@v7
        with:
          fetch-depth: 2 # the merge commit and its first parent, the base
          persist-credentials: false
      - id: diff
        # A push can hold several commits, and this reads only the last.
        if: github.event_name == 'pull_request'
        run: |
          if git diff --quiet HEAD^1 HEAD -- ':(exclude)*.md'; then
            echo "code=false" >>"$GITHUB_OUTPUT"
          fi

  rust:
    needs: changes
    if: ${{ !cancelled() }}
    uses: rsvalerio/forge/.github/workflows/rust-ci.yml@v1
    with:
      run-gates: ${{ needs.changes.outputs.code != 'false' }}

  # What `ops verify` would have checked in the Markdown.
  markdown:
    needs: changes
    if: needs.changes.outputs.code == 'false'
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
        with:
          persist-credentials: false
      - uses: jdx/mise-action@v5
        with:
          install_args: ops
      - run: ops trailing-whitespace-check end-of-file-fixer-check
```

- Only an established `false` skips: if `changes` fails, the gates run.
- On `push`, filter the trigger instead. A skipped run ends in success, and `bump` would take
  that as a tested commit even when the commit below it failed.
- Leave Markdown that the code reads, such as test fixtures, out of the exclusion.

### Private git dependencies

A workspace whose `Cargo.toml` has a git dependency on a private repository lists those
repositories in `private-git-deps` and passes the App key:

```yaml
jobs:
  rust:
    uses: rsvalerio/forge/.github/workflows/rust-ci.yml@v1
    with:
      private-git-deps: valycorp/event0, valycorp/dbsec
    secrets:
      GH_APP_PRIVATE_KEY: ${{ secrets.GH_APP_PRIVATE_KEY }}
```

- **`private-git-deps`**: the repositories, as `owner/name`, comma- or
  whitespace-separated. Every job (`verify`, `qa`, `msrv`) runs
  [`actions/private-git-deps`](../actions/private-git-deps/action.yml) right after
  checkout. Empty, the default, changes nothing: no forge checkout, no token, no secret
  needed.
- **`GH_APP_PRIVATE_KEY`** (secret) and **`app-client-id`** (input, defaulting to the
  caller's `vars.GH_APP_CLIENT_ID`): the GitHub App the token is minted from. Missing
  either fails the job with a message saying which. Dependabot and fork pull requests
  receive no repository secrets, so their runs fail at that step: give Dependabot the key
  as a Dependabot secret if its PRs must build.
- **The App** must be installed on the dependencies' owner with **Contents: read** on
  each listed repository (repository metadata comes with it). The token is minted with
  `repositories:` limited to exactly the list and `permission-contents: read`, whatever
  else the installation is granted, and is revoked when the job ends.
- **One owner.** An installation token covers one owner's repositories, so every listed
  repository must share an owner; a list spanning two fails, naming this constraint.
  Workflows that call the action directly can call it once per owner.
- **Both URL forms work**, with or without `net.git-fetch-with-cli` in your
  `.cargo/config.toml`: `ssh://git@github.com/OWNER/...` (and the scp-like
  `git@github.com:OWNER/...` a submodule may use) is rewritten to
  `https://github.com/OWNER/...`, and `CARGO_NET_GIT_FETCH_WITH_CLI=true`, which overrides
  the config file, makes cargo fetch through git so the rewrite and the token apply.
  `Cargo.lock` keeps the URL your `Cargo.toml` wrote, so laptops fetching over ssh and CI
  share one lockfile. Write the owner as it appears in `Cargo.toml`: git matches the
  rewrite case-sensitively.
- **Where the token lives.** In a git config file under `RUNNER_TEMP`, which
  `GIT_CONFIG_GLOBAL` points at for the rest of the job, as an `Authorization` header
  sent only to `https://github.com/OWNER/`. Not `~/.gitconfig` (a self-hosted runner
  keeps it), not the workspace (trivy scans it, artifact steps upload it), not a URL
  (git and cargo echo URLs in errors). The runner empties `RUNNER_TEMP` when the job
  ends, and the header is masked in logs.
- **What is cached.** `Swatinem/rust-cache` saves `~/.cargo/git` and `target/`, so the
  private dependencies' sources and build output are in your repository's Actions cache.
  Neither holds the token. The cache is scoped to your repository and readable by every
  workflow run in it, including pull requests from forks of a public repository, which
  restore the base branch's caches. A public repository with private dependencies
  therefore exposes their source to any fork PR's code; keep such a repository private.
- **Why an App token, not a deploy key.** A deploy key reads one repository, so every
  dependency would be another secret and another ssh host alias in every consumer. One App
  installation covers all of an owner's dependencies, its tokens expire in an hour and are
  revoked at job end, and forge's other workflows already mint App tokens. Deploy keys
  are not supported.
- **`forge-ref`** (default `v1`) is the forge ref the action is loaded from, checked out
  sparsely into `.forge/` and hidden from git. Pin it with the `uses:` ref if you
  SHA-pin ([versioning.md](versioning.md#sha-pinning-takes-two-refs-not-one)).

#### In the other workflows

[bump](#bump) and [publish-deb](#publish-deb) take the same `private-git-deps` input and
`GH_APP_PRIVATE_KEY` secret, with `app-client-id` and `forge-ref` meaning what they
mean here, and run the same action before any step that runs cargo:

```yaml
jobs:
  bump:
    uses: rsvalerio/forge/.github/workflows/bump.yml@v1
    with:
      branch: ${{ github.event.workflow_run.head_branch }}
      private-git-deps: valycorp/event0, valycorp/dbsec
    secrets:
      GH_APP_PRIVATE_KEY: ${{ secrets.GH_APP_PRIVATE_KEY }}
```

- **bump** needs it with a `cog.toml` (`ops bump` fetches nothing), because cog's
  `pre_bump_hooks` run `cargo set-version`, which loads the workspace metadata and so fetches every git dependency not already in the runner's
  cargo cache, which on a fresh runner is all of them. The action runs after the App
  identity is set and before Rust and the tools are installed.
- **publish-deb** needs it because `build-command` compiles. The action runs right
  before it.
- Both already took the secret, which mints their own App token, so the only new
  setting is the list. The App must be installed on the dependencies' owner with
  **Contents: read** on each of them, as for rust-ci.
- **Both stop git sending the token once cargo is done**, before they write to GitHub
  with their own token (bump's push, publish-deb's `apt-pool-push`). git sends the header
  of the most specific matching URL, and `https://github.com/OWNER/` is more specific than
  the `https://github.com/` that `actions/checkout` configures, so a write to a
  repository under the dependencies' owner (`rsvalerio/apt` with `rsvalerio/...`
  dependencies, or a bump of `valycorp/x` with `valycorp/...` ones) would otherwise go out
  with the dependencies' read-only token and be refused.
  `actions/private-git-deps/private-git-deps.sh clear` does it.

The other workflows do not take it:

- **publish-homebrew** and **publish-deb-dist** repackage the archives cargo-dist built
  in the release workflow, which is the one that compiles, and is cargo-dist's own
  generated workflow: they never run cargo. A private dependency is the release
  workflow's concern, through the action below.
- **publish-crates** cannot publish such a crate at all: crates.io rejects a git
  dependency that has no registry `version` to fall back on, so a crate with a private
  git dependency is not publishable there, with or without credentials. Keep
  `publish = false` on it.

Another workflow that runs cargo can use the action directly, after its checkout:

```yaml
      - uses: rsvalerio/forge/actions/private-git-deps@v1
        with:
          repositories: valycorp/event0, valycorp/dbsec
          private-key: ${{ secrets.GH_APP_PRIVATE_KEY }}
          client-id: ${{ vars.GH_APP_CLIENT_ID }}
```

It copies `mint-app-token` from beside itself into `.private-git-deps/` in the workspace
(hidden from git), as `apt-pool-push` does, so both run at the same ref.

---

## bump

`.github/workflows/bump.yml` in the consumer:

```yaml
name: Bump
on:
  workflow_run:
    workflows: ["CI"]
    types: [completed]
    branches: [main]

jobs:
  bump:
    if: ${{ github.event.workflow_run.conclusion == 'success' }}
    uses: rsvalerio/forge/.github/workflows/bump.yml@v1
    with:
      branch: ${{ github.event.workflow_run.head_branch }}
    secrets:
      GH_APP_PRIVATE_KEY: ${{ secrets.GH_APP_PRIVATE_KEY }}
```

Note the explicit `secrets:` block rather than `secrets: inherit` — inherit passes
everything the caller holds, and this workflow needs exactly one secret (PLAN.md §9.3).

A workspace with git dependencies on private repositories lists them in
`private-git-deps`, as for rust-ci: `cargo set-version` fetches them
([Private git dependencies](#in-the-other-workflows)).

No `owner` either, whoever owns the repository: the App token is scoped to the caller's
own owner (`github.repository_owner`) unless `owner` says otherwise. It used to default
to `rsvalerio`, so a repository under another owner (`valycorp/...`) had to pass
`owner: ${{ github.repository_owner }}` or get a 404 from the token mint that read like a
credentials problem. That line can go; for repositories `rsvalerio` owns nothing changes.

### Prerequisites

Three things must be true before the first bump can push, and only the first two are
obvious:

1. The **App is installed** on the repository (`my-cloud-ci`, or whichever App the
   private key belongs to), with `contents: write` — it writes the bump commit and the
   version tag.
2. `secrets.GH_APP_PRIVATE_KEY` and `vars.GH_APP_CLIENT_ID` are set on the repository (or
   inherited from the organisation, and *visible* to this workflow).
3. The **App bypasses every ruleset on the target branch that would block a direct
   push**. The bump is a direct push to `main` by design — there is no PR to merge it
   through — so a `pull_request` rule stops it, and so does anything else evaluated on
   the push, such as required status checks. Bypass is granted per ruleset: an App
   listed on one ruleset is still subject to every other ruleset the branch has.

#### The ruleset bypass

Without the bypass, every Bump fails at `Push the bump as a signed commit`. This is
`dbsec`'s failure verbatim; the first two lines are what to search for, and the last
reflects that repository's own check count:

```text
gh: Repository rule violations found
Changes must be made through a pull request.
9 of 9 required status checks are expected.
```

Nothing about that error says "ruleset", and three things conspire to make it read like
something else:

- **It looks like a token problem.** Minting succeeds and the token gets as far as
  ruleset evaluation, so the failure lands on the push. A grant the token genuinely
  lacked fails on the same call but says something else — `Resource not accessible by
  integration` — so the wording, not the timing, is what tells the two apart.
- **`cog bump --auto` is green.** Version computation, the `cog.toml` check and token
  minting all succeed; only the last step fails, so the run looks nearly working.
- **Nobody is watching.** Bump runs on `workflow_run` after CI on the default branch, so
  it is attached to no pull request and can be a required check on none. Nothing red
  appears in front of any change. The only symptom is a release that never happens.

`dbsec` adopted `bump.yml`, added a `main-protection` ruleset without the bypass, and
went nine days and 293 commits with `Cargo.toml` frozen at `0.6.0` before anyone opened
the Actions tab.

Bypass is not free, and it is worth knowing exactly what it gives up. It applies to
**every rule in the ruleset it is granted on**, not only the one blocking the push — so
put in that ruleset the rules the bump must be allowed past (`pull_request`, required
status checks) and keep anything that must hold for the App in a separate ruleset it is
not listed on.

Two of the usual worries do not apply here:

- `required_signatures` loses nothing. The commit is created through
  `createCommitOnBranch`, so GitHub signs it and it lands **Verified** — a stricter
  result than the rule asks for.
- The content is machine-generated: a CHANGELOG entry and a version number, written by
  cocogitto from commits that were already reviewed.

One does. **Nothing has tested the bump commit at the moment it lands** — the run that
triggered the bump tested its parent, and the push happens before any check on the new
commit could run. What follows depends on `skip-ci`:

- **`skip-ci: true` (the default)** — it is never tested at all. The input passes
  `--skip-ci` to `cog bump`, which writes `[skip ci]` into the commit message, and that
  marker is what stops CI running on it.
- **`skip-ci: false`** — CI runs on the bump commit afterwards, so a problem surfaces,
  but after the fact rather than in front of the push.

Either way the ruleset is not what is holding the line here. If that matters for your
repository, validate out of band rather than assuming the green tick upstream covers it.

Where rulesets are Terraform-managed, add a `bypass_actors` block rather than clicking it
into the UI; the API/UI route drifts and the next `apply` reverts it:

```hcl
resource "github_repository_ruleset" "main_protection" {
  # ...

  bypass_actors {
    actor_id    = 1234567 # the App's id, not the installation id
    actor_type  = "Integration"
    bypass_mode = "always"
  }
}
```

Repeat the block on each ruleset that would block the push; one grant does not carry to
the others.

`bypass_mode = "always"` is the mode to use. `pull_request` will not do: it grants the
bypass only within a pull request the actor opened, and the whole difficulty here is that
the bump has no pull request. `exempt`, where your GitHub and provider versions offer it,
also unblocks the push — it skips evaluating the ruleset for that actor entirely — but
prefer `always`: it still evaluates and records the bypass, and that audit entry is what
makes an automated direct push to the default branch reviewable after the fact.

`actor_id` is the **App id**, which the installation endpoint reports (the installation's
own `.id` is a different number and will not match anything):

```shell
gh api /repos/OWNER/REPO/installation --jq .app_id
```

### A failed bump reports itself

Bump is the one workflow nothing watches. It triggers on `workflow_run` after CI on the
default branch, so it runs on no pull request and can be a required check on none — the
branch keeps merging green while the version quietly stops moving, and the only way to
notice is to open the Actions tab. GitHub's default failure email goes to the actor and,
in practice, did not help: `dbsec` went nine days that way.

So on failure the workflow opens an issue in the repository — the failed step by name, a
link to the run, and the three causes worth checking first. Further failures comment on
that same issue rather than opening another, and the next successful bump closes it.

It finds that issue again by a hidden marker it writes into the body, keyed on the branch,
not by the label alone. So bumping two branches gives each its own issue, and an issue you
label by hand is never closed or commented on by the workflow.

On a `0.x` version, a breaking commit (`!` or a `BREAKING CHANGE:` footer, of any type)
bumps the minor version, because Cargo treats `0.2.3` to `0.2.4` as compatible.
`ops bump` does so itself. `cog bump --auto` alone ignores breaking commits below `1.0`:
it gives a `fix!` a patch and a `refactor!` no release. A cocogitto monorepo (`[monorepo.packages]` in
`cog.toml`) still gets plain `--auto`.

"Nothing to release" is decided before bumping (for cocogitto, by a `cog bump --dry-run`),
and is the only quiet outcome: when there is something to release, the bump itself must then
succeed. So a hook that fails (`cargo set-version`, say) fails the
job and lands in this issue. It used to leave HEAD in place, read as "nothing to
release", and finish green.

This needs the App to hold **Issues: Write**. Without that grant the notify job fails with
an explanation; the bump itself is never failed over a notification, so the close-on-
success step only warns.

Two inputs, both with working defaults:

```yaml
    with:
      branch: ${{ github.event.workflow_run.head_branch }}
      notify-on-failure: false   # default true
      notify-label: bump-failure # created if missing; narrows the search, and is
                                 # there for humans to filter on
```

Turn it off in consumers that already watch their Actions.

### If your release is triggered by the tag push, you need `release-workflow`

`skip-ci` and a tag-triggered release cannot both work. GitHub evaluates `[skip ci]`
against the head commit of a **push event**, and a tag push is a push event — so the
marker that stops the bump commit from re-running CI also stops the release that the
version tag was supposed to trigger. The tag lands, and nothing builds.

This is not hypothetical: it silently swallowed ops's `v0.36.0`.

Pick one:

- **Dispatch the release** (preferred). Set dist's `dispatch-releases = true`, run
  `dist generate`, and point forge at the resulting workflow:

  ```yaml
      with:
        branch: ${{ github.event.workflow_run.head_branch }}
        release-workflow: release.yml
  ```

  `release.yml` then triggers on `workflow_dispatch` with a `tag` input, and the bump job
  calls it once the tag exists. `[skip ci]` keeps doing its job for CI.

- **Turn the marker off** with `skip-ci: false`. The tag push triggers the release as
  before, at the cost of one redundant CI + Bump cycle per release — the bump commit
  re-runs CI, Bump fires again, and cocogitto no-ops because there is nothing to release.

Consumers with no tag-triggered release need neither, and the defaults are already right.

### If you publish a moving major tag, you need `major-tag`

Repos that ask their own consumers to pin a moving tag (`@v1`) must repoint it at every
release, or that tag quietly becomes a pin to an old version. Hand it to the bump
workflow instead of remembering:

```yaml
    with:
      branch: ${{ github.event.workflow_run.head_branch }}
      major-tag: v1
```

The tag is repointed as a **lightweight ref**, in the same job that created the version
tag and immediately after it. Two behaviours worth knowing:

- It creates the tag if it does not exist yet, so the first release with this input set
  needs no manual bootstrap.
- It **refuses to carry the tag past a major**. If the release just cut is `v2.0.0` and
  `major-tag` is `v1`, the step logs a notice and leaves `v1` alone — publishing `v2` and
  migrating consumers one at a time is a deliberate act, not a side effect of a release.
  A release *below* the moving tag (a `0.x` line under an already-published `v1`) still
  repoints, which is the case forge itself is in.

Leave the input unset — the default — if you do not publish a moving tag. Most consumers
do not: this is for repos that are themselves depended on by tag.

### Releasing with ops

`bump` picks what releases a repository from its files:

| `cog.toml` | `[bump]` in `.ops.toml` | Releases with |
|---|---|---|
| yes | either | cocogitto |
| no | yes | `ops bump` |
| no | no | nothing: the job fails |

So a repository on cocogitto can add `[bump.types]` for `ops lint-commits` and still release
as before. To switch, add `[bump]` to `.ops.toml` and delete `cog.toml` in one pull request;
an empty `[bump]` is enough for most repositories. ops takes the owner and repository from the
`origin` remote and sets the versions itself, so `cargo set-version` needs no replacement.
Other `pre_bump_hooks` move to `[bump] pre_hooks`.

Everything after the bump is the same: the signed commit, the tag, `major-tag`,
`release-workflow` and the failure issue. What differs:

- The job installs only ops, at forge's pin. With `tool-pins: repo` it installs yours, which
  must be 0.110.0 or later. Pass `repo` when your `.ops.toml` has keys newer than forge's
  ops, which refuses a key it does not know.
- No Rust toolchain is installed. If your `pre_hooks` call cargo, set `rust-toolchain`.
- `ops bump` runs only in the root of the repository, so leave `working-directory` alone.
- Only `.ops.toml` is read for the choice, not `.ops.d/`.

### Required cog.toml change

This section is for a repository that releases with cocogitto.

Signed mode pushes the commit and the tag through the API, so cocogitto must **not** push:

```diff
 post_bump_hooks = [
-  "git push",
-  "git push origin v{{version}}",
 ]
```

Leave `pre_bump_hooks` (`cargo set-version`) alone. If the push hooks are still present the
workflow fails at the "Verify cog.toml is compatible with signed mode" step with an
explanation, rather than racing itself into a confusing GraphQL conflict.

To migrate without touching `cog.toml` yet, pass `signed: false`. You then keep unsigned
bump commits, which is the current behaviour in both repos.

### Installing at your own pins (`tool-pins`)

By default the bump installs its tools (cocogitto and cargo-edit, or ops) at the versions
forge's `mise.toml` pins at `forge-ref`, which can differ from the ones your `mise.toml` gives your laptops.
Pass `tool-pins: repo` to install at yours:

```yaml
    with:
      branch: ${{ github.event.workflow_run.head_branch }}
      tool-pins: repo
```

- Each tool in `install-tools` installs at the version your `mise.toml` pins. The file
  is looked for in `working-directory` and each directory above it up to the repository
  root, and the nearest one that pins the tool wins, as with mise. A tool none of them
  pins installs at forge's pin, and `name@version` in `install-tools` beats both. The
  step's log names the source of every version.
- Only the version is read. The install still runs under forge's mise configuration, so
  your `[tool_alias]`, tool options (`version_prefix`), hooks, `[env]` and settings do
  not reach it, and neither does a tool `install-tools` does not name.
- A pin is found under the tool's name (`cocogitto`, `cargo-edit`) or under the backend
  forge aliases it to (`"cargo:cargo-edit"`; forge's `mise.toml`, `[tool_alias]`). An
  entry keyed by any other backend is not found, and the tool installs at forge's pin.
- A table pin gives its `version` (`{ version = "0.9.146", ... }`, or a
  `[tools.<name>]` sub-table). A pin with no single version, such as an array, fails the
  step.
- Only `mise.toml` is read, not mise's other config names (`.mise.toml`,
  `.config/mise.toml`, `.tool-versions`). With `tool-pins: repo` and no `mise.toml` to
  read, the step fails.

rust-ci needs no such input: it always installs from your `mise.toml`.

### What the runner must provide (`rust-toolchain`)

With a `cog.toml`, the bump job needs `cargo` on `PATH` twice: mise compiles `cargo-edit`
with `cargo install` (it publishes no binaries), and a Rust consumer's cog `pre_bump_hooks` run
`cargo set-version`. From v0.8.0 the job installs a Rust toolchain itself before the
tools, `stable` unless `rust-toolchain` names another, so a runner does not have to ship
one. Before that it relied on the runner's own cargo: GitHub-hosted images have it, and a
self-hosted runner whose job `PATH` lacks `~/.cargo/bin` failed at
`Install cargo-edit,cocogitto` within milliseconds.

A self-hosted runner still has to provide what that install uses:

- `curl`, and network access to `static.rust-lang.org`, for rustup when it is not already
  installed.
- A C compiler and linker (`build-essential` on Debian and Ubuntu), because
  `cargo install` builds cargo-edit from source. The build is cached, so it runs once per
  tool set.
- `gh` and `jq`, which the workflow's own steps call (GitHub-hosted images ship both).

`rust-toolchain: ""` skips the toolchain install, for a runner that already puts `cargo`
on the job's `PATH`, or a consumer whose `install-tools` and cog hooks need no Rust.

### A rustc wrapper in your cargo config (`sccache`)

The bump step, cog's or ops's, runs with `RUSTC_WRAPPER` and `RUSTC_WORKSPACE_WRAPPER` set
to the empty string, which overrides `build.rustc-wrapper` (and `rustc-workspace-wrapper`) in your
`.cargo/config.toml` and turns the wrapper off. The bump builds nothing, but
`cargo set-version` runs `cargo metadata`, which probes rustc through the wrapper, and the
bump runner has no sccache: before this the hook failed with
``could not execute process `sccache .../rustc -vV` ``. Drop any workaround of your own,
such as `env RUSTC_WRAPPER= cargo set-version {{version}}` in `cog.toml`; the plain
`cargo set-version {{version}}` works.

[publish-crates](#publish-crates) does the same for `cargo publish`. rust-ci runs your
own `mise.toml` environment, so a wrapper it sets up there is yours to provide.
[publish-deb](#publish-deb)'s `build-command` is yours too and runs as written: if it
calls cargo under a config that names a wrapper, empty `RUSTC_WRAPPER` in the command.

### What changes for the consumer

- Bump commits become **Verified** — authored by `my-cloud-ci[bot]`, signed by GitHub.
- Every Markdown file the bump commit touches ends with exactly one newline. cog creates
  the first `CHANGELOG.md` with none, which failed `end-of-file-fixer` on every pull
  request after a repository's first release.
- Bump commits carry `[skip ci]`, so they no longer re-trigger the full CI + Bump cycle
  (TASK-1659). The `skip_ci` value in `cog.toml` was always defined but never applied,
  because it only takes effect when `cog bump` is passed `--skip-ci`.
- **oxydraw's App token becomes least-privilege.** Its copy omitted `repositories:`, so it
  was minting tokens scoped to every repository in the App installation (SEC-18 /
  TASK-1654). This is the security fix that motivated the consolidation.
- **ops's bump commits change author** from `github-actions[bot]` to the App bot.

---

## commits

`commits` checks again what a clone's git hooks refuse, for the commit made without them: a
secret in the history, a commit message that is not a [conventional
commit](https://www.conventionalcommits.org/), and a pull request's title that is not one.
The wrapper, `.github/workflows/commits.yml`:

```yaml
name: Commits
on:
  push:
    branches: [main]
  pull_request:
    types: [opened, synchronize, reopened, edited]

permissions:
  contents: read

jobs:
  commits:
    uses: rsvalerio/forge/.github/workflows/commits.yml@v1
    with:
      tool-pins: repo
```

- **`edited` is not a default type.** Without it a title changed after the check is never
  checked, and a refused title stays red after it is fixed.
- **No `paths` or `branches` filter on `pull_request`.** A secret in a page is still a leak,
  and a pull request into another branch brings commits too.
- **Concurrency.** Do not group pushes by branch: GitHub keeps one waiting run per group and
  cancels the others, and each push has a range of its own.

It is one job, `check`, so a ruleset requires `<job> / check` (`commits / check` above).

| Input | Default | Meaning |
|---|---|---|
| `secrets` | `true` | Scan for secrets |
| `title` | `true` | Check the pull request's title |
| `tool-pins` | `forge` | `forge`: this workflow's own ops and forge's gitleaks. `repo`: your `mise.toml`'s, which must pin ops 0.108.0 or later, the first with `ops lint-commits`; an older one fails the job by name. Pass `repo` when your `.ops.toml` has keys newer than forge's ops, which refuses a key it does not know |
| `runs-on`, `forge-ref` | `ubuntu-latest`, `v1` | As in the other workflows |

**Which commits.** Merge commits are skipped, and `[bump.types]` in your `.ops.toml` adds to
the allowed types.

| Event | Commits checked |
|---|---|
| Pull request, into any branch | `<base>..<head>` |
| Push | `<before>..<after>` |
| Push of a new branch | Those not on the default branch; none for a branch made at its tip |
| Push that creates the default branch | Its whole history |
| Push that deletes a branch | None: the job is skipped |

Any other event fails, and so does a range that does not resolve. A force push that drops
commits is one: the commit before it is in no checkout, so that run stays red.

**The secret scan** reads the whole history of the checked-out commit, so a secret one commit
adds and the next removes is found, and so is an old one when you adopt the workflow. Revoke
a real secret. List a false positive's fingerprint, which the log prints, in
`.gitleaksignore`; rules go in `.gitleaks.toml`. A merge commit is scanned for what it adds
beyond git's own merge of its parents, such as a conflict's resolution; a merge of three or
more is scanned against each parent. The scan needs git 2.36 or later. gitleaks prints the
path of a conflicting file with `b/` in front, so an allowlist path anchored with `^` does not
match it.

---

## release.yml for cargo-dist

A forge consumer's `.github/workflows/release.yml` is plain `dist generate --mode=ci`
output: no hand edits, no `allow-dirty = ["ci"]`. Everything a forge release needs from
it is dist configuration in `dist-workspace.toml`, which
[`ops init --rust --release`](https://github.com/rsvalerio/ops/blob/main/docs/foundation.md#release-config)
scaffolds before it runs `dist generate`. forge keeps no copy of the file. Decided by the
owner on 2026-12-06 (forge TASK-0068, after ops TASK-2920 showed dist 0.34.0 can express
the edits), replacing the hand-edited canonical template of forge TASK-0065: forge and ops
plug in through dist's extension points and the per-repository wrappers around forge's
reusable workflows.

### What the dist config carries

| Need | Where it is configured |
|---|---|
| Every action pinned to a commit SHA with a `# vX.Y.Z` comment (README design rule 6) | `[dist.github-action-commits]`: dist writes the value after `@`, comment included |
| Each custom publish job grants its wrapper exactly what forge's workflow declares | `[dist.github-custom-job-permissions]`, one entry per `publish-jobs` wrapper: `"publish-homebrew"` and `"publish-deb-dist"` get `{ contents = "read" }`, `"publish-ghcr"` gets `{ contents = "read", packages = "write" }`. A called workflow can only narrow what its caller grants, and dist's default block (`id-token` and `packages` write) leaves `contents` at `none`, so the call fails before it starts |
| Builds use the workspace's `rust-version`, not the runner image's Rust | A step in `.github/dist-build-setup.yml`, named by `github-build-setup` |
| A failed dist download fails the build's "Install dist" step | A step in `.github/dist-build-setup.yml` that sets `SHELLOPTS=pipefail` for the job's later bash steps, until dist does it itself (below) |
| `announce` waits for every custom publish job | dist writes it from `publish-jobs` on every generate |

No `RUSTC_WRAPPER` override is needed: dist's runners do not load mise, so a wrapper set
in `mise.toml` `[env]` never reaches them, and `ops release-check` fails on one set in
`.cargo/config.toml`, which would.

The scaffold and its check are ops's, documented in ops's
[docs/foundation.md, "Release config"](https://github.com/rsvalerio/ops/blob/main/docs/foundation.md#release-config):
`ops init --rust --release` writes `dist-workspace.toml`, `.github/dist-build-setup.yml`
and the wrappers, then runs `dist generate --mode=ci`. **`dist plan` is the drift
check**: it fails whenever `release.yml` is not what dist generates from the config, a
hand edit or a config change without a regeneration, and
`ops init --rust --release --check` runs it. To change the workflow, change
`dist-workspace.toml` or `.github/dist-build-setup.yml` and regenerate.

### What dist writes that forge accepts

- **`uses: $/.github/workflows/<name>.yml`.** dist calls each `publish-jobs` wrapper
  with GitHub's same-repository syntax for reusable workflows
  ([GitHub changelog, 2026-07-30](https://github.blog/changelog/2026-07-30-reference-same-repository-actions-with-self-repository-syntax/),
  [axodotdev/cargo-dist#2456](https://github.com/axodotdev/cargo-dist/issues/2456)). It is
  not a bug to rewrite to `./`, as forge's earlier template did; `ops lint-actions`
  accepts it like `./`.
- **`secrets: inherit`** on those calls. dist offers no way to narrow it. `ops
  lint-actions` accepts it only on a `$/` call, where the secrets reach the
  repository's own wrapper, which forwards to forge only the secrets it declares (design
  rule 3 holds at the wrapper).

### Remaining upstream gaps

| Gap | Upstream | Until it lands |
|---|---|---|
| The build's "Install dist" step runs `curl … \| sh` under the default bash, without pipefail, so a failed download passes and the build fails later with `dist: command not found` (valycheck v0.1.0, HTTP 618) | [axodotdev/cargo-dist#2604](https://github.com/axodotdev/cargo-dist/pull/2604) | The `SHELLOPTS=pipefail` step in `.github/dist-build-setup.yml`; delete it once a dist release carries the fix |
| Custom publish jobs pass `secrets: inherit`, with no way to name only the secrets a job needs | [axodotdev/cargo-dist#2282](https://github.com/axodotdev/cargo-dist/issues/2282) | Accepted on `$/` calls, as above |

### Dependabot does not move release.yml's pins

The pins live in `dist-workspace.toml`, which Dependabot does not read, and a pull request
that edits `release.yml` fails `dist plan`. A consumer excludes the file from its
`github-actions` updates:

```yaml
# .github/dependabot.yml
  - package-ecosystem: github-actions
    directory: /
    exclude-paths:
      - .github/workflows/release.yml
```

To move a pin, change its SHA and version comment in `[dist.github-action-commits]` and
run `dist generate --mode=ci`. forge's own Dependabot config covers only forge's
workflows and actions.

### Why not a reusable workflow

GitHub allows four levels of workflows: a caller and up to three nested reusable workflows.
A dist publish job already uses three of them:

| Level | Workflow | Why it is there |
|---|---|---|
| 1 | the consumer's `release.yml` | dist's generated workflow, with one custom job per `publish-jobs` entry |
| 2 | the consumer's local wrapper, e.g. `publish-deb-dist.yml` | `publish-jobs = ["./publish-deb-dist"]` names a local workflow, and the wrapper holds the repository's inputs (description, maintainer, labels) |
| 3 | forge's `publish-deb-dist.yml` | the shared publish logic |

A reusable `dist-release.yml` in forge does not fit into that chain:

- **It needs a level, and it cannot reach the wrapper.** In a workflow loaded from
  forge, `uses: ./.github/workflows/...` names forge's files, not the consumer's, and a
  job's `uses:` cannot be an expression. So it would have to call forge's
  `publish-*.yml` directly, at level 3, and take every input of every publish workflow
  as inputs of its own. Keeping the wrappers instead makes the chain four levels, the
  cap, with nothing left for forge's publish workflows to call.
- **Its permissions are the union of everyone's.** A caller has to grant the workflow
  every scope any publish job needs (`packages: write` for ghcr, for example), even a
  repository that publishes no image.
- **It ties every consumer to one dist version.** The workflow, dist's CLI flags and its
  plan JSON change together, so one shared workflow would make every consumer upgrade
  dist in lockstep with forge.
- **dist would treat the file as dirty**, and `dist plan` would stop being a drift check.

dist is not installed through mise in the workflow. foundation.md's "Pipeline tools" table
lists a `cargo-dist` mise entry for laptops, equal to `cargo-dist-version`; in CI, dist's
own installer at `cargo-dist-version` runs from the build matrix, a container build
included.

### When dist is upgraded

Update `cargo-dist-version` (and the mise pin), run `dist generate --mode=ci`, and commit
the result: nothing in `release.yml` is reapplied by hand. Check the release notes for
the two [upstream gaps](#remaining-upstream-gaps): once #2604 ships, delete the pipefail
step from `.github/dist-build-setup.yml` and regenerate.

---

## publish-homebrew

cargo-dist's `publish-jobs = ["./publish-homebrew"]` resolves a **local** workflow path, so
`.github/workflows/publish-homebrew.yml` must keep existing in the consumer. It shrinks to:

```yaml
name: Publish homebrew formula
on:
  workflow_call:
    inputs:
      plan:
        required: true
        type: string
    secrets:
      GH_APP_PRIVATE_KEY:
        required: true

jobs:
  homebrew:
    uses: rsvalerio/forge/.github/workflows/publish-homebrew.yml@v1
    with:
      plan: ${{ inputs.plan }}
    secrets:
      GH_APP_PRIVATE_KEY: ${{ secrets.GH_APP_PRIVATE_KEY }}
```

This keeps the "survives `dist generate`" property documented in `ops/docs/releasing.md`:
`dist generate` rewrites `release.yml` but never touches this file. dist's
`custom-publish-homebrew` job calls it with `secrets: inherit`
([why that is accepted](#what-dist-writes-that-forge-accepts)); the wrapper declares the
one secret forge's workflow needs and forwards only that. The job needs
`"publish-homebrew" = { contents = "read" }` under `[dist.github-custom-job-permissions]`,
which `ops init --rust --release` scaffolds (ops 0.103.0) beside the deb-dist and ghcr
entries; it does not add `"./publish-homebrew"` to `publish-jobs` or write this
wrapper, so add both and run `dist generate --mode=ci`. The chain is `release.yml` → wrapper → forge, 3 of the 4
permitted nesting levels: do not add another wrapper.

ops's formula commits change author from `"axo bot" <admin+bot@axo.dev>` to the App bot.

---

## publish-deb

```yaml
jobs:
  deb:
    uses: rsvalerio/forge/.github/workflows/publish-deb.yml@v1
    with:
      package-name: oxydraw
    secrets:
      GH_APP_PRIVATE_KEY: ${{ secrets.GH_APP_PRIVATE_KEY }}
```

Defaults match oxydraw's existing layout (`make build` in `packaging/`,
`make -C packaging deb-path`). Override `build-command`, `deb-path-command` and
`working-directory` for a different layout.

The pool commit itself is [`apt-pool-push`](#apt-pool-push); `publish-deb` builds the
package and hands it over.

A workspace with git dependencies on private repositories lists them in
`private-git-deps`, as for rust-ci, so `build-command` can fetch them
([Private git dependencies](#in-the-other-workflows)).

---

## apt-pool-push

A composite action, for a job that already has its `.deb` files and only needs them in
the apt pool. `publish-deb` and `publish-deb-dist` both end with it.

```yaml
      - uses: rsvalerio/forge/actions/apt-pool-push@v1
        with:
          debs: |
            out/ops_0.65.0_amd64.deb
            out/ops_0.65.0_arm64.deb
          package-name: ops
          version: 0.65.0
          app-client-id: ${{ vars.GH_APP_CLIENT_ID }}
          private-key: ${{ secrets.GH_APP_PRIVATE_KEY }}
```

- **One call, one commit.** Every file in `debs` lands in a single commit and push, so the
  apt repository's aptly/Pages publish runs once per release rather than once per arch.
- **Idempotent.** If every file is already in the pool with identical contents, the step
  prints `No changes to publish` and exits 0.
- **`dry-run: true`** still mints the token and checks out the apt repository, stages the
  files and prints `git diff --cached --stat`, then stops before committing.
- `apt-repository` (default `rsvalerio/apt`) and `pool-path` (default `pool`) are the
  target override from design rule 1; `owner` sets the App token's owner, which is the apt
  repository's (`rsvalerio`), not the caller's.
- The token is minted with `mint-app-token`, scoped to the apt repository alone, and the
  commit is authored by the App bot via `app-bot-identity`.
- Outputs: `changed` (the pool differed from what was staged) and `pushed` (a commit was
  pushed).

The action checks the apt repository out under `.apt-pool-push/` in the workspace.

### Retention (`keep-versions`)

`rsvalerio/apt` keeps its `.deb` files in git, so every release grows the repository for
good. That is tolerable for a few small packages a year, and not for ops, which adds about
14 MB per release (amd64 plus arm64) and has shipped 65 of them.

`keep-versions: N` bounds it. In the same commit that adds the new files, the action
removes every version of each published *package and architecture* beyond the newest N,
ordered by `dpkg --compare-versions` (so `1.10.0` sorts above `1.2.0`, and `2.0.0~rc1`
below `2.0.0`).

- It defaults to `0`, which keeps everything: `publish-deb` does not change behaviour.
  `publish-deb-dist` defaults to `3`.
- Only the package and architecture being published are pruned. Other packages, and other
  architectures of the same package (including `Architecture: all`), are left alone.
- Pool filenames are split on `_`, which Debian forbids in both package names and
  versions. So `my-haproxy` and `my-haproxy-sites` are pruned independently, which a
  prefix glob would get wrong.
- Publishing a version older than the newest N (a backfill) adds it and removes it again
  in the same step. The step logs a warning and pushes nothing.

**What apt users see.** Once a version leaves the pool, the next index publish drops it,
and `apt install <pkg>=<old-version>` stops working. Anything that pins an exact version
has to move forward within the retention window. Installs from before the prune are not
touched.

**Retention bounds the pool, not the history.** A removed `.deb` stays in git history
until that history is rewritten. Run `rsvalerio/apt`'s `scripts/squash-history.sh` when
`.git` outgrows the pool it serves. With `keep-versions` set, the pool is the floor that
squash can get back down to.

---

## deb-from-dist

A composite action that turns cargo-dist's `<app>-<triple>.tar.gz` release tarballs into
`<package>_<version>_<arch>.deb`, one per linux-gnu target. It needs no compile, Docker or
Rust toolchain. Most consumers reach it through
[`publish-deb-dist`](#publish-deb-dist) rather than directly. It also packages a binary
the job built itself, which is how CI builds the package it tests
([`deb-service-smoke`](#deb-service-smoke)).

```yaml
      # Backfill an old version from its existing GitHub Release.
      - id: deb
        uses: rsvalerio/forge/actions/deb-from-dist@v1
        with:
          tag: v0.64.0
          app: ops
          description: Batteries-included task runner
          maintainer: Rodrigo Valeri <rsvalerio@users.noreply.github.com>
      - uses: rsvalerio/forge/actions/apt-pool-push@v1
        with:
          debs: ${{ steps.deb.outputs.debs }}
          package-name: ops
          version: ${{ steps.deb.outputs.version }}
          app-client-id: ${{ vars.GH_APP_CLIENT_ID }}
          private-key: ${{ secrets.GH_APP_PRIVATE_KEY }}
```

- **Source.** Pass exactly one of `artifacts-dir`, `tag` and `binary`. `artifacts-dir`
  is a directory that `actions/download-artifact` filled (`pattern: artifacts-*`,
  `merge-multiple: true`). It is the only mode a dist publish job can use, because the
  GitHub Release does not exist until `announce` runs. `tag` downloads from a release
  that already exists, from `repository` (default: the calling repository). `binary` is
  a binary the job built; see [A locally built binary](#a-locally-built-binary).
- **Version.** Required with `artifacts-dir` and `binary`. With `tag` it comes from the
  tag. A leading `v` is stripped either way.
- **Checksums.** Every tarball is checked against its `.sha256` sidecar before it is
  unpacked. A missing sidecar or a mismatch fails the step. A `binary` has no archive
  and no sidecar, so nothing is checked.
- **Targets.** By default, every `<app>-*-unknown-linux-gnu.tar.gz` present.
  `x86_64` maps to `amd64` and `aarch64` to `arm64`. Any other triple, including musl and
  darwin, fails the step instead of getting a guessed architecture.
- **Contents.** The binary goes to `install-path`/`<app>` (default `/usr/bin`), and the
  archive's `LICENSE*` and `README*` go to `/usr/share/doc/<package>/`
  (`include-docs: false` skips them). `description`, `maintainer`, `section` (default
  `utils`), `depends` and `homepage` fill the control file. The first line of
  `description` is the synopsis, and any further lines become the extended description.
- **libc6.** `Depends` gets `libc6 (>= X)`, X being the newest `GLIBC_` symbol version
  the binary uses, read with `readelf` for each architecture, so the package refuses to
  install where the binary could not run. A binary with no `GLIBC_` symbols gets none, a
  `depends` that already names `libc6` is kept as written, and `libc-depends: false`
  turns it off.
- **Spec.** `spec` names a YAML file that holds these fields instead, so that CI and the
  release build from one description of the package; see
  [One spec for CI and the release](#one-spec-for-ci-and-the-release).
- **Outputs.** `debs` holds the built files' absolute paths, one per line, which is exactly
  what `apt-pool-push`'s `debs` takes. `version` is the package version and `package`
  the package name.

### A locally built binary

A CI job has no dist run and no tarballs, only what `cargo build` left in `target/`.
`binary` packages that file directly, so the job does not have to fake a dist archive
(a `<app>-<triple>/` directory, a tarball and a `.sha256`) to get a `.deb` to test:

```yaml
      - run: cargo build --profile dist --locked --bin valycheck
      - id: deb
        uses: rsvalerio/forge/actions/deb-from-dist@v1
        with:
          binary: target/dist/valycheck
          arch: amd64
          version: 0.0.0~ci
          app: valycheck
          description: Self-hosted uptime monitor
          maintainer: Rodrigo Valeri <rsvalerio@users.noreply.github.com>
```

- **`binary`** is relative to `source-dir` (default: the workspace). It is installed as
  `install-path`/`<app>`, whatever the file itself is called.
- **`arch`** is required: `amd64` or `arm64`, or the target triple the binary was built
  for (`x86_64-unknown-linux-gnu`, `aarch64-unknown-linux-gnu`). Anything else fails the
  step. It is not read from the runner, so a cross-compiled binary is labelled as what
  you say it is.
- **`version`** is required. A CI build is not a release; something like `0.0.0~ci`
  sorts below every real version.
- **`docs`** lists the files for `/usr/share/doc/<package>/`. Left empty, it is
  `source-dir`'s `LICENSE*` and `README*`, which is what dist puts in its tarballs, so
  the CI package has the docs the released one has. `include-docs: false` skips them.
- `targets` does not apply, and one step builds one package. Everything else, the
  control fields, the `libc6` Depends and [service mode](#service-packages), is the same
  as for a tarball.

### Service packages

A daemon needs more than its binary: a systemd unit, a system user, a state directory,
settings under `/etc` that upgrades must not overwrite, and maintainer scripts that tie
them together. Service mode builds all of that from a few inputs, in place of a
hand-written `packaging/deb/build.sh`. With none of these inputs set, the package is the
binary and docs alone, with no maintainer scripts, as before.

| Input | What it does |
| --- | --- |
| `systemd-units` | Unit files, one path per line, installed into `/usr/lib/systemd/system` (0644). |
| `conffiles` | Files under `/etc`, listed in `DEBIAN/conffiles` so local edits survive upgrades. |
| `files` | Any other file outside `/etc`, such as an example config under `/usr/share/doc`. |
| `system-user` | A static system user and same-named group, created by postinst. Adds `adduser` to `Depends`. |
| `state-dir` | Created by postinst, owned by `system-user`, mode `state-dir-mode` (default `0750`); deleted on purge. |
| `preinst-fragment`, `postinst-fragment`, `prerm-fragment`, `postrm-fragment` | Your own sh, run inside the generated script. |

`conffiles` and `files` take one file per line:

```
<source> <destination> [<mode>] [<user>:<group>]
```

The mode defaults to `0644` and the owner to `root:root`. A destination ending in `/`
keeps the source's file name. Blank lines and `#` comments are skipped, and paths cannot
contain spaces. A file under `/etc` must go in `conffiles`, not `files`. Source paths
are relative to `source-dir`, which defaults to the workspace (your checkout).

The package is built with `dpkg-deb --root-owner-group`, so every file is shipped as
root. For a non-root owner, such as a config that holds secrets and must be readable by the
service but nobody else (`0640 root:<system-user>`), postinst runs `chown` and `chmod`
on every configure. It does so on every configure because an upgrade that keeps a
locally edited conffile also keeps that file's old ownership and mode.

What the generated maintainer scripts do:

- **postinst** (`configure`): creates `system-user` with
  `adduser --system --group --no-create-home` if it is missing (its home is `state-dir`),
  creates `state-dir`, and applies the ownership above. Then it runs the
  `postinst-fragment`. On systemd hosts it runs `daemon-reload` and `enable` for every
  unit, but does not `start` it, so a fresh install waits for the admin to review
  `/etc`. On an upgrade it runs `try-restart`, which restarts only units that were
  running. Template units (`name@.service`) are installed but not enabled.
- **prerm**: runs the `prerm-fragment`. On `remove`, it then stops and disables the
  units. An upgrade leaves them running for the new postinst to restart.
- **postrm**: runs `daemon-reload` on `remove` and `purge`, then the
  `postrm-fragment`. On `purge` it deletes `state-dir`. The user stays, as Debian
  policy asks, so files it owned elsewhere do not pass to whoever gets its uid next.
- **preinst**: generated only from a `preinst-fragment`.

Fragments are inlined under `set -e`, with the maintainer script's arguments in `$@`.
A fragment that calls `exit` skips the generated steps after it. Each generated script
is checked with `sh -n` before the package is built.

```yaml
      - id: deb
        uses: rsvalerio/forge/actions/deb-from-dist@v1
        with:
          artifacts-dir: ${{ runner.temp }}/dist-artifacts
          version: ${{ steps.plan.outputs.version }}
          app: valycheck
          section: net
          depends: ca-certificates
          description: Self-hosted uptime monitor
          maintainer: Rodrigo Valeri <rsvalerio@users.noreply.github.com>
          systemd-units: packaging/deb/valycheck.service
          conffiles: |
            packaging/deb/valycheck.env  /etc/valycheck/ 0640
            packaging/deb/valycheck.toml /etc/valycheck/ 0640 root:valycheck
          files: examples/valycheck.toml /usr/share/doc/valycheck/valycheck.toml.example
          system-user: valycheck
          state-dir: /var/lib/valycheck
```

### One spec for CI and the release

A service package is built twice: by the release, through the
[`publish-deb-dist`](#publish-deb-dist) wrapper, and by the CI job that tests it with
[`deb-service-smoke`](#deb-service-smoke). Written as two `with:` blocks, the fields
have to be changed in both places, and a change made in one means CI tests a package
the release does not ship. `spec` names one file in your repository that both read:

```yaml
# packaging/deb/package.yml
description: |
  Self-hosted uptime monitor
  valycheck checks HTTP(S), TCP, DNS, ... targets on a schedule.

  This package installs it as the valycheck systemd service, run by the
  valycheck system user, with its settings in /etc/valycheck.
maintainer: Rodrigo Valeri <rsvalerio@users.noreply.github.com>
homepage: https://github.com/valycorp/valycheck
section: net
depends: ca-certificates
systemd-units: packaging/deb/valycheck.service
conffiles: |
  packaging/deb/valycheck.env  /etc/valycheck/ 0640
  packaging/deb/valycheck.toml /etc/valycheck/ 0640 root:valycheck
files: examples/valycheck.toml /usr/share/doc/valycheck/valycheck.toml.example
system-user: valycheck
state-dir: /var/lib/valycheck
```

The release wrapper and the CI step then say only where the binary comes from:

```yaml
    # .github/workflows/publish-deb-dist.yml
    uses: rsvalerio/forge/.github/workflows/publish-deb-dist.yml@v1
    with:
      plan: ${{ inputs.plan }}
      spec: packaging/deb/package.yml
```

```yaml
      # .github/workflows/ci.yml
      - id: deb
        uses: rsvalerio/forge/actions/deb-from-dist@v1
        with:
          binary: target/dist/valycheck
          arch: amd64
          version: 0.0.0~ci
          app: valycheck
          spec: packaging/deb/package.yml
```

- **Keys** are the input names, with the values the inputs take, so an existing `with:`
  block moves over as it is: `app`, `package-name`, `description`, `maintainer`,
  `section`, `depends`, `homepage`, `install-path`, `include-docs`, `libc-depends` and
  every [service-mode](#service-packages) input. Each value is a single scalar, with a
  `|` block where the input takes several lines; a list or a mapping fails the step.
- **What is not in it** is what belongs to one run and not to the package: the source
  (`artifacts-dir`, `tag`, `binary`), `arch`, `version`, `targets`, `docs`,
  `output-dir` and `source-dir`. Any key the spec does not take fails the step, so a
  misspelt one is not silently ignored.
- **Paths.** `spec` is relative to `source-dir` (your checkout), and so are the paths
  inside it, exactly as when they are written inline.
- **No precedence.** An input left out takes the spec's value. An input set inline to
  the value the spec has passes. One set inline to a different value fails the step,
  naming the input and both values: there is no rule for which one wins, because either
  rule would let CI and the release drift apart again. A field the spec does not have
  can still be given inline. `description`, `maintainer` and `app` are required from
  one of the two.
- **`app`** may be in the spec. `publish-deb-dist` always passes the app it read from
  the dist plan, so a spec that names another app fails there.
- **Booleans in `publish-deb-dist`.** A reusable workflow's boolean input cannot be left
  unset, so its `include-docs` and `libc-depends` (default `true`) cannot tell "left
  out" from "set to `true`". With a spec, `true` there defers to the spec's value, and
  `false` there against `true` in the spec fails as a conflict. Set these two in the
  spec, not in the wrapper. In `deb-from-dist` itself they are strings and follow the
  rule above.
- **yq.** The spec is read with [yq](https://github.com/mikefarah/yq) v4, which
  GitHub-hosted runners ship. A self-hosted runner without it fails the step with a
  message saying so.

---

## deb-service-smoke

A composite action that takes a service `.deb` through what apt does to it on a user's
machine, on a runner that runs systemd (GitHub-hosted Ubuntu runners do; containers do
not). It comes from valycheck's CI, where it caught three packaging bugs before the first
release. It runs as a step after the package is built, so the job keeps its own build
steps and adds only what is specific to the application.

The whole job: build the binary with the profile the release uses, package it with
[`deb-from-dist`](#a-locally-built-binary) from the
[spec](#one-spec-for-ci-and-the-release) the release's `publish-deb-dist` wrapper also
names, then test that package.

```yaml
  deb:
    name: deb package
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v7
        with:
          persist-credentials: false
      # Your Rust toolchain and cache steps go here. The profile is the one release.yml
      # (dist) builds with.
      - run: cargo build --profile dist --locked --bin valycheck
      - id: deb
        uses: rsvalerio/forge/actions/deb-from-dist@v1
        with:
          binary: target/dist/valycheck
          arch: amd64
          version: 0.0.0~ci
          app: valycheck
          # The unit, conffiles, user and state directory: the file the release reads.
          spec: packaging/deb/package.yml
      - uses: rsvalerio/forge/actions/deb-service-smoke@v1
        with:
          deb: ${{ steps.deb.outputs.debs }}
          user: valycheck
          paths: |
            /etc/valycheck/valycheck.toml root:valycheck 640
            /etc/valycheck/valycheck.env  root:root 640
            /var/lib/valycheck            valycheck:valycheck 750
          health-url: http://127.0.0.1:3001/healthz
          # Unprivileged ICMP off, so the ping monitor needs the unit's CAP_NET_RAW.
          setup: |
            sudo sysctl -w net.ipv4.ping_group_range="1 0"
            sudo tee /etc/valycheck/valycheck.toml >/dev/null <<'EOF'
            [[monitor]]
            name = "loopback-ping"
            interval = "10s"
            check = { ping = { host = "127.0.0.1" } }

            [[monitor]]
            name = "loopback-tcp"
            interval = "10s"
            check = { tcp = { host = "127.0.0.1", port = 3001 } }
            EOF
            sudo -u valycheck valycheck --check-config --config /etc/valycheck/valycheck.toml
          checks: |
            up() { curl -fsS http://127.0.0.1:3001/metrics/monitors | grep -Eq "^valycheck_monitor_up\{[^}]*\"$1\"[^}]*\} 1"; }
            for _ in $(seq 1 60); do
              if up loopback-ping && up loopback-tcp; then break; fi
              sleep 1
            done
            up loopback-ping
            up loopback-tcp
          kept-on-upgrade: /var/lib/valycheck/valycheck.db
          purged-paths: /var/lib/valycheck
```

In order, failing the step at the first check that does not hold:

1. **Install.** `apt-get install` of `deb`, which must be a fresh install (the package
   not already installed). Then: `user` exists with a system uid (below 1000); every
   `paths` line, `<path> <owner>:<group> <mode>`, matches `stat` (checked as root, so
   paths under a 0750 directory work); `systemd-analyze verify` accepts the unit file
   (`verify-unit: false` skips it); and the unit is enabled but not running
   (`enabled-on-install`, `started-on-install` flip either expectation).
2. **Start.** The `setup` commands, then `systemctl start`. The unit must be active and
   `health-url` must answer `curl -f` within `health-timeout` seconds (default 60); a
   unit that fails meanwhile fails the step at once. Then the `checks` commands.
3. **Reload.** `systemctl reload`, then healthy again. `reload: false` for a unit with
   no `ExecReload`.
4. **Upgrade.** `upgrade-deb` installed over the running service (its version must be
   what dpkg reports afterwards), or `deb` again with `--reinstall` when none is given.
   The unit must be healthy again, `paths` still match (a postinst that resets a mode
   fails here), and every `kept-on-upgrade` path must still exist. `upgrade: false`
   skips this.
5. **Purge.** `apt-get purge`. The package must be gone from dpkg, the unit stopped, its
   unit file removed, and every `purged-paths` entry gone. `purge: false` leaves the
   package installed for later steps.

`setup` and `checks` are bash scripts, run as the runner user under `set -euo
pipefail` (`sudo` is passwordless on hosted runners), with `DEB`, `PACKAGE`, `UNIT`
and `HEALTH_URL` in their environment. `package` defaults to the `.deb`'s own
`Package` field and `unit` to the package name, with `.service` appended when the
name has no suffix. On failure the step prints `systemctl status` and the unit's journal
since the step began (`journal-lines`, default 200). The `unit-path` output is the
installed unit file.

---

## image-smoke

A composite action that checks, on every change, what `publish-ghcr` only finds out at
release: that the Dockerfile builds and the image comes up healthy. It builds the image
into the runner's Docker (nothing is pushed, no login), runs it, and waits for Docker's own
`HEALTHCHECK` when the image has one and for a health URL from outside the container.

For a Dockerfile in the [`binary: dist` shape](#where-the-binary-comes-from-binary), build
the binary with the profile the release uses and put it in `dist-bin/`, so the image is
built as the release builds it:

```yaml
  image:
    name: docker image
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v7
        with:
          persist-credentials: false
      # Your Rust toolchain and cache steps go here.
      - run: |
          cargo build --profile dist --locked --bin valypost
          mkdir -p dist-bin
          cp target/dist/valypost dist-bin/valypost
      - uses: rsvalerio/forge/actions/image-smoke@v1
        with:
          build-args: BINARY=dist
          tag: valypost:ci
          port: "8025"
          checks: docker exec "$CONTAINER" valypost --version
```

The step fails when the build fails, when the container exits, when its `HEALTHCHECK`
reports `unhealthy`, or when it is not healthy within `health-timeout` seconds (default
60), and prints the container's log (`log-lines`, default 200). With `port` set, the
port is published on `127.0.0.1` and `http://127.0.0.1:<port><health-path>` (default
`/healthz`) must answer `curl -f`; with no `port`, only the `HEALTHCHECK` and the running
state are checked.

| Input | Default | |
|---|---|---|
| `context` | `.` | Build context |
| `dockerfile` | `<context>/Dockerfile` | |
| `build-args` | | One `NAME=value` per line |
| `tag` | `image-smoke:ci` | Local tag; also the `image` output |
| `cache` | `true` | Build layers in the GitHub Actions cache |
| `cache-scope` | `image-smoke` | One per image in the repository |
| `port`, `health-path`, `health-timeout` | none, `/healthz`, `60` | |
| `run-args` | | Extra `docker run` arguments, one per line |
| `checks` | | Bash run once healthy, with `IMAGE`, `CONTAINER` and `HEALTH_URL` set |

---

## publish-deb-dist

The apt counterpart of `publish-homebrew`, for cargo-dist projects (ops, oxydraw,
forge-testbed). dist calls a custom publish job with just the `plan`, so the job takes the
app name and version from the plan, repackages the linux-gnu tarballs dist already built,
and commits every arch to the apt pool in one commit.

Wiring it up takes three edits in the consumer.

**1. A local wrapper**, `.github/workflows/publish-deb-dist.yml`. As with homebrew,
`publish-jobs` resolves a local path, and `dist generate` never touches this file:

```yaml
name: Publish .deb
on:
  workflow_call:
    inputs:
      plan:
        required: true
        type: string
    secrets:
      GH_APP_PRIVATE_KEY:
        required: true

jobs:
  deb:
    uses: rsvalerio/forge/.github/workflows/publish-deb-dist.yml@v1
    with:
      plan: ${{ inputs.plan }}
      description: Batteries-included task runner
      maintainer: Rodrigo Valeri <rsvalerio@users.noreply.github.com>
      homepage: https://github.com/rsvalerio/ops
    secrets:
      GH_APP_PRIVATE_KEY: ${{ secrets.GH_APP_PRIVATE_KEY }}
```

The chain is `release.yml` → wrapper → forge, which is 3 of the 4 permitted nesting
levels. Name the wrapper `publish-deb-dist`, not `publish-deb`: oxydraw already has a
`publish-deb.yml` that builds its own package.

**2. The `publish-jobs` line** in `dist-workspace.toml`:

```toml
publish-jobs = ["./publish-homebrew", "./publish-deb-dist"]
```

**3. `release.yml`: the `custom-publish-deb-dist` job**, and its line in `announce`'s
`needs` and clause in its `if:`. `dist generate --mode=ci` writes all three from the
`publish-jobs` entry. Under `[dist.github-custom-job-permissions]`, the job gets
`"publish-deb-dist" = { contents = "read" }`, the only scope publish-deb-dist declares:
the apt push uses the App token the workflow mints itself. dist passes
`secrets: inherit` to the wrapper, which forwards only `GH_APP_PRIVATE_KEY` to forge
(design rule 3; see [What dist writes that forge accepts](#what-dist-writes-that-forge-accepts)).
`ops init --rust --release` scaffolds the wrapper, the entry and the permissions.

What the job does:

1. Picks the release in the plan that shipped `*-unknown-linux-gnu.tar.gz` artifacts and
   reads its `app_name` and `app_version`. If more than one release qualifies, pass `app`
   to choose.
2. Downloads this run's `artifacts-*` workflow artifacts. The GitHub Release does not
   exist yet, because `announce` creates it after every publish job.
3. Runs [`deb-from-dist`](#deb-from-dist) on them, which gives one `.deb` per linux-gnu
   target.
4. Uploads the `.debs` as the workflow artifact `deb-<app>-<version>`, so they can be
   inspected under `dry-run`. The name deliberately avoids `artifacts-*`, which
   `announce` would attach to the release.
5. Runs [`apt-pool-push`](#apt-pool-push), putting every arch in one commit, with
   `keep-versions` defaulting to **3**. See [Retention](#retention-keep-versions) before
   you change it.

**Prereleases are skipped** the way the homebrew job skips them: when
`announcement_is_prerelease` is true and `publish_prereleases` is not. The caller's `if:`
above does this, and the forge job repeats the guard, so a caller that omits it still
does not ship a prerelease to apt users.

`dry-run`, `apt-repository` and `pool-path` behave as in `apt-pool-push`. The control
metadata inputs (`description`, `maintainer`, `section`, `depends`, `homepage`,
`install-path`, `include-docs`), `targets`, `libc-depends`, the
[service-mode](#service-packages) inputs and `spec` are passed through to
`deb-from-dist`. `description` and `maintainer` are required from the wrapper or from
the spec.

**A service package.** If `spec` is set or any service-mode input names a file
(`systemd-units`, `conffiles`, `files` or a fragment), the job first checks out your
repository at the commit being released, and the paths are relative to it. This replaces a hand-written
`publish-deb.yml` plus `packaging/deb/build.sh`. For valycheck, the wrapper's job
becomes the following, and `packaging/deb` keeps only the unit and the two `/etc`
files. `build.sh`, `control.in`, `conffiles`, `postinst`, `prerm` and `postrm` are
all generated now. The package's fields live in
[`packaging/deb/package.yml`](#one-spec-for-ci-and-the-release), which the CI job that
[tests the package](#deb-service-smoke) reads too:

```yaml
jobs:
  deb:
    uses: rsvalerio/forge/.github/workflows/publish-deb-dist.yml@v1
    with:
      plan: ${{ inputs.plan }}
      spec: packaging/deb/package.yml
      runs-on: ubuntu-24.04
    secrets:
      GH_APP_PRIVATE_KEY: ${{ secrets.GH_APP_PRIVATE_KEY }}
```

The same fields can still be written in the wrapper's `with:` instead of a spec; a job
that builds the package anywhere else then has to repeat them.

---

## publish-ghcr

A multi-arch container image on ghcr.io, as a cargo-dist custom publish job next to
`publish-homebrew` and `publish-deb-dist`. It takes the version from the plan, builds your
Dockerfile once per platform on a native runner, pushes each image by digest, and joins
the digests into one manifest tagged `<image>:<version>` and `<image>:latest`. It needs no
secrets: it logs in with the run's `GITHUB_TOKEN`, and only needs `packages: write`.

Wiring it up takes three edits in the consumer, plus one manual step after the first
release.

**1. A local wrapper**, `.github/workflows/publish-ghcr.yml`. `publish-jobs` resolves a
local path, and `dist generate` never touches this file:

```yaml
name: Publish image
on:
  workflow_call:
    inputs:
      plan:
        required: true
        type: string

jobs:
  image:
    uses: rsvalerio/forge/.github/workflows/publish-ghcr.yml@v1
    with:
      plan: ${{ inputs.plan }}
      labels: |
        org.opencontainers.image.licenses=Apache-2.0
```

The chain is `release.yml` → wrapper → forge, which is 3 of the 4 permitted nesting
levels. There is no `secrets:` block, because the workflow takes none.

**2. The `publish-jobs` line** in `dist-workspace.toml`:

```toml
publish-jobs = ["./publish-homebrew", "./publish-deb-dist", "./publish-ghcr"]
```

**3. `release.yml`: the `custom-publish-ghcr` job**, and its line in `announce`'s `needs`
and clause in its `if:`. `dist generate --mode=ci` writes them from the `publish-jobs`
entry. Under `[dist.github-custom-job-permissions]`, the job gets
`"publish-ghcr" = { contents = "read", packages = "write" }`: the checkout and the push,
which publish-ghcr's build and manifest jobs declare. The wrapper forwards no secrets.

**4. After the first release: make the package public.** GHCR creates a new package as
**private**, so `docker pull` without credentials
fails with `unauthorized` or `denied` until the owner changes it. There is no REST
endpoint for that change, so it cannot be scripted or put into Terraform. In the UI: the
package page (`https://github.com/users/<owner>/packages/container/<name>/settings`, or
`/orgs/<org>/packages/...` for an organisation) → **Danger Zone** → **Change visibility** →
Public. It is a one-time step: later releases push to the same package and keep its
visibility. An organisation can block public packages altogether (**Settings** →
**Packages**), in which case the option is greyed out until an owner allows it. The same
settings page is where you check that the package is linked to the repository: the
`org.opencontainers.image.source` label, which the workflow always sets, does that on the
first push.

What the workflow does:

1. Picks the release in the plan and reads its `app_version`. If the plan has more than
   one release, pass `app` to choose. A version that is not a legal image tag (a semver
   `+build` suffix) fails the job.
2. Builds each platform in `platforms` (default `linux/amd64,linux/arm64`) on its own
   runner: `runner-amd64` (default `ubuntu-24.04`) and `runner-arm64` (default
   `ubuntu-24.04-arm`). Building arm64 under QEMU instead takes the better part of an
   hour. Any other platform fails the job. Each image is pushed **by digest only** and
   labelled `org.opencontainers.image.source` (which links the package to the
   repository), `.version` and `.revision`, plus any `labels` you pass. Layers are
   cached in the Actions cache unless `cache: false`.
3. Joins the digests with `docker buildx imagetools create` into one manifest tagged
   `<image>:<version>` and, unless the release is a prerelease, `<image>:latest`. No tag
   exists before this, so a failed platform never leaves a single-arch tag behind.

The job checks out the commit the release run is on (or `ref`). `context` (default `.`),
`dockerfile` (default `<context>/Dockerfile`) and `build-args` are passed to the build.

`image` defaults to `ghcr.io/<owner>/<repo>`, lower-cased, and is the target override from
design rule 1; it must be on ghcr.io. **Prereleases are skipped** like the other dist
publish jobs: when `announcement_is_prerelease` is true and `publish_prereleases` is not.
A prerelease the plan does publish gets its version tag and never `latest`.
`tag-latest: false` drops `latest` from releases too. `dry-run: true` builds every
platform and stops before the manifest: nothing is pushed or tagged, and the job never
logs in. The outputs `image`, `version` and `tags` say what was (or would be) tagged.

### Where the binary comes from (`binary`)

By default (`binary: source`) the Dockerfile builds from source, so a release compiles
the binary twice: once in dist's build jobs, once per platform in the image build.
`binary: dist` reuses dist's linux-gnu tarballs instead, the ones `publish-deb-dist`
packages. Before each platform's build, the job:

1. picks the tarball from the plan: among the chosen release's artifacts, the one dist
   lists as an executable archive (`executable-zip`) for the platform's target,
   `x86_64-unknown-linux-gnu` for `linux/amd64` and `aarch64-unknown-linux-gnu` for
   `linux/arm64`. None, or more than one, fails the plan job before any build starts;
2. fetches this run's `artifacts-*` workflow artifacts (the GitHub Release does not
   exist yet) and checks the tarball against its `.sha256`;
3. unpacks it and copies each executable the plan lists for it, flat and mode 0755,
   into `<context>/dist-bin/`. For a single-binary app that is `dist-bin/<bin>`;
4. builds with `BINARY=dist` added to `build-args`.

Outside a dist release run there are no `artifacts-*`, and the job fails rather than
build from source. A `dist-bin/` already in the checkout fails it too. Any other value
of `binary` fails the plan job. Layers built with `binary: dist` are cached under their
own scope, so a layer from a source build is never reused for them. `ref` still picks
the Dockerfile and context, but the binary is always the one this release run built.

In the wrapper it is one more line under `with:`, `binary: dist`.

The Dockerfile has to work both ways, choosing a stage by the `BINARY` build-arg:

```dockerfile
ARG BINARY=source

FROM rust:<version>@sha256:<digest> AS builder
# ... cargo build --locked --profile dist, then copy the binary to /usr/local/bin/<bin>

FROM builder AS binary-source

FROM scratch AS binary-dist
COPY dist-bin/<bin> /usr/local/bin/<bin>

FROM binary-${BINARY} AS binary

FROM debian:<release>-slim@sha256:<digest>
COPY --from=binary /usr/local/bin/<bin> /usr/local/bin/<bin>
# ... the runtime image as before
```

BuildKit builds only the stages the final one reaches, so a `binary: dist` build never
runs the `builder` stage, and a local `docker build` (no build-arg) still builds from
source. `dist-bin/` must not be excluded by the context's `.dockerignore`, or the
`COPY` fails. The runtime image needs a glibc at least as new as the one dist's build
runner links against, which is no longer the `builder` stage's.

To check on every change that this Dockerfile builds and serves, run
[`image-smoke`](#image-smoke) in CI with `build-args: BINARY=dist`.

---

## publish-crates

**One consumer, `dbsec`, and only behind a manual opt-in** (PLAN.md §5): its wrapper runs
`dry-run` unless a `real` dispatch input is set. The opt-in is deliberate, because
crates.io publication is irreversible — a yanked version stays
visible forever and the crate name is claimed permanently — so activating it is a separate,
per-crate decision.

Two interlocks guard it: `dry-run` defaults to `true`, and setting `dry-run: false`
additionally requires `allow-real-publish: true`.

Before any repo can publish at all:

1. Remove `publish = false` from the crates that should be public — and deliberately keep
   it on the ones that should not (test helpers, `testkit`, extension crates). Currently
   ops has it on 26 of 28 crates, oxydraw 4 of 5, and event0 **27 of 27**.
2. Add a `version` next to every internal `path` dependency. crates.io rejects bare path
   dependencies, and all three workspaces use them
   (`oxydraw-core = { path = "crates/core" }`).
3. Ensure `license`, `description`, `repository` and `readme` resolve on each publishable
   crate — mostly `[workspace.package]` inheritance wiring.
4. Check the crate names are actually available. `ops`, `event0` and `oxydraw` are short
   and plausibly taken.

`cargo publish` runs with `RUSTC_WRAPPER` empty, so a `build.rustc-wrapper` (sccache) in
your `.cargo/config.toml` does not fail it on a runner that has no sccache; see
[bump](#a-rustc-wrapper-in-your-cargo-config-sccache).

`cargo publish --workspace` handles inter-crate ordering itself. `cargo-release` and
`release-plz` are deliberately not used: cocogitto already owns the version number, and two
tools must not both own it.

For authentication prefer `auth: trusted` (crates.io Trusted Publishing via OIDC, no stored
secret) over a long-lived `CARGO_REGISTRY_TOKEN` — the same reasoning that retired the
`HOMEBREW_TAP_TOKEN` PAT. **Verify crates.io's current Trusted Publishing setup steps before
relying on it**; setup is per-crate on crates.io and cannot be Terraform-managed today.

---

## setup-ops

A composite action that installs an exact [ops](https://github.com/rsvalerio/ops) release
and puts it on `PATH`, so a job can run `ops verify` (or any other ops command) instead of
repeating its checks as workflow steps. ops is not on crates.io; this is the pinned,
verified way to get it onto a runner.

```yaml
      - uses: rsvalerio/forge/actions/setup-ops@v1
        with:
          version: 0.72.0
      - run: ops verify
```

- **`version` is required and exact.** `0.72.0` or `v0.72.0`; there is no `latest`, so
  the gate only changes in a commit. A version with no release fails the step.
- **Checksums.** The platform's tarball is checked against the release's `.sha256`
  sidecar before it is extracted. A mismatch fails the step. The sidecar comes from the
  same release, so it proves the download is intact, not that the release is the one you
  reviewed: set `sha256` to the tarball's hash (from the release's `sha256.sum`) to pin
  that too.
- **Platforms.** Linux and macOS runners, X64 and ARM64: the four targets ops publishes.
  Any other runner fails the step rather than guessing an asset name. test-self runs
  setup-ops on X64 and ARM64 Linux and on ARM64 macOS, but **not on X64 (Intel) macOS**:
  GitHub's last x86_64 macOS images (`macos-15-intel`, `macos-26-intel`) are supported
  only until August 2027, when x86_64 leaves GitHub Actions, so there is no durable runner
  to test on. The `macOS/X64` mapping to `x86_64-apple-darwin` was checked by hand against
  ops 0.75.0 on 2026-09-29 (the asset, its `.sha256` sidecar and the archive layout are
  the ones setup-ops expects, and the binary is x86_64 Mach-O), but it has never run
  there. On a self-hosted or legacy Intel Mac, you are the first to run it: check
  `ops --version` in the job, and report a failure.
- **`ops --version`** is asserted to report the requested version before the binary is
  installed, so a binary that does not run on the runner never lands on `PATH`.
- The download uses `gh` with `token` (default `github.token`), which avoids anonymous
  rate limits. `install-dir` defaults to a directory under `RUNNER_TEMP`.
- Outputs: `path` (the installed binary) and `version`.

forge's own workflows do not call setup-ops with a version of their own: they install ops
through `setup-tools` (below), at the `ops` pin in forge's `mise.toml`.

---

## setup-tools

The one way forge's workflows install tools. It installs each named tool at the version
forge's `mise.toml` pins and puts it on `PATH` — ops through `setup-ops`, everything else
through mise — so a workflow at a given forge ref always installs that ref's versions, and
`mise install` in a forge checkout gets the same ones locally. With `pins: repo` the
versions come from the calling repository's `mise.toml` instead.

```yaml
      - uses: ./.forge/actions/setup-tools   # from a forge checkout, as the workflows do
        with:
          tools: ops, cargo-deny
```

- **`tools`** is a comma- or whitespace-separated list of keys in forge's `mise.toml`
  `[tools]`. A name it does not pin fails the step; pass `name@version` (a mise tool name)
  for a tool forge does not pin.
- **`pins`** is `forge` (the default) or `repo`. With `repo`, a tool named without a
  version installs at the pin in the `mise.toml` in `pins-directory` (default `.`) or
  the nearest one above it, and at forge's pin if none has one. It is what `bump.yml`'s
  `tool-pins` passes; the rules are under
  [Installing at your own pins](#installing-at-your-own-pins-tool-pins).
- **mise loads only forge's `mise.toml`.** Neither the caller's own mise configuration
  nor a runner's global one reaches the install, and the `MISE_*` settings it uses are
  scoped to its own steps. `pins: repo` reads versions out of the caller's file as text
  and nothing else from it. The job keeps the tools' `PATH` entries, and mise itself.
- Installs are cached per tool set. `cargo-edit` has no release binaries, so its first
  install compiles it — which needs `cargo` on PATH. `bump.yml` installs a Rust toolchain
  first for that (its `rust-toolchain` input); a job calling setup-tools with a `cargo:`
  tool must do the same.
- `bump.yml`'s `install-tools` goes through it. rust-ci does not: it runs
  `jdx/mise-action` on your own `mise.toml`.
- Your repository's own `mise.toml` is what your laptops and rust-ci install from: copy
  into it the entries of the tools your gates run.
  [docs/foundation.md](foundation.md#pipeline-tools) lists every tool, what needs it and its
  entry. bump reads it only with `tool-pins: repo`; the publish workflows never do.

## Shared configuration

The shared Rust config — `clippy.toml`, `deny.toml`, `rustfmt.toml`,
`.config/nextest.toml` and the `[workspace.lints]` policy — comes from **ops, not forge**.
Scaffold it with `ops init --rust` and keep it current with `ops init --rust --check`
(ops 0.74.0 or later); see [docs/foundation.md](foundation.md) for the gate contract, how
to adopt the foundation and how updates arrive.

forge no longer carries copies of these files: its `config/*.toml` mirrors were deleted
(forge TASK-0048). Change the templates in ops.
