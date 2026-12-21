---
name: current-ecto
description: Use when working on a workstream 1 task (Current Ecto) in ecto3_mnesia - the Ecto requirement ~> 3.11 and Elixir ~> 1.15, compiling the package as a dependency (mix benchmark and mix profile out of lib/, credo and Benchee dev-only), nil in the loaders and dumpers of Ecto.Adapters.Mnesia.Type, Ecto.Query.ByExpr in Qlc.sort/3 and has_many preloads, Ecto.Adapter.Schema.delete/5 with returning (issue #8), x in ^list in Qlc, aborted Mnesia transactions that become empty results or stale errors, Ecto.Adapters.Mnesia.Error, the cap of 10 rows of a query without a limit in Qlc.answers/2 (Repo.all, update_all, delete_all) and Repo.stream/2 failing in stream/5, and the CI matrix of the lowest and newest Ecto/Elixir/OTP. Tasks 1.1 to 1.5, feature #10.
---

# Workstream 1 — Current Ecto

ecto3_mnesia follows Ecto from 3.11 to the newest release, and a query it
cannot run raises. Feature
[#10](https://github.com/jeanparpaillon/ecto3_mnesia/issues/10) of the story
[#9](https://github.com/jeanparpaillon/ecto3_mnesia/issues/9), milestone
`v1 1: MVP`.

## Read first

| What | Where |
|---|---|
| The task | `gh issue view <n> -R jeanparpaillon/ecto3_mnesia`; before it is filed, `docs/issues/1_*.md` |
| The design | `docs/ecto-versions.md`: what breaks and why (§2), decisions (§3), design (§4), checks (§5), tasks (§6) |
| The callbacks | `deps/ecto/lib/ecto/adapter*.ex` of the Ecto in the lock, and its `CHANGELOG.md`, sections "Adapter changes" |

Tasks: 1.1 (compiles as a dependency), 1.2 (suite on Ecto 3.11 and 3.15,
closes #8), 1.3 (failures raise), 1.4 (CI), 1.5 (every row, not 10; `Repo.stream/2`).
Whether one is open or done, ask
`gh`; this file never says. **The code wins over the plan** once a task is
merged.

## Decided, not to reopen

- Ecto `~> 3.11`, Elixir `~> 1.15`, OTP 25 and later.
- One code base for the whole range. A difference between Ecto versions is
  matched on its shape (a sort expression is any struct with `expr`), not
  on `Version.compare/2`.
- `delete/5` only, honouring `returning` from the record read before the
  delete, both in one transaction.
- A failure raises: an exception inside the transaction is raised again as
  it was; any other abort raises `Ecto.Adapters.Mnesia.Error` (`reason`
  field). Only "no row matched" is `{:error, :stale}`, only a constraint is
  `{:invalid, constraints}`.
- `mix benchmark` and `mix profile` live in a dev/test-only path: they run
  in this repository and never ship.
- CI tests the lowest (Ecto 3.11, Elixir 1.15, OTP 25) and the newest (Ecto
  3.15, Elixir 1.20, OTP 29); the published requirement stays `~> 3.11`
  whatever the lowest job does to resolve 3.11.
- Out: migrations (#11), speed (#7), `many_to_many`, sorting by several
  fields, fragments. The 3 skipped tests are those, and stay skipped.

## Easy to break

- **A green suite on the lock proves only the Ecto in the lock.** Before
  calling 1.2 or 1.3 done, run the suite on Ecto 3.11 too: change the
  requirement and `mix deps.update ecto` on a copy, or with the change
  reverted before the commit.
- **A test with 10 rows or fewer proves nothing about a query without a
  limit.** Until 1.5 is merged, such a query stops at 10, and `update_all`
  and `delete_all` touch at most 10 rows. Insert more than 10 and count.
- **An empty result is not a pass.** Until 1.3 is merged, an exception in a
  query reads as `[]`: a test that expects no rows proves nothing about a
  query that crashed. Prefer asserting on rows that must be there.
- **`MIX_ENV=prod mix compile` is the build users get.** Anything in `lib/`
  that needs a dev or test dependency breaks every application that depends
  on the adapter; `mix test` does not show it.
- **Mnesia nests transactions.** `Repo.transaction/2` is an outer
  `:mnesia.transaction/1`, and the adapter opens inner ones: an abort inside
  must still reach the caller and roll the outer one back (1.3 tests it).
- **`Type` loaders run on every read.** A clause added there is on the hot
  path of every query (#7 measures it).
- Every `rescue` in `lib/ecto/adapters/mnesia.ex` is suspect after 1.3:
  `grep -n rescue lib/` rather than trusting a list.

## Order and checks

1.1, 1.2 and 1.5 in parallel, then 1.3 (after 1.2), and 1.4 (after 1.1 and
1.2). 1.3 and 1.5 both change `stream/5`: the second rebases.
Each task adds its line to `CHANGELOG.md`.

Before a task is done, on the newest toolchain: `mix compile
--warnings-as-errors`, `mix test`, `mix format --check-formatted`,
`mix credo --strict`, `mix dialyzer`; from 1.4, the CI matrix.

Start a task by assigning it
(`gh issue edit <n> -R jeanparpaillon/ecto3_mnesia --add-assignee @me`); the
commit that finishes it ends with `Closes #<n>`, an earlier one says
`Part of #<n>`.

## When the workstream is done

`docs/ecto-versions.md` stays as the record of what 1.0 requires and why,
with §2 cut to what still explains the code and §6 removed. This skill is
removed.
