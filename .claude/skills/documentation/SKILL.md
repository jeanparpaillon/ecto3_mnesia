---
name: documentation
description: Use when working on a workstream 5 task (Documentation) in ecto3_mnesia - what is public in 1.0 (Ecto.Adapters.Mnesia and Ecto.Adapters.Mnesia.Error, @moduledoc false on Constraint, Constraint.Proto, Query, Query.Qlc, @doc false on next_id/2 and the Ecto.Adapter callbacks), the moduledoc of the adapter (repository options :nodes, :timeout, :unsupported_ddl, :mnesia :dir, table options, Limitations, Compatibility), mix docs --warnings-as-errors in CI, groups_for_extras, the guides getting-started.md, migrations.md and mnesia.md, the README cut to an introduction, test/docs_test.exs (elixir blocks quoted from examples/blog, GitHub links that resolve), usage-rules.md, the files of the package, mix usage_rules.sync in the dependent job of CI. Tasks 5.1 to 5.4, feature #13.
---

# Workstream 5 — Documentation

A developer and their coding agent learn the adapter from HexDocs and
`usage-rules.md`. Feature
[#13](https://github.com/jeanparpaillon/ecto3_mnesia/issues/13) of the story
[#9](https://github.com/jeanparpaillon/ecto3_mnesia/issues/9), milestone
`v1 3: 1.0.0 on Hex`.

## Read first

| What | Where |
|---|---|
| The task | `task("<n>", project: "ecto3_mnesia")` of the-loop, else `gh issue view <n> -R jeanparpaillon/ecto3_mnesia` |
| What can start | `tasks(project: "ecto3_mnesia", workstream: "5", state: "unblocked")` |
| The design | `docs/documentation.md`: today (§2), prior art (§3), decisions (§4), design per task (§5), open questions (§8), tasks (§9) |
| What the guides describe | `docs/migrations.md` §4 and `docs/schema-changes.md` §3, §4: the rationale stays there, the guides say what a user does |
| The paths of a query | `docs/performance.md` §5 |
| The code of the pages | `examples/blog`, which CI's `example` job runs |
| usage_rules | https://hex.pm/packages/usage_rules, its README: `usage-rules.md` at the root, `files:`, `mix usage_rules.sync` |

Tasks: 5.1 (#35, public API, CI), 5.2 (#36, getting started, `test/docs_test.exs`),
5.3 (#37, migrations and Mnesia guides, README), 5.4 (#38, `usage-rules.md`). Whether
one is open or done, ask `task`; this file never says. **The code wins over
the plan** once a task is merged.

## Decided, not to reopen

- Public in 1.0: `Ecto.Adapters.Mnesia` and `Ecto.Adapters.Mnesia.Error`.
  Every other module is hidden; the callbacks Ecto calls and `next_id/2`
  are `@doc false`.
- The moduledoc of the adapter is the reference: options, table options,
  limitations, compatibility. The guides say how to use it. A fact has one
  home, and the others link to it.
- 1.x promises the two module names, `Error`'s `reason`, the repository and
  table options, the constraint errors of a changeset, and that the data on
  disc of 0.3 and of any earlier 1.x is read. Nothing else.
- Three guides: getting started (with testing, and no sandbox), migrations,
  and "What Mnesia changes". The README is an introduction and stays the
  main page.
- Every ```` ```elixir ```` block of a published page is quoted from
  `examples/blog`. Code that must not run goes in a `text` block. A block
  that cannot be there, such as the dependency line, follows
  `<!-- not in examples/blog: <reason> -->`. Use it only when the example
  cannot hold the code.
- `usage-rules.md`: one file, no sub-rules, a summary of the guides with no
  fact of its own.
- Out: the upgrade guide from 0.3, the package links and publishing (#14).

## Easy to break

- **A relative link of a published page only works to another published
  page.** `docs/` and `examples/` are not on HexDocs. Link them with a
  GitHub URL on `master`, which `test/docs_test.exs` checks. ExDoc checks
  the relative links.
- **Grep the code for an option before documenting it.** `Config.new/1`
  sets `:path`, `:nodes` and the default of `:timeout`; `:timeout` and
  `:unsupported_ddl` are read in `Connection` and `DDL`. Do not trust the list of the design.
- **A visible type that names a hidden one makes ExDoc warn.** Hiding a
  module can move the warning to whoever references it.
- **The example is a project of its own**: whatever a guide quotes must
  still compile, migrate, test and roll back in CI's `example` job. Run it
  locally (`cd examples/blog && mix ecto.create && mix ecto.migrate && mix
  test && mix ecto.rollback --all`) before pushing.
- **ExDoc is a `:dev` dependency**: `mix docs` runs with `MIX_ENV=dev`, and
  not in CI's `test` jobs. `--warnings-as-errors` needs ExDoc 0.36 or later:
  an older one ignores the flag and exits 0.
- **`` `mix benchmark` `` or `` `mix profile` `` inline in a page fails the
  build**: ExDoc links it to a task that `filter_modules` leaves out
  (`test/benchmark`), and `skip_code_autolink_to` does not cover Mix tasks.
  Name them in a block of code.
- **Workstream 4 changes what the guides describe.** `guides/migrations.md`
  was written before 4.3 to 4.6, which update it with what each adds. Read
  the code of `DDL` before trusting a line of it.

## Order and checks

5.1 → 5.2 → 5.3 (after 4.6 too) → 5.4. 5.2 can run beside workstream 4.

Before a task is done:

- `MIX_ENV=dev mix docs --warnings-as-errors` (from 5.1);
- `mix format --check-formatted`, `mix compile --warnings-as-errors` with
  and without ecto_sql, `mix test`, `mix credo --strict` and `mix dialyzer`;
- the example;
- CI with its lowest job.

Each task adds its lines to `CHANGELOG.md`.

Take a task before the first change:
`gh issue edit <n> -R jeanparpaillon/ecto3_mnesia --add-assignee @me`, and
its card In progress on board 17. The commit that finishes it ends with
`Closes #<n>`; an earlier one says `Part of #<n>`.

## When the workstream is done

`docs/documentation.md` loses §2, §8 and §9, and keeps what explains the
rules of the pages: what is public, what 1.x promises, where code is quoted
from. Or it moves to a short section of `CONTRIBUTING.md`, if there is one
by then. `docs/migrations.md` and `docs/schema-changes.md` keep their
rationale only. This skill is removed with 5.4.
