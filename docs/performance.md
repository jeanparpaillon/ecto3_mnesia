# Query speed

How a query through Ecto comes within a measured factor of the same read
written with Mnesia by hand. It is the design of feature
[#7](https://github.com/jeanparpaillon/ecto3_mnesia/issues/7), part of the
story [#9](https://github.com/jeanparpaillon/ecto3_mnesia/issues/9), milestone
`v1 2: Complete and fast`.

Lines of code are cited at commit
[`44d43d9`](https://github.com/jeanparpaillon/ecto3_mnesia/tree/44d43d9549ebba4014cf7d29d3affdb8ae5f1fcb),
the state this plan was written against.

## 1. Goal

Each kind of query the adapter supports costs a known, small factor more
through Ecto than by hand, `mix benchmark` shows it, and the README says
which.

Out of scope: the features of queries that are missing (fragments,
`many_to_many`, sorting by several fields, deeper joins), and the Ecto range
itself ([`ecto-versions.md`](ecto-versions.md), workstream 1).

## 2. Measured

OTP 29.0.3, Elixir 1.20.2, a `disc_copies` `ordered_set` of 1000 rows, two
indexed attributes. Time **per query**, averaged over runs of 100 lookups
(Benchee, 3 s per scenario). "mnesia" is the hand-written read the benchmark
already has: `:mnesia.read`, `index_read` or `match_object` inside
`Repo.transaction/1`, then `Record.to_schema/2`.

| Kind | mnesia | Ecto 3.15.0 | factor | Ecto 3.10.3 | factor |
|---|---:|---:|---:|---:|---:|
| by key (`Repo.get`) | 7.9 µs | 12.7 µs | ×1.6 | 14.5 µs | ×2.0 |
| by indexed integer (`get_by`) | 9.4 µs | 690 µs | ×73 | 706 µs | ×74 |
| by indexed string | 10.6 µs | 752 µs | ×71 | 750 µs | ×71 |
| by integer, no index (scan) | 22.9 µs | 690 µs | ×30 | 727 µs | ×30 |
| by string, no index (scan) | 30.2 µs | 711 µs | ×24 | 733 µs | ×25 |
| `Repo.update` by key, vs read + write | 13.6 µs | 3 530 µs | ×260 | | |

The figure of the issue ("x2 by key, up to x50 through QLC") is confirmed by
key, and is worse through QLC. Every query through QLC costs ~0.7 ms
**whatever it reads**: a fixed cost, not the scan.

Joins, preloads, `order_by`, `limit`/`offset`, `update_all` and `delete_all`
are not in the benchmark today; their factor is not known yet.

## 3. Where the time goes

Profiled with `tprof` (`call_time`, every process), Ecto 3.15.

### By key: Ecto's own cost

Of 54 µs profiled per `Repo.get`, `Query.Get` and `Ecto.Adapters.Mnesia`
take 3.4 µs. The rest is Ecto (`Ecto.Query.Planner` ~9 µs, the query cache in
ETS, loading: `Ecto.Type`, `Ecto.Repo.Queryable`, `Calendar.ISO` for the
timestamps) and the Mnesia transaction both sides pay. Unprofiled, Ecto adds
**~5 µs per query**: a fixed cost the adapter cannot remove, and the floor of
every factor below.

### Through QLC: the query is interpreted at every execution

`prepare/2` is cached by Ecto and runs once. But the function it returns,
[`Qlc.build_query/4`](https://github.com/jeanparpaillon/ecto3_mnesia/blob/44d43d9549ebba4014cf7d29d3affdb8ae5f1fcb/lib/ecto/adapters/mnesia/query/qlc.ex#L108-L115),
runs `:erl_eval.exprs/2` on the transformed QLC handle at each execution, to
bind the parameters. `erl_eval` lints every `fun` it builds
(`erl_lint:used_vars`), and the handle holds the query's abstract code: 85 %
of the time is `erl_lint`, `orddict`, `erl_anno` and `erl_parse`.

Two smaller costs on the same path:

- `:qlc.cursor/1`
  ([qlc.ex#L65](https://github.com/jeanparpaillon/ecto3_mnesia/blob/44d43d9549ebba4014cf7d29d3affdb8ae5f1fcb/lib/ecto/adapters/mnesia/query/qlc.ex#L65))
  spawns a process per query.
- **No index is ever used.** Ecto's `==` becomes `==` in the QLC, and QLC
  turns only `=:=` on the key or an indexed attribute into `mnesia:read` or
  `mnesia:index_read`; with `==` it traverses the table with `select`.
  Verified with `qlc:info/1` on the handle the adapter builds for
  `where: s.indexed_int_field == ^5`. The hand-written QLC of the benchmark
  ([`src/qlc_queries.erl`](../src/qlc_queries.erl), `element(N, X) == V`)
  scans as well, which is why `qlc.get.id` is slower than `ecto.get.id`.

### Writes: the parse transform at every call

`update/6` and `delete/4` of `Ecto.Adapter.Schema`
([mnesia.ex#L200-L203](https://github.com/jeanparpaillon/ecto3_mnesia/blob/44d43d9549ebba4014cf7d29d3affdb8ae5f1fcb/lib/ecto/adapters/mnesia.ex#L200-L203),
[#L250-L253](https://github.com/jeanparpaillon/ecto3_mnesia/blob/44d43d9549ebba4014cf7d29d3affdb8ae5f1fcb/lib/ecto/adapters/mnesia.ex#L250-L253))
call `Qlc.query/3` themselves, outside Ecto's cache: each `Repo.update` and
`Repo.delete` runs `qlc_pt:transform_expression/2` and then `erl_eval`, to
read one record by its key.

### Found on the way: not speed, but they change what is measured

- **A query without `limit` stops after 10 rows.**
  [`unbind_limit(nil, _)` returns `10`](https://github.com/jeanparpaillon/ecto3_mnesia/blob/44d43d9549ebba4014cf7d29d3affdb8ae5f1fcb/lib/ecto/adapters/mnesia/query/qlc.ex#L126),
  and `answers/2` stops there: on 25 rows, `Repo.all(Schema)` returns 10,
  and `update_all` and `delete_all` each touch 10 and leave 15, on Ecto 3.10
  and 3.15. No test inserts more than 10 rows. `Repo.stream/2` always fails
  (`stream/5` matches only `{:nocache, _}`). Both are task 1.5 of workstream
  1 ([ecto-versions.md](ecto-versions.md)): a benchmark of a whole table, or
  of `update_all`, means nothing until it is fixed.
- `Repo.aggregate/3` crashes in `qlc_pt` (`CaseClauseError` in `lc_loc/2`):
  aggregates are not supported, and the README does not say so.

## 4. Decisions

- **Decided:** the reference is the hand-written Mnesia read of the
  benchmark, inside a transaction, records turned into structs. QLC by hand
  stays a reference for joins only, written with `=:=` so that it uses the
  index as a developer's own QLC would.
- **Decided:** a single-source query does not go through QLC. QLC remains for
  explicit `join`s until §5.3 is measured.
- **Decided:** nothing is interpreted or transformed at execution. What
  depends on the query's shape is built in `prepare/2`; execution only
  substitutes parameters into data.
- **Decided:** equality on a field is `=:=`. Ecto has dumped each parameter to
  its field's type before the adapter sees it, so `1 == 1.0` cannot arise
  between a field and its parameter; it is what lets an index be used.
- **Decided:** no test compares two durations. Correctness stays with the
  test suite, the factor with the benchmark (issue #7).
- **Decided — the target.** From §2 and §3, with Ecto's ~5 µs as the floor:

  | Kind | today | floor | target |
  |---|---:|---:|---:|
  | by key | ×1.6 | ×1.6 | ×2 |
  | by indexed field (one row) | ×73 | ×1.5 | ×2 |
  | scan, no index | ×30 | ×1.2 | ×1.5 |
  | `in ^list` on an indexed field (a preload) | not measured | | ×2 |
  | `order_by` + `limit` | not measured | | ×2 |
  | join | not measured | | ×5 |
  | `Repo.update` / `Repo.delete` by key | ×260 | | ×3 |
  | `update_all` / `delete_all` | not measured | | ×2 |

  For the kinds not measured yet, 3.1 writes today's factor and the floor in
  this table. A target that turns out below its floor goes back to the
  maintainer; it is not changed in a pull request.
- **Decided — writes are in scope.** `Repo.update` and `Repo.delete` are not
  queries, but the cause and the fix are the same (§5.2).
- **Open — joins (§5.3).** Keep QLC, built without `erl_eval`, or join in
  Elixir over single-source reads. Decided once 3.1 measures a join.

## 5. Design

### 5.1 The benchmark

One scenario per kind of §4's table, each beside its hand-written Mnesia
equivalent, on the same data. It prints the factor of each kind, Ecto over
Mnesia, and keeps its run: Benchee's `save:` with a tag (the commit), and
`load:` to compare a run with a kept one. The HTML formatter does not open a
browser.

Fixed on the way: the scenario `ecto.get.string.idx` runs
`Queries.ecto_get_int_idx/1`
([benchmark.ex#L64](https://github.com/jeanparpaillon/ecto3_mnesia/blob/44d43d9549ebba4014cf7d29d3affdb8ae5f1fcb/lib/mix/tasks/benchmark.ex#L64)),
and `mix profile` calls `Queries.get_int_idx/1`, which does not exist
([profile.ex#L38](https://github.com/jeanparpaillon/ecto3_mnesia/blob/44d43d9549ebba4014cf7d29d3affdb8ae5f1fcb/lib/mix/tasks/profile.ex#L38)).
`mix profile <kind>` profiles one kind and prints the time per module, the
breakdown of §3. OTP 25 is supported (workstream 1), so it uses `eprof`,
and `tprof` where OTP has it.

Both tasks live where 1.1 moves them.

### 5.2 Single-source queries: match specifications

A query with one source, the reads of `update/6` and `delete/4` included,
becomes a match specification built in `prepare/2`: the head is the record
pattern of the source, the guards come from the `wheres`, the body is the
selected fields. A parameter is a placeholder in the guards, replaced at
execution by `{:const, value}`, never by the bare value: a tuple or an atom
such as `:"$1"` would be read as match-specification syntax. (The branch
`matchspec`, 2021, substituted bare values and built the specification at
each execution; it is read for ideas, not merged.)

The access path is chosen in `prepare/2`, from the `wheres`:

| `wheres` contain | execution |
|---|---|
| `==` on the key | `:mnesia.read/3`, then `:ets.match_spec_run/2` with the rest |
| `==` or `in` on an indexed attribute | `:mnesia.index_read/3` for each value, then `match_spec_run` |
| anything else | `:mnesia.select/2` |

This is the plan QLC itself makes with `=:=` (§3), without QLC. `Query.Get`
becomes the first row of the table. `order_by`, `offset` and `limit` apply to
the resulting list, in Elixir, with no cursor process.

### 5.3 Joins

Decided after 3.1 measures them. Either the QLC handle is built so that
parameters are passed to it rather than bound by `erl_eval` (and evaluated
with `:qlc.e/1`, no cursor), or each source is read with §5.2 and joined in
Elixir, using `index_read` on the inner source when the join field is its key
or an indexed attribute. Preloads are not joins: Ecto preloads with a
single-source `in ^ids` query, which §5.2 covers.

## 6. Checks

Each task passes `mix compile --warnings-as-errors`, `mix test`,
`mix format --check-formatted`, `mix credo --strict` and `mix dialyzer`, and
the CI of workstream 1. A task of §5.2 or §5.3 adds tests of what it changes
(the access path chosen, a parameter that looks like match-specification
syntax, more than 10 rows), and states its factor from `mix benchmark` in its
pull request: before, after, and the target.

## 7. Tasks

Workstream 3 — Query speed, repository ecto3_mnesia.

| Task | Outcome | Requires |
|---|---|---|
| 3.1 | `mix benchmark` measures each kind of query against Mnesia, prints the factor, keeps and compares runs; `mix profile <kind>` works; today's factor and the floor of the kinds not yet measured are written in §4 | 1.1, 1.2, 1.5 |
| 3.2 | Single-source queries are match specifications built in `prepare/2`, using the key or an index when the `wheres` allow it; no `erl_eval`, no cursor | 3.1, 1.3, 2.1 |
| 3.3 | `Repo.update`, `Repo.delete`, `update_all` and `delete_all` read through 3.2: no parse transform at run time | 3.2 |
| 3.4 | Joins within their target, by the design 3.1 decides (§5.3) | 3.1 |
| 3.5 | The README states the factor of each kind, measured; the known issue about QLC is removed | 3.2, 3.3, 3.4 |

3.2 builds on the record layout and the source of task 2.1 of workstream 2,
Migrations ([migrations.md](migrations.md)). 3.4 can run beside 3.2 and 3.3. The feature is done when `mix benchmark`, on
Ecto 3.15, shows every kind within its target.
