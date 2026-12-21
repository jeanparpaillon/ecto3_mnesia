# Ecto 3.11 to 3.15

How ecto3_mnesia follows Ecto from 3.11 to the newest release, and what 1.0
requires of Ecto, Elixir and OTP. It is the design of feature
[#10](https://github.com/jeanparpaillon/ecto3_mnesia/issues/10), part of the
story [#9](https://github.com/jeanparpaillon/ecto3_mnesia/issues/9).

Lines of code are cited at commit
[`44d43d9`](https://github.com/jeanparpaillon/ecto3_mnesia/tree/44d43d9549ebba4014cf7d29d3affdb8ae5f1fcb),
the state this plan was written against.

## 1. Goal

An application on any Ecto from 3.11 to 3.15 depends on ecto3_mnesia and
inserts, updates, deletes, queries and preloads; a query the adapter cannot
run raises rather than returning nothing.

Out of scope: migrations
([#11](https://github.com/jeanparpaillon/ecto3_mnesia/issues/11)), speed
([#7](https://github.com/jeanparpaillon/ecto3_mnesia/issues/7)), and the query
features that were never supported (`many_to_many`, sorting by several
fields, fragments).

## 2. What breaks, and why

Measured on a copy of `master`: 102 tests pass and 3 are skipped on Ecto
3.10.3, which `mix.lock` holds. With the requirement widened, 8 fail on Ecto
3.15.0. Two fixes, tried on that copy, make all 102 pass on both 3.11.2 and
3.15.0.

| Symptom | Cause | Ecto |
|---|---|---|
| `Repo.get` of a record with a `nil` timestamp raises `cannot load nil as type :naive_datetime`; it breaks the setup of 5 tests of `update` and `delete` | Adapters receive `nil` in their loaders and dumpers; `Type.load_*` return `:error` for it ([type.ex](https://github.com/jeanparpaillon/ecto3_mnesia/blob/44d43d9549ebba4014cf7d29d3affdb8ae5f1fcb/lib/ecto/adapters/mnesia/type.ex#L39-L49)) | 3.11 |
| A query with `order_by`, and every preload of a `has_many` (the preloader adds an `order_by` on the foreign key), returns `[]` | `order_bys` hold `%Ecto.Query.ByExpr{}`; `Qlc.sort/3` matches only `%QueryExpr{}` ([qlc.ex](https://github.com/jeanparpaillon/ecto3_mnesia/blob/44d43d9549ebba4014cf7d29d3affdb8ae5f1fcb/lib/ecto/adapters/mnesia/query/qlc.ex#L42-L54)) | 3.12 |
| Compile warning: `delete/5` not implemented | `Ecto.Adapter.Schema.delete/5` takes `returning` ([#8](https://github.com/jeanparpaillon/ecto3_mnesia/issues/8)) | 3.11 |

The second row returns `[]` instead of raising because of how errors are
handled, a defect of its own:

- `mnesia_call/3` for `:all` turns an aborted transaction into
  `{:ok, {0, []}}`, logged at debug level
  ([mnesia.ex](https://github.com/jeanparpaillon/ecto3_mnesia/blob/44d43d9549ebba4014cf7d29d3affdb8ae5f1fcb/lib/ecto/adapters/mnesia.ex#L367-L384)).
  The `FunctionClauseError` of `sort` aborts the transaction, so the query
  returned no rows.
- `stream/5` returns `[]` on any abort; `update/6` and `delete/4` rescue
  every exception and turn it into `{:error, :stale}`
  ([mnesia.ex](https://github.com/jeanparpaillon/ecto3_mnesia/blob/44d43d9549ebba4014cf7d29d3affdb8ae5f1fcb/lib/ecto/adapters/mnesia.ex#L205-L262)).

Found on the way:

- **`master` does not compile as a dependency.** `lib/mix/tasks/profile.ex`
  and `benchmark.ex` use modules of `test/benchmark`, which is compiled in
  `dev` and `test` only; `MIX_ENV=prod mix compile` fails. Hex 0.3.0 predates
  them. Those tasks would also be `mix benchmark` and `mix profile` in every
  application that depends on the adapter.
- `credo` is a runtime dependency, so it reaches every user, and the version
  locked does not compile on Elixir 1.20.
- `x in ^list` builds its list with `(index + length - 1)..index`
  ([qlc.ex](https://github.com/jeanparpaillon/ecto3_mnesia/blob/44d43d9549ebba4014cf7d29d3affdb8ae5f1fcb/lib/ecto/adapters/mnesia/query/qlc.ex#L270)):
  a range with no step, which Elixir warns about when it counts down, and
  which for an empty list counts *up* and binds two unrelated parameters.
- Branches for Ecto before 3.6 (`insert_all/7`) and Elixir before 1.11
  (copies of `Time` functions in `type.ex`) are dead under the new minimums.
- **A query without a limit stops after 10 rows**, on every Ecto: a missing
  limit is taken as 10 in `Qlc.answers/2`
  ([qlc.ex](https://github.com/jeanparpaillon/ecto3_mnesia/blob/44d43d9549ebba4014cf7d29d3affdb8ae5f1fcb/lib/ecto/adapters/mnesia/query/qlc.ex#L126)).
  On 25 rows, `Repo.all/1` returns 10, and `update_all` and `delete_all`
  each touch 10 and leave 15. No test has more than 10 rows. Found while
  measuring #7 ([performance.md](performance.md) §3).
- `Repo.stream/2` always fails: `stream/5` matches only `{:nocache, _}`, and
  `prepare/2` always answers `:cache`.

## 3. Decisions

- **Ecto `~> 3.11`, Elixir `~> 1.15`, OTP 25 and later.** Ecto 3.15 and
  ecto_sql 3.15 need Elixir 1.15; Elixir 1.15 runs on OTP 24 to 26, and OTP 24
  is no longer maintained.
- **One code base for the whole range.** What differs between Ecto versions
  is matched on its shape rather than on a version number: a sort expression
  is any struct with an `expr` field, `QueryExpr` (3.11) or `ByExpr` (3.12
  and later). `@ecto_vsn` and `Version.compare/2` go if nothing else needs
  them.
- **`delete/5` only.** It exists in every supported Ecto. It honours
  `returning`: the record is read before it is deleted, so the fields asked
  for are returned from that read.
- **Loaders and dumpers accept `nil`** and return `{:ok, nil}`, for every date
  and time type of `Type`.
- **A failure raises.** An aborted transaction in `execute/5` and `stream/5`
  raises; in `insert`, `update` and `delete`, only "no row matched" is
  `{:error, :stale}` and only a constraint is `{:invalid, constraints}`. An
  exception raised inside the transaction is raised again as it was, with
  its stacktrace; any other reason of abort (`{:no_exists, table}`…) raises
  `Ecto.Adapters.Mnesia.Error`, a new exception with a `reason` field. This
  changes behaviour and is in the CHANGELOG.
- **`mix benchmark` and `mix profile` leave `lib/`** for a path compiled in
  `dev` and `test` only. They still run in this repository; they no longer
  ship. `credo` and the benchmark libraries are `only: [:dev, :test]`.
- **CI proves the range**: the suite on the lowest (Ecto 3.11, Elixir 1.15,
  OTP 25) and the newest (Ecto 3.15, Elixir 1.20, OTP 29), and the package built
  as a dependency (`MIX_ENV=prod`), warnings as errors. Format, credo and
  dialyzer run on the newest only.

## 4. Design

### Loaders, dumpers and sorting

`Type.load_*` and `Type.dump_*` get a first clause for `nil`. `Qlc.sort/3`
matches `%{expr: expr}`, which both structs have. The tests that cover them
exist and fail on 3.15 today; added: a `Type` test that loads and dumps `nil`
for each type, and a sort descending on a field that is not the key.

### `delete/5`

Its select already reads the record to find the key
([mnesia.ex](https://github.com/jeanparpaillon/ecto3_mnesia/blob/44d43d9549ebba4014cf7d29d3affdb8ae5f1fcb/lib/ecto/adapters/mnesia.ex#L250-L290));
the fields of `returning` are taken from that record, in the order given. The
select and the delete run in one transaction rather than two, so nothing
writes between them. Test: `Repo.delete(record, returning: true)`.

### `in ^list`

The parameters are bound in order with an explicit step; an empty list is a
condition that is always false. Test: `where: x.id in ^[]` returns nothing,
`where: x.id in ^[a, b]` returns both.

### Every row

No `limit` means every answer; `offset` alone skips and returns the rest.
`stream/5` takes the three shapes `execute/5` takes. Tests run on more rows
than the old cap and count them: `all`, `offset` alone, `update_all` then a
read, `delete_all` then the table's size, `stream` in a transaction. Speed
is not the point here: workstream 3 replaces this path (#7).

### Errors

One function, beside `tc_tx/1`, reads the result of a transaction and either
returns `{:atomic, result}` or raises, as §3 says. `mnesia_call/3`,
`stream/5`, `update/6` and `delete/5` use it; their `rescue` clauses go.
Inside `Repo.transaction/2`, an abort of the adapter's inner transaction
must still raise in the caller, and the outer transaction be rolled back:
it is tested there too. Tests: a query on a table that does not exist
raises `Ecto.Adapters.Mnesia.Error`; an update of a record removed
meanwhile is still `{:error, :stale}`.

### Development tasks

`benchmark.ex` and `profile.ex` move to `test/benchmark/` (or a `dev/` path
added to `elixirc_paths` for `dev` and `test`); `profile.ex` gets `:tools`,
which holds `:fprof`. The two entries of `.dialyzer_ignore.exs` that name
them go with them.

### CI

Two jobs of the test matrix, the lowest and the newest of §3. The lowest
resolves Ecto 3.11.x while `mix.lock` holds 3.15: how (a lock file per job,
or the requirement read from the environment in CI only) is the task's
choice, as long as the requirement published is `~> 3.11`. A job compiles
with `MIX_ENV=prod mix compile --warnings-as-errors`, and one builds a new
project that depends on the repository by path, on the newest Ecto.
`.tool-versions` follows the newest. The runner is `ubuntu-24.04`.

## 5. Checks

Each task passes, on the newest toolchain, `mix compile --warnings-as-errors`,
`mix test`, `mix format --check-formatted`, `mix credo --strict` and
`mix dialyzer`; and from 1.4, the CI matrix.

## 6. Tasks

Workstream 1 — Current Ecto, repository ecto3_mnesia.

| Task | Outcome | Requires |
|---|---|---|
| 1.1 | The package compiles as a dependency: `mix benchmark` and `mix profile` move to a dev-only path, credo and Benchee are dev and test only, the lock builds on Elixir 1.20 | none |
| 1.2 | The suite passes on Ecto 3.11 and 3.15: requirement `~> 3.11`, Elixir `~> 1.15`; `nil` in loaders and dumpers, `ByExpr` in sorts, `delete/5` with `returning` (closes #8), `in ^list` with an explicit step; dead branches and warnings removed | none |
| 1.3 | A query or write the adapter cannot run raises: aborted transactions are no longer empty results or stale errors; `Ecto.Adapters.Mnesia.Error` | 1.2 |
| 1.4 | CI proves the range: lowest and newest toolchains, a build as a dependency, a new project on the newest Ecto; README requirements | 1.1, 1.2 |
| 1.5 | A query without a limit reads, updates and deletes every row, not 10; `Repo.stream/2` works | none |

1.1, 1.2 and 1.5 can run in parallel; 1.3 and 1.5 both change `stream/5`,
and the second rebases. Each task adds its line to the CHANGELOG.

The feature is done when the CI of 1.4 is green: the suite passes on Ecto
3.11 and 3.15, and a project on Ecto 3.15 builds with ecto3_mnesia from the
repository.
