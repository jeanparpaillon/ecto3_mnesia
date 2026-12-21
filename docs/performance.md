# Query speed

How a query through Ecto comes within a measured factor of the same read
written with Mnesia by hand. It is the design of feature
[#7](https://github.com/jeanparpaillon/ecto3_mnesia/issues/7), part of the
story [#9](https://github.com/jeanparpaillon/ecto3_mnesia/issues/9), milestone
`v1 2: Complete and fast`.

## 1. Goal

Each kind of query the adapter supports costs a known, small factor more
through Ecto than by hand, `mix benchmark` shows it, and the README says
which.

Out of scope: the features of queries that are missing (fragments,
`many_to_many`, aggregates, left and deeper joins), and the Ecto range
itself ([`ecto-versions.md`](ecto-versions.md), workstream 1).

## 2. Measured

Before workstream 3: OTP 29.0.3, Elixir 1.20.2, Ecto 3.15.0, a
`disc_copies` `ordered_set` of 1000 rows. A query by key cost ×1.6 the
hand-written read; every other query went through QLC and cost ~0.7 ms
**whatever it read**, ×24 to ×73 for a lookup, and up to ×4 300 for a join;
`Repo.update` cost ×260. §3 says why, and the README gives the factors of
today.

## 3. Where the time goes

Profiled with `tprof` (`call_time`, every process), Ecto 3.15, at commit
[`44d43d9`](https://github.com/jeanparpaillon/ecto3_mnesia/tree/44d43d9549ebba4014cf7d29d3affdb8ae5f1fcb),
the state this plan was written against, unless a task is named. Ecto's
own cost and the queries it does not cache are true of the code of today;
the rest is why the code no longer does what it did.

### Ecto's own cost

Of 54 µs profiled per `Repo.get`, the adapter took 3.4 µs. The rest is Ecto
(`Ecto.Query.Planner` ~9 µs, the query cache in ETS, loading: `Ecto.Type`,
`Ecto.Repo.Queryable`, `Calendar.ISO` for the timestamps) and the Mnesia
transaction both sides pay. Unprofiled, Ecto adds **~5 µs per query**: a
fixed cost the adapter cannot remove, and the floor of every factor of §4.

Ecto also loads each row, **~2 µs a row** for the schema of the benchmark
(`Ecto.Type`, the timestamps), where the reference's `Record.to_schema/2`
takes 0.26 µs (3.6). Of the 57 µs of an `in ^list` of 10 values on an
indexed field, unprofiled: Ecto's planner 2.4, the adapter's `prepare/2`
3.4, its read in the transaction 31.5 (the reference's is 27.3), and Ecto
loading the 10 rows ~20.

### A query that Ecto does not cache is prepared at each execution

Ecto does not cache a query with `in ^list`: its SQL depends on the length
of the list, and the planner marks it so
([`Ecto.Query.Planner.cast_and_merge_params/5`](https://github.com/elixir-ecto/ecto/blob/v3.15.0/lib/ecto/query/planner.ex#L1106-L1126)).
`prepare/2` then runs at each execution, a preload's `in ^ids` included: a
trace counts one call per execution, none for `Repo.get_by`. It took 7.8 µs
after 3.4, of which 3.9 in `Source.new/1`, which built the Erlang variables
that only QLC reads, and 2.9 in `Query.MatchSpec.build/1`; 3.4 µs after 3.6.
What `prepare/2` builds is paid at each execution of such a query.

### Through QLC: the query was interpreted at every execution

`prepare/2` is cached by Ecto for most queries and runs once. But the
function it returned ran `:erl_eval.exprs/2` on the transformed QLC handle
at each execution, to bind the parameters. `erl_eval` lints every `fun` it
builds (`erl_lint:used_vars`), and the handle holds the query's abstract
code: 85 % of the time was `erl_lint`, `orddict`, `erl_anno` and
`erl_parse`. Hence the decision of §4 that nothing is interpreted at
execution.

Two smaller costs on the same path: `:qlc.cursor/1` spawned a process per
query, and **no index was ever used**. Ecto's `==` became `==` in the QLC,
and QLC turns only `=:=` on the key or an indexed attribute into
`mnesia:read` or `mnesia:index_read`; with `==` it traverses the table with
`select` (verified with `qlc:info/1`). The QLC by hand that is the reference
of a join is written with `=:=`
([`test/benchmark/qlc_queries.erl`](../test/benchmark/qlc_queries.erl)):
its `qlc:info/1` reads the outer source with `mnesia:read` and the inner one
with `mnesia:index_read`.

### Through QLC: a filter that is not a match specification, row by row

QLC turns a filter on one generator, such as `==` with a parameter, into a
match specification, which Mnesia runs. What it cannot turn into one is
called for every row, and, the handle coming from `erl_eval`, interpreted:
`lists:member/2` for `in ^list`, and the condition between the two
generators of a join, for every pair. `orddict` (the bindings of `erl_eval`)
took 75 % of an `in ^list` of 10 values on an indexed field, 138 ms a query
on 1000 rows, and 62 % of a join on the key, 82 ms (3.1). Hence a join that
reads by key or index for each row (§5.3), rather than a filter over pairs.

### Writes: the parse transform at every call

`update/6` and `delete/4` of `Ecto.Adapter.Schema` are outside Ecto's
cache, and built their QLC at each call: each `Repo.update` and
`Repo.delete` ran `qlc_pt:transform_expression/2` and then `erl_eval`, to
read one record by its key. Whatever they build at each call must be cheap
data: today, the key (§5.2).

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

  | Kind | before | floor | target | after |
  |---|---:|---:|---:|---:|
  | by key | ×1.5 | ×1.6 | ×2 | ×1.5 |
  | by indexed field (one row) | ×56 | ×1.5 | ×2 | ×1.6 |
  | scan, no index | ×18 to ×23 | ×1.2 | ×1.5 | ×1.3 to ×1.5 |
  | `in ^list` on an indexed field (a preload) | ×3 500 | ×1.7 | ×2.5 | ×2.1 |
  | `order_by` + `limit` | ×8.4 | ×1.2 | ×2 | ×1.0 |
  | join | ×4 300 | ×1.3 | ×5 | ×1.6 |
  | `Repo.update` / `Repo.delete` by key | ×259 / ×181 | ×1.3 / ×1.2 | ×3 | ×2.0 / ×1.3 |
  | `update_all` / `delete_all` | ×30 / ×23 | ×1.2 | ×2 | ×1.4 / ×1.2 |

  "before" is `mix benchmark` after 3.1, "after" the run of 3.5 that the
  README gives, both Ecto 3.15.0 on OTP 29.0.3, 1000 rows, the kinds of
  §5.1. A floor is the reference's time plus Ecto's 5 µs (§3), over the
  reference's; by key, Ecto adds 5 µs to the reference's 9.7. `in ^list`
  and `order_by` + `limit` return 10 rows: with Ecto's ~2 µs a row (§3),
  their floor is about ×1.7 and ×1.2. The target of `in ^list` was ×2
  until 3.6, which measured that floor: ×2 was within the noise of a run
  (#7). No target is below its floor. A kind moves by up to ±0.4 from one
  run to another: `order_by` + `limit` read ×1.0, below its floor.
- **Decided — writes are in scope.** `Repo.update` and `Repo.delete` are not
  queries, but the cause and the fix are the same (§5.2).
- **Decided — joins (§5.3):** in Elixir, over the reads of §5.2, rather than
  QLC without `erl_eval`.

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

`mix profile <kind>` profiles one kind and prints the time per module, the
breakdown of §3. OTP 25 is supported (workstream 1), so it uses `eprof`,
and `tprof` where OTP has it.

Both tasks live in `test/benchmark/`, and run in this repository only:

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
each execution.)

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

A change of how a query reads passes `mix compile --warnings-as-errors`,
`mix test`, `mix format --check-formatted`, `mix credo --strict` and
`mix dialyzer`, and CI. It adds tests of what it changes (the access path
chosen, a parameter that looks like match-specification syntax, more than
10 rows), and states the factor of each kind it touches from
`mix benchmark`: before, after, and the target of §4.

What is easy to get wrong when measuring:

- **Ecto caches what `prepare/2` returns, not what `execute/5` does**, and
  not `prepare/2` itself for a query with `in ^list` (§3): profile
  execution, and `prepare/2` too.
- **10 rows prove nothing.** A test of a path inserts more rows than that,
  and counts them.
- **A profile multiplies times several fold**: compare modules within a
  profile, and take factors from `mix benchmark` only. `mix profile` uses
  `tprof`, or `eprof` before OTP 27.
- **A loop that keeps its results measures the garbage collector**: a
  `:timer.tc` over a list of 20 000 prepared queries read 24 µs for a
  `prepare/2` of 7.8. Discard each result.
- **Cap the memory of a profiling run**: `tprof` over many calls, their
  results kept, took the machine into the OOM killer.
  `systemd-run --user --scope -p MemoryMax=2G -p MemorySwapMax=0 mix …`.
