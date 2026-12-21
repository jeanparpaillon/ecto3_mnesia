# Releasing: 1.0.0 from Hex, published by a tag

How a version of `ecto3_mnesia` reaches Hex and HexDocs, what is checked
before and after, and how an application on 0.3 moves to 1.0. It is the
design of feature
[#14](https://github.com/jeanparpaillon/ecto3_mnesia/issues/14), part of the
story [#9](https://github.com/jeanparpaillon/ecto3_mnesia/issues/9),
milestone `v1 3: 1.0.0 on Hex`. It ends with the tasks of workstream 6.

The release of erlang-dbus is the prior art, by the same maintainer
([docs/releasing.md](https://github.com/jeanparpaillon/erlang-dbus/blob/master/docs/releasing.md)):
a tag publishes, a run by hand rehearses, no key is stored. This page takes
its design and says where Mix differs from rebar3.

## 1. Goal

- An Elixir developer adds `{:ecto3_mnesia, "~> 1.0"}` to a new project, and
  it builds, migrates and runs.
- A developer whose application is on 0.3 follows a guide, and finds its
  tables and records as they were.
- The maintainer publishes by pushing a tag `v<version>`, and does nothing
  else by hand. A commit whose tests fail, or whose package does not work,
  is not published.

**Done when**, from #14: 1.0.0 is on Hex and HexDocs, and a new project
depending on `~> 1.0` runs the example's migrations and queries, in the
release workflow.

Out of scope: anything the other features of the story did not do; ex_dbus
and erlang-dbus.

## 2. What is known

- **Hex has 0.3.0** (2022), owned by `patatoid` alone, with a link to
  GitLab. `mix.exs` on `master` says `0.2.2`: the commit that bumped it to
  0.3.0 is the only one of the tag `0.3.0` that `master` lacks, so `master`
  holds all of 0.3.0's code. The tags so far have no `v`.
- **Ownership** of the package on Hex has been asked of `patatoid`, and is
  not granted yet. Publishing needs it; so does publishing without a key
  (§3.5), which takes a full owner with two-factor authentication.
- **A published version** can be reverted or replaced for one hour, after
  which it can only be retired; the next version takes the next number.
- **Hex's Workload Identity** ([hex.pm/docs/workload-identity](https://hex.pm/docs/workload-identity)),
  read on 2026-12-21: the Hex client exchanges a token that GitHub signs for
  one that publishes the package and its documentation, from Hex 2.6.0, with
  OTP 27 or later in the job, when no other Hex credential is set. The job
  needs `id-token: write`, and a GitHub environment when the repository is
  public. It cannot publish the first release of a package, which
  `ecto3_mnesia` is not. `mix hex.publish` publishes the documentation with
  the package.
- **Values are stored as 0.3 stored them.** The dumpers and loaders of
  `Ecto.Adapters.Mnesia.Type` write dates and times as the same integers at
  0.3.0 and on `master`; 1.0 only lets `nil` through. A table of 0.3 is read
  as it is: its layout from Mnesia, its primary key from the schema
  ([migrations.md](migrations.md) §4), its foreign keys converted when the
  repository starts ([schema-changes.md](schema-changes.md) §4.1).
- **0.3.0 does not run on Ecto 3.11 or later** (the story, step 4): a
  project on 0.3 is on Ecto 3.10 at most, and Elixir `~> 1.9`.
- **What CI proves today**: the lowest and the newest toolchain on the
  repository, a build in `:prod`, a new project that depends on the
  repository by path, and `examples/blog`, also by path. Nothing builds or
  tries the package that `mix hex.build` makes.

## 3. Design

### 3.1 The package

In `mix.exs`:

- `@version`, the version, used by `version:` and by `source_ref:
  "v#{@version}"` of the documentation, so that HexDocs links to the source
  of that tag.
- `links`: `GitHub`, to this repository, in place of GitLab; the
  description says what the README's first lines say.
- `files:` stays the list it is: `lib`, `mix.exs`, `README.md`,
  `LICENSE.md`, `CHANGELOG.md`, `usage-rules.md`. The guides are on HexDocs,
  built from the repository when publishing; they are not read from the
  package.

**Decided: the version is written in `mix.exs`**, not taken from git: a
package is built without its repository, and a project that depends on a
branch reads it there.

### 3.2 Trying the package before it is on Hex

A CI job builds the package, `mix hex.build --unpack`, then:

1. **Contents.** Every file of `lib/` that git tracks is in the package,
   and every file of the package is tracked. No list is kept by hand.
2. **Use.** `examples/blog` and the new project of the job "a new project
   depends on it" run on the unpacked package, not on the repository: what a
   user gets is what is tried.

The example's `mix.exs` takes the adapter from `../..` by default, and from
another path when CI says so, by an environment variable; the line is
commented, for whoever starts from the example.

**Decided: CI tries the package on every push**, not only at a release: a
package that stops working is found by the commit that broke it.

### 3.3 From 0.3 to 1.0

`guides/upgrading.md`, in the group "Upgrading" of HexDocs beside
`guides/migrate_to_03.md`, for an application on 0.3:

- the requirements: Ecto 3.11, Elixir 1.15, OTP 25, and ecto_sql for the
  migrations;
- the old API is gone (`mix mnesia.migrate`,
  `Ecto.Adapters.Mnesia.Migration`, `__record_name__/0`): a migration per
  table, with `create_if_not_exists`, leaves each table and its records as
  they are; the foreign keys of 0.3 are converted at start. The README's
  section "From the old API" moves there, and "Migrate to 0.3" becomes a
  link to both guides;
- the records stay as they are, dates and times included (§2);
- what behaves otherwise: failures raise instead of reading as no rows, a
  referenced record cannot be deleted by default, `insert_all` raises on a
  violated constraint, a query without `limit` returns every row, and
  `durable_writes`. The CHANGELOG's entry of 1.0.0 is the list; the guide
  says what an application changes for each.

**Decided: a CI job proves the upgrade.** A project on 0.3.0 from Hex, on
Ecto 3.10, creates its tables with `mix mnesia.migrate` and writes records,
a foreign key and timestamps among them. The same project then follows the
guide: the package of the commit, ecto_sql, the migrations of
`create_if_not_exists`. It reads its records back, the timestamps equal,
and the foreign key refuses an orphan. Each step runs in a VM of its own, on
the same directory of Mnesia. It runs on Elixir 1.15 and OTP 25, the lowest
of 1.0, if 0.3.0 builds there.

The project is `examples/upgrade`, so that the guide quotes what the job
runs: `test/docs_test.exs` reads it beside `examples/blog`.

### 3.4 The workflow of a release

`ci.yml` can be called by another workflow (`workflow_call`), so that a
release runs the same jobs and not a copy of them. `release.yml` has four
jobs, each needing the one before:

```text
ci  →  prepare  →  publish  →  installed
└── any run ───┘  └── the push of a tag `v*` only ──┘
```

- **`ci`** is `ci.yml`, given no secret.
- **`prepare`** checks the version (below), builds the documentation with
  `mix docs --warnings-as-errors`, and runs `mix hex.publish --dry-run`,
  with the latest Hex client, as `publish` installs it: a dry run of Hex
  2.5 asks for a user and fails without one, where one of 2.8 sends and
  authenticates nothing.
- **`publish`** runs `mix hex.publish --yes`, and is the only job that can
  obtain a credential (§3.5).
- **`installed`**: a new project whose only adapter is that version from
  Hex, `== <version>`, runs the migrations of `examples/blog`, its tests and
  its rollback. It waits for the version to be in the registry, with a
  limit. For a version that is not a candidate, it does the same with
  `~> <major>.<minor>`, what a user writes, which must find that version; a
  `~> 1.0` would not find a candidate (§3.6). The project is a copy of
  `examples/blog` as the commit tagged holds it (`git archive`), its
  dependency line replaced: `test/release/installed.sh <version>`, which the
  maintainer can run again, waits 600 seconds at most (`WAIT`), and fails
  when the version fetched is not the one asked. It runs on the newest
  toolchain, as the `example` job of `ci.yml` does.

**The version.** `@version` in `mix.exs`, the title of the top entry of
`CHANGELOG.md`, and the tag less its `v` are the same. `mix
check_version [TAG]` compares them, with the tag when it is given, for the
workflow and for the maintainer before they push, and names the one that
differs. A top entry `[tbd]` is not a version, and fails it. The task is in
`test/release`, compiled in `:dev` and `:test` like `mix benchmark`, and is
not in the package.

**Decided: a run started by hand is a rehearsal.** `workflow_dispatch` goes
through `ci` and `prepare`, on any branch or tag, and stops there. It checks
the version as a tag's run does: on a commit whose CHANGELOG starts with
`[tbd]`, such as `master` between two releases, `prepare` fails, since that
commit is not one to tag. `master` rehearses green once 6.6 gives the entry
its version.

**A rehearsal does not show that publishing works**: the dry run
authenticates nothing, so the exchange of §3.5 is tried by a tag only, as
erlang-dbus found on its first tag. It comes before anything is sent: when
it fails, nothing is published.

### 3.5 Publishing without a key

**Decided: no key is stored.** The `publish` job alone has `id-token:
write`, with `environment: hex`, on OTP 29, and installs Hex 2.6.0 or later
(`mix local.hex --force`), and fails before it publishes on an older one:
the version of the client is what decides, not what the runner has. Its
actions are pinned to a commit, since they run beside the token
(`actions/checkout` v7.0.1, `erlef/setup-beam` v1.24.1). `HEX_API_KEY` is not set, or the client would use it.

The settings, all the maintainer's, once the ownership is granted:

| Where | What |
|---|---|
| hex.pm, the account | two-factor authentication, and full ownership of `ecto3_mnesia` |
| hex.pm, the package, Workload identities | owner `jeanparpaillon`, repository `ecto3_mnesia`, workflow `release.yml`, environment `hex` |
| hex.pm, the package, Staged publishing | off: when it is on, a release waits for a person to approve it, and `installed` finds nothing |
| GitHub, Environments | `hex`, with deployments limited to tags `v*`, no reviewer |
| GitHub, secrets | no `HEX_API_KEY` |

**Decided: nobody approves after the tag.** Pushing it is the decision. The
limit on the environment means that a run on a branch gets no token,
whatever its workflow file says.

### 3.6 Versions

**Decided: `1.0.0-rc.1` first.** The exchange of §3.5 can only be tried by
publishing, and a candidate that fails costs a number, not 1.0.0. A
candidate is found by `"1.0.0-rc.1"` or `"~> 1.0.0-rc.1"`, never by
`"~> 1.0"`: the README asks for `~> 1.0`, which 1.0.0 then satisfies.

The CHANGELOG's `[tbd]` becomes the entry of the version: one line per
change a user sees, from 0.3.0, the lines that later tasks superseded
merged into what is true at the release.

### 3.7 When a release goes wrong

| What | Then |
|---|---|
| `ci`, `prepare` or `publish` fails for something in the repository | nothing is published. Fix it, rehearse, then move the tag: a run uses the workflow of the commit tagged |
| Hex refuses the exchange | nothing is published. Correct the setting, run the job again |
| The package is published and its documentation is not | `mix hex.publish docs`, from the tag |
| `installed` fails within the hour | `mix hex.publish --revert <version>`, if the package is at fault |
| A defect is found later | `mix hex.retire`, and the next version |

The last three are done by the maintainer, with their own account: the
workflow only publishes. A version that anyone may have downloaded is not
published again with other contents.

### 3.8 Publishing a version

1. Change `@version` and the title of the top entry of the CHANGELOG;
   `mix check_version v<version>` names the one forgotten.
2. Push, and rehearse on that commit: `gh workflow run release.yml --ref
   master`.
3. The maintainer tags the commit rehearsed, by its hash, `v<version>`, and
   pushes the tag.
4. Follow the run to the end of `installed`: the hour of §2 has started.

## 4. Checked against the model

- **Ecto.** No callback changes. The package is tried on the lowest and the
  newest toolchain by `ci`, which the release runs.
- **Mnesia.** No access path changes.
- **Data in place.** 0.3's tables and records are read as they are (§2),
  and the job of §3.3 proves it on a project that 0.3.0 from Hex wrote.
- **Cost.** Nothing that `mix benchmark` measures changes.
- **Where.** Everything is in this repository: `mix.exs`, CI, a guide, an
  example, a script. Nothing in `lib/` but what a task finds wrong.
- **The chain.** The ownership of the package on Hex, which only `patatoid`
  can grant, comes before the settings of §3.5, and they before the first
  tag. Every other task can be done without it.
- **Failure.** §3.7. If the ownership is refused, the package's name
  changes, and with it §3.5, the README and the guide of §3.3: the
  maintainer decides, and this plan is revised.
- **Flags.** The requirements of 1.0 do not change: the `publish` job runs
  on OTP 29 for the exchange, which is not a requirement of the users. No
  development tool reaches `lib/`.

## 5. Tests

- The job of §3.2, on every push: the package's contents, and the example
  and the new project on the unpacked package.
- The job of §3.3: a project of 0.3.0 upgraded to the package, its records
  read back.
- A rehearsal of `release.yml` on `master` before each tag, and `installed`
  after it.
- The version script, run in `prepare` and by the maintainer.

## 6. Checks

Each task passes, on the newest toolchain, `mix format --check-formatted`,
`mix compile --warnings-as-errors` in `:dev`, `:test` and `:prod`,
`mix test`, `mix credo --strict`, `mix dialyzer`, `mix docs
--warnings-as-errors`, and CI with its lowest job. A task that changes a
workflow says which run of it proves the change. Each task adds its lines to
`CHANGELOG.md`.

## 7. Open questions

- **The ownership** of `ecto3_mnesia` on Hex: asked, not granted. 6.5 and
  6.6 wait for it.
- **Staged publishing** of a package that exists: the page of Workload
  Identity says that what a workload identity publishes waits for approval
  when it is on; whether it is on for `ecto3_mnesia` is seen in its settings
  (6.5).
- **0.3.0 on Elixir 1.15 and OTP 25**: if it does not build there, the job
  of §3.3 runs its first step on the newest toolchain 0.3.0 builds on, and
  its second on Elixir 1.15.

## 8. Tasks

Workstream 6, milestone `v1 3: 1.0.0 on Hex`, each a sub-issue of #14.

| Task | Outcome | Requires |
|---|---|---|
| 6.1 | The package links to GitHub and is what CI tries: its contents checked, the example and a new project run on it | — |
| 6.2 | A guide takes an application from 0.3 to 1.0, and a CI job upgrades a project that 0.3.0 from Hex wrote | 6.1 |
| 6.3 | A tag `v*` publishes the package and HexDocs without a stored key, then installs it; a run by hand rehearses | 6.1, 6.4 |
| 6.4 | The version is the same in `mix.exs`, the CHANGELOG and the tag, checked by a script | — |
| 6.5 | Hex and GitHub are set for publishing without a key: ownership, two-factor, workload identity, environment `hex` | 6.3 |
| 6.6 | `1.0.0-rc.1`, then 1.0.0, are on Hex and HexDocs, installed by the release workflow | 6.2, 6.3, 6.4, 6.5 |

6.1 and 6.4 can start at once; 6.2 after 6.1, and 6.3 after both, in
parallel with 6.2. 6.5 needs
the ownership, from outside the repository, and its Acceptance needs the
maintainer. A skill for the workstream comes with the issues.
