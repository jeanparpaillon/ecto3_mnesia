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
were not in the benchmark; 3.1 added them, and §4 gives the factor of every
kind.

## 3. Where the time goes

Profiled with `tprof` (`call_time`, every process), Ecto 3.15.

### By key: Ecto's own cost

Of 54 µs profiled per `Repo.get`, `Query.Get` and `Ecto.Adapters.Mnesia`
take 3.4 µs. The rest is Ecto (`Ecto.Query.Planner` ~9 µs, the query cache in
ETS, loading: `Ecto.Type`, `Ecto.Repo.Queryable`, `Calendar.ISO` for the
timestamps) and the Mnesia transaction both sides pay. Unprofiled, Ecto adds
**~5 µs per query**: a fixed cost the adapter cannot remove, and the floor of
every factor below.

Measured by 3.6: Ecto also loads each row, **~2 µs a row** for the schema of
the benchmark (`Ecto.Type`, the timestamps), where the reference's
`Record.to_schema/2` takes 0.26 µs. Of the 57 µs of an `in ^list` of 10
values on an indexed field, unprofiled: Ecto's planner 2.4, the adapter's
`prepare/2` 3.4, its read in the transaction 31.5 (the reference's is 27.3),
and Ecto loading the 10 rows ~20.

### A query that Ecto does not cache is prepared at each execution

Ecto does not cache a query with `in ^list`: its SQL depends on the length
of the list, and the planner marks it so
([`Ecto.Query.Planner.cast_and_merge_params/5`](https://github.com/elixir-ecto/ecto/blob/v3.15.0/lib/ecto/query/planner.ex#L1106-L1126)).
`prepare/2` then runs at each execution, a preload's `in ^ids` included: a
trace counts one call per execution, none for `Repo.get_by`. It took 7.8 µs
after 3.4, of which 3.9 in `Source.new/1`, which built the Erlang variables
that only QLC reads, and 2.9 in `Query.MatchSpec.build/1`; 3.4 µs after 3.6.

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
  (`element(N, X) == V`) scanned as well, which is why `qlc.get.id` was
  slower than `ecto.get.id`. 3.1 kept QLC by hand for the join only, written
  with `=:=`
  ([`test/benchmark/qlc_queries.erl`](../test/benchmark/qlc_queries.erl)):
  its `qlc:info/1` reads the outer source with `mnesia:read` and the inner one
  with `mnesia:index_read`.

### Through QLC: a filter that is not a match specification, row by row

Measured by 3.1, on 1000 rows. QLC turns a filter on one generator, such as
`==` with a parameter, into a match specification, which Mnesia runs. What it
cannot turn into one is called for every row, and, the handle coming from
`erl_eval`, interpreted: `lists:member/2` for `in ^list`, and the condition
between the two generators of a join, for every pair. `orddict` (the
bindings of `erl_eval`) takes 75 % of an `in ^list` of 10 values on an
indexed field, 138 ms a query, and 62 % of a join on the key, 82 ms; nothing
of either is Ecto's.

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
- **Decided:** a single-source query does not go through QLC, nor does an
  inner join (§5.3). QLC remains for the other joins, which it reads as inner
  ones.
- **Decided:** nothing is interpreted or transformed at execution. What
  depends on the query's shape is built in `prepare/2`; execution only
  substitutes parameters into data.
- **Decided:** equality on a field is `=:=`. Ecto has dumped each parameter to
  its field's type before the adapter sees it, so `1 == 1.0` cannot arise
  between a field and its parameter; it is what lets an index be used.
- **Decided:** no test compares two durations. Correctness stays with the
  test suite, the factor with the benchmark (issue #7).
- **Decided — the target.** From §2 and §3, with Ecto's ~5 µs as the floor:
  the reference's time plus 5 µs, over the reference's. For a kind that
  returns or writes several rows, or builds a changeset, Ecto costs more than
  that, and the floor is a lower bound.

  | Kind | today | floor | target |
  |---|---:|---:|---:|
  | by key | ×1.5 | ×1.6 | ×2 |
  | by indexed field (one row) | ×56 | ×1.5 | ×2 |
  | scan, no index | ×18 to ×23 | ×1.2 | ×1.5 |
  | `in ^list` on an indexed field (a preload) | ×3 500 | ×1.7 | ×2.5 |
  | `order_by` + `limit` | ×8.4 | ×1.2 | ×2 |
  | join | ×4 300 | ×1.3 | ×5 |
  | `Repo.update` / `Repo.delete` by key | ×259 / ×181 | ×1.3 / ×1.2 | ×3 |
  | `update_all` / `delete_all` | ×30 / ×23 | ×1.2 | ×2 |

  "today" is `mix benchmark` after 3.1, Ecto 3.15.0 on OTP 29.0.3, 1000 rows,
  the kinds of §5.1. The floors of the first three rows are from §2; by key,
  Ecto still adds 5 µs to the reference's 9.7. No target is below its floor.
  `in ^list` and `order_by` + `limit` return 10 rows: with Ecto's ~2 µs a
  row (§3), their floor is about ×1.7 and ×1.2, measured by 3.6. The
  target of `in ^list`, ×2 until then, is ×2.5 since: ×2 was within the
  noise of a run above that floor (#7).
- **Decided — writes are in scope.** `Repo.update` and `Repo.delete` are not
  queries, but the cause and the fix are the same (§5.2).
- **Decided — joins (§5.3):** in Elixir, over the reads of §5.2. 3.1
  measured a join at ×4 300, the condition between the sources interpreted
  for every pair (§3); 3.4 brought it to ×1.4.

## 5. Design

### 5.1 The benchmark

One scenario per kind of §4's table, each beside its hand-written Mnesia
equivalent, on the same data. It prints the factor of each kind, Ecto over
Mnesia, and keeps its run: Benchee's `save:` with a tag (the commit), and
`load:` to compare a run with a kept one. The HTML formatter does not open a
browser. A kind through Ecto and its reference run one after the other,
so that the two are measured in the same state of the VM: run as a map of
jobs, every kind through Ecto ran first, and a query of 10 rows read ×1.8
alone and up to ×2.5 among the others (3.6).

Fixed on the way: the scenario `ecto.get.string.idx` runs
`Queries.ecto_get_int_idx/1`
([benchmark.ex#L64](https://github.com/jeanparpaillon/ecto3_mnesia/blob/44d43d9549ebba4014cf7d29d3affdb8ae5f1fcb/lib/mix/tasks/benchmark.ex#L64)),
and `mix profile` calls `Queries.get_int_idx/1`, which does not exist
([profile.ex#L38](https://github.com/jeanparpaillon/ecto3_mnesia/blob/44d43d9549ebba4014cf7d29d3affdb8ae5f1fcb/lib/mix/tasks/profile.ex#L38)).
`mix profile <kind>` profiles one kind and prints the time per module, the
breakdown of §3. OTP 25 is supported (workstream 1), so it uses `eprof`,
and `tprof` where OTP has it.

Both tasks live where 1.1 moves them, `test/benchmark/`, and run in this
repository only:

```sh
mix benchmark [KIND...] [--rows N] [--batch N] [--time S] [--load TAG]...
mix profile KIND [--reference]
```

The kinds, each `ecto.<kind>` beside `mnesia.<kind>`, or `qlc.join`:
`get.id`; `get.int.idx` and `get.string.idx`; `get.int.non.idx` and
`get.string.non.idx`; `in.idx`, 10 values; `order.limit`, a range on a
field without an index sorted by it, 10 rows; `join`, by key on the outer
source and by an indexed field on the inner one; `update`, `delete`,
`update_all` and `delete_all`, one row. A sample is 100 queries on 1000
rows, each query checks its answer, and the rows a kind deletes are written
back between samples, untimed. A run is saved in
`benchmarks/runs/<commit>.benchee`; `--load <commit>` adds it to the factors.

### 5.2 Single-source queries: match specifications

A query with one source, the reads of `update/6` and `delete/4` included,
becomes a match specification built in `prepare/2`: the head is the record
pattern of the source, the guards come from the `wheres`, the body is the
whole record. The rows are sorted, cut by `offset` and `limit`, then reduced
to the selected fields, so that `order_by` may name a field that is not
selected. A parameter is a placeholder in the guards, replaced at
execution by `{:const, value}`, never by the bare value: a tuple or an atom
such as `:"$1"` would be read as match-specification syntax. (The branch
`matchspec`, 2021, substituted bare values and built the specification at
each execution; it is read for ideas, not merged.)

The access path is chosen in `prepare/2`, from the `wheres`:

| `wheres` contain | execution |
|---|---|
| `==` or `in` on the key | `:mnesia.read/3` for each value, then `:ets.match_spec_run/2` with the rest |
| `==` or `in` on an indexed attribute | `:mnesia.index_read/3` for each value, then `match_spec_run` |
| anything else | `:mnesia.select/2` |

Only a condition every row must meet chooses a path: one under an `or`, or
an `or_where`, does not. This is the plan QLC itself makes with `=:=` (§3),
without QLC. `Query.Get` is gone: it was the first row of the table. `order_by`, `offset` and `limit` apply to
the resulting list, in Elixir, with no cursor process.

### 5.3 Joins

QLC built without `erl_eval` was the other choice: its handle is the result
of a parse transform, which binds the parameters into the code it builds, so
keeping it means building that code per execution, or writing the join's
loop by hand. That loop is what `Query.MatchSpec` does, for an inner join or
a cross join, with nothing to interpret.

The first source is read as in §5.2, by the conditions of the `wheres` on it
alone that every row must meet. A row is then the tuple of a record of each
source, and each joined source adds its records to each row in turn, in the
order of the joins. How, is chosen from the `on` when the query is prepared,
and recorded in `%Query{join_paths: …}`:

| The `on` holds, between the source and an earlier one | Read |
|---|---|
| `==` on its key | `:mnesia.read/3`, per row |
| `==` on an indexed attribute | `:mnesia.index_read/3`, per row |
| `==` on another attribute | the whole table once, grouped by that attribute: a map, whose keys compare as `=:=` |
| no equality | the whole table once, every record for every row |

A match specification over the tuple of records, its variables numbered
across the sources, then checks the `wheres` and every `on`, the equality
read by included. `order_by`, `offset`, `limit` and the fields selected
apply as in §5.2, to a field of any source.

A left join and the other kinds still go through QLC, which reads every join
as an inner one, as it did. Preloads are not joins: Ecto preloads with a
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
| 3.5 | The README states the factor of each kind, measured; the known issue about QLC is removed | 3.2, 3.3, 3.4, 3.6 |
| 3.6 | A query that Ecto does not cache, `in ^list`, is prepared in a few µs; `mix benchmark` runs each kind beside its reference | 3.4 |

3.2 builds on the record layout and the source of task 2.1 of workstream 2,
Migrations ([migrations.md](migrations.md)). 3.4 can run beside 3.2 and 3.3. The feature is done when `mix benchmark`, on
Ecto 3.15, shows every kind within its target.
