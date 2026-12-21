# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.0.0-rc.1]

* A tag `v<version>` publishes the package and HexDocs from
  `.github/workflows/release.yml`, after the jobs of CI, the version check
  and a dry run, with no key stored: Hex's workload identity, in one job.
  Then the version from Hex runs `examples/blog`. A run started by hand
  rehearses, and publishes nothing

* `mix check_version [TAG]`, in this repository, checks that `mix.exs`, the
  title of the top entry of this CHANGELOG and the tag name the same
  version, and fails on an entry without one

* A guide, "Upgrading from 0.3 to 1.0": the requirements, a migration per
  table with `create_if_not_exists` in place of `mix mnesia.migrate`, what
  stays as it is, and what behaves otherwise. It takes over the README's
  "From the old API". `examples/upgrade` is an application on 0.3.0 from
  Hex, then on 1.0, which CI runs on Elixir 1.15 and OTP 25: the records,
  the timestamps and the foreign key that 0.3.0 wrote are read by the
  package

* The package links to GitHub, and its documentation to the source of its
  version. CI builds it, checks that it holds every file of `lib/` and
  nothing git does not track, and runs `examples/blog` and a new project on
  it, rather than on the repository

* The repository option `durable_writes: true` makes each write reach the
  disc before it returns, at the cost of a write to disc for each. Without
  it, as before, a write is on disc up to two seconds after it returns, and
  a VM that halts meanwhile without stopping Mnesia loses it: the guide
  "What Mnesia changes" and "Limitations" say so

* `examples/blog` alters its posts once the table holds records, makes their
  titles unique, and deletes the comments of a post with it, in CI. The
  migrations guide says what always raises, and why, and what costs; the
  guide "What Mnesia changes" says that a write reaches the disc a moment
  after its commit, so a script run by `mix run` ends with
  `:mnesia.sync_log()`

* A record that a foreign key references can no longer be deleted, nor its
  referenced column changed: `on_delete` and `on_update` are honoured
  (`:nothing`, `:restrict`, `:delete_all`, `:nilify_all`, `{:nilify, cols}`,
  `:default_all`, `{:default, cols}`, `:update_all`), in the transaction of
  the delete or the update, where they were passed over with a warning.
  `Repo.delete/2` returns `{:error, changeset}` for a changeset that
  declares `no_assoc_constraint/3`; `delete_all` and `update_all` raise
  `Ecto.Adapters.Mnesia.Error`
* `drop table` raises when another table references it, and drops their
  foreign keys with `mode: :cascade`; `drop index … mode: :cascade` drops
  the index
* `drop constraint` and `drop_if_exists constraint` drop a foreign key;
  `create constraint`, a check or an exclusion, raises for good

* Add compatibility with Ecto 3.10.x
* Requires Ecto 3.11 to 3.15 and Elixir 1.15 or later
* `Repo.delete/2` honours `:returning`, answered from the record deleted
* Fix: a record with a `nil` date or time field can be read on Ecto 3.11+
* Fix: `order_by`, and the preload of a `has_many`, return rows on Ecto 3.12+
* Fix: `x in ^[]` matches nothing, and binds no other parameter of the query
* `mix benchmark` and `mix profile` no longer ship with the package: they
  run in this repository only. The package compiles as a dependency (in
  `:prod`), and `credo` is no longer a runtime dependency.
* A query or a write that Mnesia aborts raises, where it read as no rows or
  as a constraint error: an exception is raised again as it was, any other
  reason as `Ecto.Adapters.Mnesia.Error`. Inside `Repo.transaction/2`, the
  transaction is rolled back and the caller gets the exception, not
  `{:error, reason}`, which is now only a `Repo.rollback/1`
* Fix: `Repo.update/2` of a record deleted meanwhile no longer writes it back:
  it is read and written in one transaction
* Fix: `Repo.all/2` no longer returns `[]` when Mnesia restarts its
  transaction on a lock conflict
* Fix: a query without `limit` returns every row, not 10; `update_all` and
  `delete_all` update and delete every row they match, not 10 of them
* Fix: `Repo.stream/2` returns the rows, instead of failing every time
* The layout of a record is read from its table: records are written with
  the table's record name, and the schema's fields map to its attributes by
  name, in any order. A field that is not an attribute raises; an attribute
  the schema lacks is `nil` on insert. The primary key comes from the table
  property `:ecto3_mnesia` when there is one, from the schema otherwise
* Queries without a schema: `from(m in "table", select: m.version)`, `where`
  and `Repo.delete_all/2`. `type/2` in a query is its inner expression
* Fix: a query on a table that does not exist raises in the caller, where it
  killed the adapter's connection process
* CI tests the lowest and the newest Ecto, Elixir and OTP supported (Ecto 3.11
  on Elixir 1.15 and OTP 25, Ecto 3.15 on Elixir 1.20 and OTP 29), the build in
  `:prod`, and a new project that depends on the adapter
* `mix ecto.migrate` and `mix ecto.rollback` run on Mnesia: they create
  `schema_migrations`, and record and remove the versions, one migrator at a
  time across the repository's nodes. An application that migrates depends
  on `{:ecto_sql, "~> 3.11"}` itself: it is an optional dependency of the
  adapter. Migrations are never run in a transaction, which Mnesia refuses
  for a table's creation. The commands of a migration (`create table`,
  `create index`, …) are not supported yet, and raise
* Migrations create and drop tables and indexes. A table is keyed by its
  primary key, put first, or by `__key__` when it is composite; it is on disc
  on the repository's nodes, an `ordered_set`, unless
  `table(…, options: [...])` gives other Mnesia options. A table needs a
  primary key and a column beside it. An index is one Mnesia index per
  column, and a column stays indexed while another index uses it. Dropping a
  table drops its counters of ids and its constraints. What Mnesia has no use
  for (`null`, `default`, `comment`, `concurrently`, …) is passed over, as the
  repository's `:unsupported_ddl` says: `:warn` (the default) logs a warning
  for each, `:ignore` does not, `:raise` raises. `alter`, constraints,
  `:cascade` and SQL given to `execute/1` raise
* A repository starts once every table of Mnesia is loaded, within its
  `:timeout`, or fails to start: a table on disc was read before it was
  loaded, and the query aborted
* `references/2` in a migration registers a foreign key, checked on insert
  and update as those of `Ecto.Adapters.Mnesia.Migration.references/3`: a
  changeset with `foreign_key_constraint/3` gets its error. It names its
  tables and columns, and is dropped with its table. `column` and `name` are
  honoured; `on_delete` and `on_update` other than `:nothing` are not yet, and
  always log a warning; `validate`, `match`, `with` and `prefix` are passed
  over as `:unsupported_ddl` says
* Fix: what `mix ecto.migrate` and `mix ecto.rollback` wrote last, the
  versions and the foreign keys, reaches the disc: stopping the repository
  syncs Mnesia's log. Mix halts the VM without stopping Mnesia, and the next
  run found no version recorded
* `examples/blog`, an application that creates its storage, migrates, runs
  and rolls back, in CI; the README's section on migrations quotes it
* The old API is gone: `mix mnesia.migrate`, `Ecto.Adapters.Mnesia.Migration`,
  `Ecto.Adapters.Mnesia.Migrator` and `__record_name__/0`. Migrations create
  every table; an application of the old API writes one per table with
  `create_if_not_exists`, which leaves its table and records as they are.
  Tables made by 0.3 or by the old API keep working
* The foreign keys that 0.3 and the old API stored are converted when the
  repository starts, and checked as those of `references/2`
* A query or a write on a table that does not exist raises
  `Ecto.Adapters.Mnesia.Error` with `{:no_exists, table}`
* `create unique_index` in a migration: insert, update and `update_all`
  refuse a record whose values another record has, `{:unique, name}` for
  `unique_constraint/3`, named as ecto_sql names the index. `nil` is
  distinct from `nil` unless `nulls_distinct: false`; an index that holds
  the primary key is never checked. Creating one raises on a duplicate
  already in the table, and leaves no index; `where:` raises. Writes to a
  table with a unique index are serialised: the check locks the table.
  `rename` of an index renames it
* `update_all` checks the foreign keys and the unique indexes of the records
  it writes, and raises `Ecto.Adapters.Mnesia.Error` with
  `{:invalid, constraints}` on a violation, writing none of them
* The table property `:ecto3_mnesia` is version 2: an index records whether
  it is unique. Version 1 is still read; a build before this one raises on
  version 2
* `on_conflict` acts on unique indexes as on the primary key. `:nothing`
  without `conflict_target` skips a record that conflicts on either, and
  returns no value, as SQL does: the struct keeps a `nil` id. A
  `conflict_target` names the primary key or one unique index, by its
  columns in any order: only that one is a conflict, any other a constraint
  error; columns that name neither raise an `ArgumentError`, where any
  `conflict_target` failed with a `FunctionClauseError`. `{:replace, …}`,
  `:replace_all` and `{:replace_all_except, …}` update the record found, by
  its own key; without a target, the conflict is on the key. `on_conflict`
  as a query or a keyword list (`[inc: …]`), and a `conflict_target` of
  `{:unsafe_fragment, _}`, raise an `ArgumentError`
* `insert_all` raises `Ecto.Adapters.Mnesia.Error` with
  `{:invalid, constraints}` on a violation, and writes none of its records,
  where it returned `{0, nil}`; it counts the records written, those that
  `on_conflict: :nothing` skips left out
* Fix: `insert_all` without `:returning` returns `{count, nil}`, where it
  returned a struct of `nil` fields per record
* `alter table` on a table holding records: `add` writes its `:default`, or
  `nil`, into every record, `remove` drops its column with the indexes and
  the foreign keys of it, and `modify` registers or replaces a foreign key,
  or records a default, rewriting no record. `rename` of a column renames
  it in the table property and the foreign keys. Each `add` and `remove`
  rewrites every record (`:mnesia.transform_table/3`), in a schema
  transaction of its own; the whole `alter` is checked before its first
  subcommand. A `references` in `add` or `modify` checks the records unless
  `validate: false`. The primary key never changes: `add … primary_key:
  true`, the `remove` of a key column and a `modify` of `primary_key`
  raise, and so do the rename of a table, the `remove` of a column another
  table references, and a `fragment` default
* A literal `:default` of a column is kept in the table property, where it
  was passed over as `:unsupported_ddl` says
* Fix: starting a repository no longer restarts Mnesia when its directory is
  configured as a relative path
* Fix: `Repo.update_all/3` with a parameter in its `where` updates the rows
  that match, where it compared the field with a value of its `set` and
  updated none
* `mix benchmark` (in this repository) measures every kind of query of
  `docs/performance.md` against the same read or write by hand, prints Ecto's
  factor over it, and saves each run to compare with the next; `mix profile
  KIND` prints where one kind spends its time, per module
* A query on one table, without a join, no longer goes through QLC: it is a
  match specification built once, when Ecto prepares it. `==` or `in` on the
  key reads by key, on an indexed field through the index, and anything else
  selects; `Repo.get/2`, `Repo.get_by/2`, a preload, `update_all` and
  `delete_all` included. `order_by` may name a field the query does not
  select, and several fields
* Fix: `or_where` on one table returns the rows that meet either condition,
  where it required both
* Fix: `Repo.stream/2` returns the rows in the order of the query's
  `order_by`
* `Repo.update/2` and `Repo.delete/2` read their record by key, with a lock to
  write it, where they built and interpreted a QLC query at each call
* An inner join, or a cross join, no longer goes through QLC: each source is
  read in turn, the first as a query on one table, each joined one by key or
  through an index when its `on` is an equality on that field, else from a
  map of the table built once per query. A join no longer interprets its
  condition for every pair of records
* A query that Ecto does not cache, such as `in ^list` and the query of a
  preload, is prepared in about half the time: Ecto prepares it at each
  execution
* HexDocs documents `Ecto.Adapters.Mnesia` and `Ecto.Adapters.Mnesia.Error`
  alone: the options of the repository (`:path`, `:nodes`, `:timeout`,
  `:unsupported_ddl`), the options of a table in a migration, the
  limitations, and what every 1.x keeps. `Constraint`, `Constraint.Proto`,
  `Query` and `Query.Qlc` are internal, and no longer documented; so are the
  callbacks Ecto calls, and `next_id/2`
* The docs build without a warning, in CI
* A guide, "Getting started", goes from `mix new` to a repository that
  migrates, writes, reads and is tested. The README points to it, and runs
  the tests from GitHub
* The Elixir of the README and of the guides is quoted from `examples/blog`,
  and their links to this repository on GitHub name files that exist: a test
  checks both
* Fix: the debug log of a read names its tables, `sources=posts,comments`,
  where it printed the whole internal struct of each source
* Two guides: "Migrations", what each command of ecto_sql does on Mnesia,
  passes over and refuses; and "What Mnesia changes", records, values,
  nodes, transactions, how a query reads and what it costs, and what is not
  supported. The README is an introduction that points to them
* `usage-rules.md`, in the package: the rules for a coding agent, which
  [usage_rules](https://hexdocs.pm/usage_rules) copies into a project's
  `AGENTS.md` (`mix usage_rules.sync`). The package lists its files: those
  Hex takes by default, `priv` and `.formatter.exs` excepted, and the rules

### 0.3.0

* Startup sequence: ensure `:mnesia.stop` is not called when starting
  `Ecto.Repo`
* Ecto 3.6.x compatibility
* Autogenerated id with multiple primary keys
* Binary id associations

### Add

* Support for foreign key constraints
* Support for primary key unique constraints
* Support for nothing, replace `on_conflict` settings
* Ability to set custom Mnesia table name
* Helpers for creating mnesia tables from schema
* Support multiple primary keys
* Migration utilities

### Changes

* Use Mnesia `read` for queries against primary key
* `:id_seq_table` is renamed to `:mnesia_id_seq`
* Ecto timestamps and other `DateTime` fields are now dumped to UNIX, manual migration is needed there
* Constraints are now managed by a `:mnesia_constraints` table which is to be created

## [0.2.2]

...

## [0.2.1]

...

## [0.2.0]

...

## [0.1.0]

* Initial release
