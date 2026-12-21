---
name: query-speed
description: Use when working on a workstream 3 task (Query speed) in ecto3_mnesia - mix benchmark and mix profile, the factor of a query through Ecto over plain Mnesia and its target, Query.Qlc and the erl_eval of its handle at each execution, :qlc.cursor, QLC that uses an index only on =:=, match specifications built in prepare/2 with {:const, value} parameters, :mnesia.read/index_read/select and :ets.match_spec_run as access paths, Query.Get and Query.select_impl/1, update/6 and delete/4 calling Qlc.query/3 and qlc_pt at each call, update_all, delete_all, joins on QLC or in Elixir. Tasks 3.1 to 3.5, feature #7.
---

# Workstream 3 — Query speed

A query through Ecto costs a known, small factor more than the same read
written with Mnesia, and `mix benchmark` shows it. Feature
[#7](https://github.com/jeanparpaillon/ecto3_mnesia/issues/7) of the story
[#9](https://github.com/jeanparpaillon/ecto3_mnesia/issues/9), milestone
`v1 2: Complete and fast`.

## Read first

| What | Where |
|---|---|
| The task | `gh issue view <n> -R jeanparpaillon/ecto3_mnesia`; before it is filed, `docs/issues/3_*.md` |
| The design | `docs/performance.md`: measured (§2), where the time goes (§3), decisions and targets (§4), design (§5), tasks (§7) |
| What workstreams 1 and 2 change under it | `docs/ecto-versions.md`, the `current-ecto` skill; `docs/migrations.md` |

Tasks: 3.1 (benchmark), 3.2 (single source as match specifications), 3.3
(updates and deletes), 3.4 (joins), 3.6 (`prepare/2` of the queries Ecto
does not cache, the benchmark paired), 3.5 (README). Whether one is open or
done, ask `gh`; this file never says. **The code wins over the plan** once a
task is merged.

## Decided, not to reopen

- The reference is the hand-written Mnesia read in a transaction, records
  turned into structs; hand-written QLC with `=:=` for joins only.
- The targets of `docs/performance.md` §4. A target below its floor goes back
  to the maintainer on #7; a pull request does not change it.
- A query with one source does not go through QLC.
- Nothing is interpreted or transformed at execution: what depends on the
  query's shape is built in `prepare/2`.
- Equality on a field is `=:=`: Ecto has dumped each parameter to its field's
  type, and it is what lets a key or an index be used.
- `Repo.update` and `Repo.delete` are in scope.
- No test compares two durations: the factor is the benchmark's, correctness
  the suite's.
- Out: fragments, `many_to_many`, sorting by several fields, deeper joins,
  aggregates. The branch `matchspec` (2021) is read for ideas, not merged.

## Easy to break

- **A value is never put bare in a match specification.** A tuple, a list or
  an atom such as `:"$1"` is read as specification syntax: wrap it as
  `{:const, value}`. The branch `matchspec` got this wrong.
- **`==` scans.** QLC and the access paths of 3.2 use the key or an index
  only for `=:=`; check with `:qlc.info/1`, or by testing which path was
  chosen, not by timing.
- **Ecto caches `prepare/2`, not what `execute/5` does.** Work moved into
  the function `prepare/2` returns still runs at each execution: profile
  `execute`, not only `prepare`.
- **Ecto does not cache a query with `in ^list`**, a preload's included:
  `prepare/2` runs at each execution, and its cost is the query's. So does
  `Source.new/1`, which every query and every write calls.
- **A measure that keeps its results measures the garbage collector.** A
  loop of `:timer.tc` that built a list of 20 000 prepared queries read
  24 µs for a `prepare/2` of 7.8. Discard each result (`Enum.each`).
- **Cap the memory of a profiling run.** `tprof` over many calls, their
  results kept, took the machine into the OOM killer, which killed the
  editor: `systemd-run --user --scope -p MemoryMax=2G -p MemorySwapMax=0 mix …`.
- **`update/6` and `delete/4` are outside Ecto's cache.** They build their
  read at each call; whatever they build must be cheap data.
- **10 rows prove nothing.** Before 1.5 a query without a limit stopped at 10;
  every test of a path inserts more rows than that, and count.
- **The profile lies about size, not about shape.** `tprof` and `eprof`
  multiply times several fold; compare modules within a profile, and take
  factors from `mix benchmark` only.
- OTP 25 is supported (workstream 1): `tprof` needs OTP 27, so `mix profile`
  falls back to `eprof`.

## Order and checks

3.1 first; then 3.2, then 3.3; 3.4 beside them, after 3.1; 3.6 after 3.4; 3.5 last. 3.1
needs 1.1, 1.2 and 1.5 merged; 3.2 needs 1.3, and 2.1 of workstream 2
(Migrations, `docs/migrations.md`), which changes the record layout and
where the source is built.

Before a task is done, on the newest toolchain: `mix compile
--warnings-as-errors`, `mix test`, `mix format --check-formatted`,
`mix credo --strict`, `mix dialyzer`, and the CI of workstream 1. A task of
3.2 to 3.4 gives in its pull request the factor of each kind it touches:
before, after, and the target.

Start a task by assigning it
(`gh issue edit <n> -R jeanparpaillon/ecto3_mnesia --add-assignee @me`); the
commit that finishes it ends with `Closes #<n>`, an earlier one says
`Part of #<n>`.

## When the workstream is done

`docs/performance.md` stays as the record of how queries are run and why,
with §2 and §3 cut to what still explains the code and §7 removed. This
skill is removed (3.5).
