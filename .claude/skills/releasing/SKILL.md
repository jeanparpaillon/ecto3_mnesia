---
name: releasing
description: Use when working on a workstream 6 task (Releasing) in ecto3_mnesia - the Hex package (mix hex.build --unpack, files:, links to GitHub, @version and source_ref), CI trying the unpacked package with examples/blog and a new project, the version script comparing mix.exs, the top entry of CHANGELOG.md and the tag, the guide from 0.3 to 1.0 (guides/upgrading.md) and examples/upgrade, a project on 0.3.0 from Hex with mix mnesia.migrate upgraded in CI, release.yml (ci via workflow_call, prepare, publish, installed, a rehearsal by workflow_dispatch), publishing without a stored key (Hex Workload Identity, id-token write, environment hex, Hex 2.6.0, OTP 27+), the Hex ownership of the package, staged publishing, 1.0.0-rc.1 and 1.0.0. Tasks 6.1 to 6.6, feature #14.
---

# Workstream 6 — Releasing

1.0.0 is installed from Hex in a new project, a tag publishes it, and an
application on 0.3 has a way to it. Feature
[#14](https://github.com/jeanparpaillon/ecto3_mnesia/issues/14) of the story
[#9](https://github.com/jeanparpaillon/ecto3_mnesia/issues/9), milestone
`v1 3: 1.0.0 on Hex`.

## Read first

| What | Where |
|---|---|
| The task | `task("6.<n>", project: "ecto3_mnesia")` of the-loop, or `gh issue view <n> -R jeanparpaillon/ecto3_mnesia`; before it is filed, `docs/issues/6_*.md` |
| What comes next | `tasks(project: "ecto3_mnesia", workstream: "6", state: "unblocked")` |
| The design | `docs/releasing.md`: what is known (§2), the package (§3.1, §3.2), the upgrade (§3.3), the workflow (§3.4), publishing without a key (§3.5), versions (§3.6), failures (§3.7), tasks (§8) |
| The prior art | erlang-dbus's `docs/releasing.md` and `.github/workflows/release.yml`, the same design for rebar3 |
| Hex | [hex.pm/docs/workload-identity](https://hex.pm/docs/workload-identity), [hex.pm/docs/publish](https://hex.pm/docs/publish), `mix help hex.build`, `mix help hex.publish` |
| What CI does today | `.github/workflows/ci.yml`, its jobs "a new project depends on it" and "examples/blog migrates, runs and rolls back" |

Tasks 6.1 to 6.6. Whether one is open or done, ask `task`; this file never
says. **The code wins over the plan** once a task is merged.

## Decided, not to reopen

- A tag `v<version>` publishes; a run started by hand rehearses, and never
  publishes. Nobody approves after the tag.
- No Hex key is stored: Workload Identity, in the `publish` job alone, with
  `environment: hex`.
- The version is written in `mix.exs` (`@version`), not taken from git.
- CI tries the unpacked package on every push, not only at a release.
- `1.0.0-rc.1` before 1.0.0.
- The upgrade from 0.3 is proved by a project that 0.3.0 from Hex wrote, not
  by tables made "as 0.3 did".
- The requirements of 1.0 do not change (Ecto 3.11, Elixir 1.15, OTP 25):
  the `publish` job's OTP 29 is not one of them.
- Out: a package under another name, unless the ownership is refused and
  the maintainer decides it.

## Easy to break

- **The ownership of the package on Hex is `patatoid`'s** until it is
  granted: 6.5 and 6.6 wait for it. Ask hex.pm
  (`https://hex.pm/api/packages/ecto3_mnesia/owners`), do not assume.
- **`HEX_API_KEY` must not be set** in the `publish` job, or the Hex client
  uses it instead of the exchange.
- **The exchange needs Hex 2.6.0 and OTP 27 in the job**: install the
  client with `mix local.hex --force`; the runner's is not the one to trust.
- **A rehearsal does not try the exchange**: `mix hex.publish --dry-run`
  authenticates nothing, with the latest client (Hex 2.5 asks for a user,
  and fails without one: `prepare` runs `mix local.hex --force` too). The
  first tag is the test.
- **A rehearsal of `master` fails in `prepare` while the CHANGELOG starts
  with `[tbd]`**: deliberate, `mix check_version` runs on every run. Rehearse
  `master` after 6.6 gives the entry its version.
- **A version is final after an hour**: revert within it, retire after;
  never publish other contents under a number already used.
- **`~> 1.0` does not find a candidate**: `installed` uses `== <version>`,
  and `~> <major>.<minor>` for a version that is not a candidate.
- **ex_doc is a `:dev` dependency**, and `mix` defaults to `:dev` here
  (`cli/0` of `mix.exs`): `mix docs` and `mix hex.publish` build the
  documentation there. `:dev` also compiles `test/benchmark`, which
  `filter_modules` keeps off HexDocs and `files:` out of the package.
- **`test/docs_test.exs` reads `examples/blog` and
  `examples/upgrade/{before,after}`**: a block of a page that is in neither
  follows `<!-- not in the examples: <reason> -->`.
- **The example's dependency line is not quoted by a guide**: a change of
  it changes no page, but a comment says why it reads an environment
  variable (6.1).
- **`[tbd]` is not a version**: `mix check_version` fails on it, so it
  fails on `master` until 6.6 gives the entry its version. Do not run it in
  `ci.yml`.
- **Before a tag, every check of the repository** passes on the commit
  tagged: a run uses the workflow of that commit.

## Order and checks

6.1 and 6.4 first, at once; 6.2 after 6.1; 6.3 after 6.1 and 6.4, beside
6.2; 6.5 after 6.3 and the ownership; 6.6 last.

Before a task is done, on the newest toolchain: `mix format
--check-formatted`, `mix compile --warnings-as-errors` in `:dev`, `:test`
and `:prod`, `mix test`, `mix credo --strict`, `mix dialyzer`, `mix docs
--warnings-as-errors`, and CI with its lowest job. A task that changes a
workflow names the run that proves it. Each task adds its lines to
`CHANGELOG.md`.

Start a task by assigning it
(`gh issue edit <n> -R jeanparpaillon/ecto3_mnesia --add-assignee @me`) and
moving its card to In progress on board 17; the commit that finishes it ends
with `Closes #<n>`, an earlier one says `Part of #<n>`. A task whose
Acceptance needs the maintainer (6.5, 6.6) closes on their yes.

## When the workstream is done

`docs/releasing.md` stays, cut to what explains the release (§2, §3), its
tasks and open questions gone, as the record of how a version is published.
This skill is removed (6.6).
