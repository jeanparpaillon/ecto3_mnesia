# Migrations that change a table

How migrations alter a table that holds records, how unique indexes are
enforced, what `on_delete` and `on_update` do, and how the old API is
removed. It is the design of feature
[#12](https://github.com/jeanparpaillon/ecto3_mnesia/issues/12), part of the
story [#9](https://github.com/jeanparpaillon/ecto3_mnesia/issues/9), milestone
`v1 2: Complete and fast`. It builds on [migrations.md](migrations.md), the
design of workstream 2, whose decisions hold here unless this page says
otherwise. It ends with the tasks of workstream 4.

ecto_sql is read at 3.11.3 and 3.15.0. Where they differ, the difference is
named.

## 1. Goal

A developer changes a schema the way they would on any ecto_sql adapter:
`alter table` with `add`, `modify`, `remove` and `rename`, `create
unique_index`, `references` with `on_delete` and `on_update`, `drop … mode:
:cascade`. Records already in the table follow the change. A duplicate on a
unique index returns a changeset error through `unique_constraint/3`, and
`on_conflict` works on a unique index as it does on the primary key. The old
API (`mix mnesia.migrate`, `Ecto.Adapters.Mnesia.Migration`,
`Ecto.Adapters.Mnesia.Migrator`) is gone, and migrations are the only way to
create a table.

**Done when**, from #12: in `examples/blog`, a migration alters a table that
already holds records and adds a unique index, a duplicate insert returns a
changeset error, and `mix ecto.rollback` undoes both, in CI; and `mix
mnesia.migrate` no longer exists.

Out of scope:

- **SQL expressions.** `create constraint(…, check: …)` and `exclude: …`, a
  unique index with `where:` (a partial index), and a column default given as
  a `fragment` are SQL that Mnesia cannot evaluate. They always raise (§3).
- **Renaming a table.** `rename table(:a), to: table(:b)` always raises:
  Mnesia has no rename, and copying every record into a new table is neither
  atomic nor cheap. Renaming a column or an index is in scope.
- **`on_conflict` given as a query or a keyword list** (`on_conflict: [inc:
  [count: 1]]`, which Ecto turns into a query). It fails today with a
  `FunctionClauseError`; here it raises an `ArgumentError` that says so, and
  a feature of its own can implement it.
- Everything [migrations.md](migrations.md) §1 leaves out: writes without a
  schema, `mix ecto.dump`/`load`, tables over other nodes than the
  repository's.

## 2. What ecto_sql sends

Commands that reach `execute_ddl/3` and that this feature handles. Today
each one raises "not supported yet" with the link to #12
(`Mnesia.DDL.not_yet!/1`), or falls through to "not supported".

| Command | From |
|---|---|
| `{:alter, %Table{}, [subcommand]}` | `alter table(…) do … end` |
| subcommand `{:add, col, type, opts}`, `{:add_if_not_exists, …}` | `add/3`, `add_if_not_exists/3` |
| subcommand `{:modify, col, type, opts}` | `modify/3`; `opts[:from]` is the old type, for rollback |
| subcommand `{:remove, col}`, `{:remove, col, type, opts}`, `{:remove_if_exists, col}`, `{:remove_if_exists, col, type}` | `remove/1,3`, `remove_if_exists/1,2` |
| `{:rename, %Table{}, from, to}` | `rename table(…), :a, to: :b` |
| `{:rename, %Table{}, %Table{}}` | `rename table(…), to: table(…)`: raises (§1) |
| `{:rename, %Index{}, new_name}` | `rename index(…), to: …` |
| `{:create, %Index{unique: true}}`, `{:create_if_not_exists, …}` | `create unique_index(…)` |
| `{:drop, %Table{}, :cascade}`, `{:drop_if_exists, …, :cascade}` | `drop table(…), mode: :cascade` |
| `{:drop, %Index{}, :cascade}` | `drop index(…), mode: :cascade` |
| `{:create, %Constraint{}}`, `{:drop, %Constraint{}, mode}`, `{:drop_if_exists, %Constraint{}, mode}` | `create constraint(…)`, `drop constraint(…)` |

`%Reference{}` carries `on_delete` and `on_update`. Its values on 3.11 are
`:nothing`, `:delete_all`, `:nilify_all`, `{:nilify, columns}` and
`:restrict` for `on_delete`; 3.15 adds `:default_all` and `{:default,
columns}`. `on_update` is `:nothing`, `:update_all`, `:nilify_all` or
`:restrict` on both. `%Index{}` has `unique`, `nulls_distinct` and `where`
on both.

## 3. Decisions

- **The old API goes first.** Every later task would otherwise keep two
  paths working: `Constraint.ForeignKey`, which persists whole `%Source{}`
  structs, beside `Constraint.Reference`; a layout taken from the schema
  beside the table's; `Repo.checkout` and the schemas the connection waits
  for. Tables made by 0.3 or by the old API keep working, as decided in
  [migrations.md](migrations.md) §4. What goes is the way to *create* them.
- **Foreign keys of the old API are converted, not dropped.** A database
  written by 0.3 holds `%Constraint.ForeignKey{}` rows in
  `mnesia_constraints`. Once the module is gone, `Proto.check/2` would fail
  on them at every insert into their table. The repository converts each one
  to a `%Constraint.Reference{}` when it starts, in one transaction: the
  fields it needs (`from.table`, `to.table`, the pair of columns in
  `fields`) are plain data of the stored struct, matched without the module.
- **The table property goes to version 2.** An index becomes `name =>
  %{columns: [atom()], unique: boolean(), nulls_distinct: boolean()}`, and
  the property gains `defaults: %{column => term()}` (§4.5). `Source` reads
  versions 1 and 2, a version 1 index being `unique: false`. A build from
  before this change raises on version 2 rather than ignore a unique index it
  does not know. No release has written version 1, but tables made on
  `master` since 2.3 have it.
- **A unique index is checked by the adapter, in the write's
  transaction.** Mnesia has no unique secondary index. Before a record is
  written, `index_read` on an indexed column of each unique index finds the
  records with the same values. `index_read` takes a read lock on the whole
  table (`mnesia_locker:ixrlock/5`), so of two transactions inserting the
  same value, one restarts and then sees the other's record. Unique writes to
  a table are therefore serialised, and guides/migrations.md says so.
- **`nil` is distinct from `nil`**, as in SQL: a record with `nil` in any
  column of a unique index is not checked against it. `nulls_distinct:
  false` makes `nil` a value like any other.
- **A violation is a constraint error, named as ecto_sql names the
  index.** The write aborts with `{:invalid, [unique: name]}`, which Ecto
  turns into a changeset error when the changeset declares
  `unique_constraint/3`, and into `Ecto.ConstraintError` otherwise. The
  default name of `unique_index(:posts, [:title])` is `posts_title_index`,
  which is also the default of `unique_constraint(:title)`.
- **`insert_all` raises on a violated constraint.** It returns `{0, nil}`
  today, which hides a duplicate. SQL adapters raise, and so does this one,
  with `Ecto.Adapters.Mnesia.Error`.
- **`on_conflict` honours unique indexes.**
  - `:nothing` with no `conflict_target` skips a record that conflicts on the
    primary key or on any unique index, as `ON CONFLICT DO NOTHING` does.
  - A `conflict_target` of columns names the primary key or one unique index,
    by its columns in any order, and only that one counts as a conflict; any
    other violation is a constraint error. Columns that match neither raise
    an `ArgumentError`, as PostgreSQL refuses them.
  - `:replace_all`, `{:replace, …}` and `{:replace_all_except, …}` with no
    `conflict_target` keep today's meaning, the primary key.
  - `{:unsafe_fragment, _}` raises.
  - The checks read the table's property, not the schema, so they work
    without a schema too. `Source.uniques/2`, which reads the schema, goes.
- **`alter` rewrites the records with `:mnesia.transform_table/3,4`.** It
  is one schema transaction, which also drops and rebuilds the Mnesia
  indexes of the table (`mnesia_schema:make_transform/4`). It is O(n) in the
  records, and guides/migrations.md says so. A rename passes `:ignore` as the function,
  so that no record is rewritten.
- **The primary key never changes.** `add … primary_key: true`, `remove`
  of a key column, and `modify` that adds or removes `primary_key` raise. A
  new table and a copy of the records is the way, and it is the user's to
  write.
- **`references` keeps a table consistent, both ways.** A record whose
  foreign key names no record is refused, as today, and a record that is
  still referenced follows the reference's `on_delete` and `on_update`.
  `:nothing` and `:restrict` refuse the delete or the update, with
  `{:invalid, [foreign_key: name]}`, which `no_assoc_constraint/3` and
  `foreign_key_constraint/3` turn into a changeset error. In SQL, `:nothing`
  defers the check to the end of the statement and `:restrict` does not.
  Mnesia checks a write when it happens, so the two are the same here.
  A reference registered before this change has no action and counts as
  `:nothing`: deleting a referenced record, which leaves an orphan today,
  is refused. The CHANGELOG says so.
- **A check or exclusion constraint always raises.** It is an SQL
  expression. `drop constraint` drops a foreign key by its name, which is
  how ecto_sql migrations change an `on_delete`: `drop constraint(:comments,
  "comments_post_id_fkey")`, then `modify :post_id, references(…)`. Another
  name raises with `drop`, and does nothing with `drop_if_exists`.

## 4. Design

### 4.1 The old API is gone

Removed: `Ecto.Adapters.Mnesia.Migration`, `Ecto.Adapters.Mnesia.Migrator`,
`Mix.Mnesia`, `Mix.Tasks.Ecto3Mnesia`, `mix mnesia.migrate`,
`Constraint.ForeignKey`, `__record_name__/0` in `Source`, and the checkout
machinery of `Connection` (`add_waited_schemas`): `checkout/3` stays, as
`Ecto.Adapter` requires it, and runs the function.

`Source` keeps reading the layout from the table, and the primary key from
the schema when the table has no property (0.3). A table that does not exist
raises `Ecto.Adapters.Mnesia.Error` with `{:no_exists, table}`; today
`Source` builds the layout from the schema instead, for the old API to create
the table.

The conversion of the old foreign keys (§3) runs in `Connection.init/1`,
once the tables are loaded, and is idempotent. A test writes a
`%{__struct__: Ecto.Adapters.Mnesia.Constraint.ForeignKey, …}` row as 0.3
did, starts the repository, and finds a `%Reference{}` that refuses an
orphan.

The ten test files that create their tables through the old API
(`associations`, `autogenerate`, `binary_id_associations`, `constraint`,
`error`, `migration`, `queryable`, `schema`, `transaction`, `upsert`) create
them with migrations instead, run through `Ecto.Migrator.run/4` from
`test/support`. Foreign keys are declared with `references`. A test of the
old API itself goes with it, and what it proved is kept if a migration can
prove it.

The README loses "The old API" and "Record name". "Migrate to 0.3" and the
CHANGELOG say what an application of the old API does: write a migration
per table, with `create_if_not_exists`, which leaves an existing table as it
is.

### 4.2 Unique indexes

`create unique_index(:users, [:email])`:

1. The columns are checked as for any index, and `where:` raises (§1).
   Every column but the key gets a Mnesia index, as now.
2. The property is written with the index, `unique: true` and
   `nulls_distinct` (`nil` means `true`). From then on, writes are checked.
3. The records already in the table are scanned for a duplicate. If there is
   one, the index is dropped again and the command raises with the
   duplicated values. Writing the property first means a record written
   during the scan is checked either by the scan or by the write.

A unique index that contains all the columns of the primary key cannot be
violated, and is recorded without a check.

On insert and update (`do_insert/2`, `do_update/3`, `update_all`), for each
unique index of the source: the values of its columns are taken from the
record to be written; if one is `nil` and `nulls_distinct` is not `false`,
the index is skipped. Otherwise `:mnesia.index_read/3` on the first
non-key column of the index returns candidates. Those are filtered on the
other columns, and the record's own key is left out, so that an update
does not conflict with itself. The violations join those of
`Constraint.check/2` in one `{:invalid, …}` abort.

`drop index` of a unique index is the same as for any index, the shared
columns kept. `rename index` changes the name in the property and nothing
else.

### 4.3 Upserts on unique indexes

`upsert/4` in `Ecto.Adapters.Mnesia` reads the conflict from the table
instead of through `repo.one/1` with the schema. It reads the record with
the same key, then the records each unique index finds as in §4.2. Which of
them is a conflict, and which is an error, follows `conflict_target` as §3
says. When `{:replace, fields}` conflicts on a unique index, it updates the
record found, by its key.

`insert_all` aborts and raises on a violation, instead of `{0, nil}`.

### 4.4 `alter table`

The subcommands of one `alter` run in order. Each one is a separate schema
transaction, so a failure part way leaves the earlier ones done, as on any
adapter without DDL transactions. Before any of them runs, the whole
command is checked (columns that exist, the key, unsupported options), so
that a mistake in the migration changes nothing.

- **`add`** appends the attribute. `transform_table` writes the column's
  `:default` into every record (`nil` without one), and the property records
  it (§4.5). A `fragment` default raises. With `references`, the foreign key
  is registered, and the existing records are checked against it unless the
  reference has `validate: false`. `add_if_not_exists` does nothing for an
  attribute that exists.
- **`remove`** drops the attribute. The indexes that use it are dropped,
  as SQL does: the property loses them, and Mnesia's index goes with the
  transform. The foreign keys *from* it are unregistered. One *to* it, from
  another table, makes the command raise. `remove_if_exists` does nothing
  for an attribute that does not exist. The rollback of `remove/3` is
  ecto_sql's: an `add` with the type and options given.
- **`modify`** changes no record: Mnesia stores any term. A `references`
  in it registers the foreign key, or replaces the one of that column, and
  checks the records unless `validate: false`. `from: references(…)` is
  what rollback restores. `:default` updates the property and rewrites no
  record. `null`, `size` and the other column options are passed over under
  `:unsupported_ddl`, as in `create`.
- **`rename` of a column** is `transform_table(table, :ignore, attributes)`:
  the attributes are renamed in place and no record is rewritten. The
  property (primary key, indexes, defaults) and the foreign keys from and to
  the column follow the new name. A key column may be renamed.

Every command empties Ecto's query cache, as now: the layout has changed.

The property and Mnesia's `user_properties` must survive `transform_table`;
a test proves it, since the code relies on it.

### 4.5 Referential actions and constraints

`Constraint.Reference` gains `on_delete` and `on_update`; a stored struct
without them reads as `:nothing`. The struct is persisted, so fields are
added and never removed ([migrations.md](migrations.md) §4).

Each record deleted by `delete/5` or `delete_all`, and each record whose
referenced column changes in `update/6` or `update_all`, goes through
`Constraint.referenced/3`. It finds the references to the record's table
and column, reads the referencing records (`index_read` when the column is
indexed, a match on the whole table otherwise), and applies the action:

| Action | Delete | Update |
|---|---|---|
| `:nothing`, `:restrict` | abort with `{:invalid, [foreign_key: name]}` if any | the same |
| `:delete_all` | delete them, recursively through their own references | — |
| `:update_all` | — | write the new value into them |
| `:nilify_all`, `{:nilify, cols}` | `nil` into the column, or into `cols` | `nil` into the column |
| `:default_all`, `{:default, cols}` (3.15) | the default from the property, or `nil` | — |

All of it happens in the transaction of the delete or the update, so a
refused action undoes the whole statement. A cycle of `:delete_all` ends,
since a record already deleted in the transaction is not read again.

Without an index on the referencing column, each action reads the whole
referencing table. As on SQL, guides/migrations.md says to index a foreign key, which
the example does.

`drop table` with the default mode, `:restrict`, raises when another table
references it. `mode: :cascade` drops those foreign keys first; their
records stay. `drop index … mode: :cascade` is a plain drop: nothing in
Mnesia depends on an index.

`drop constraint` and `drop_if_exists constraint` drop a foreign key by its
name, as §3 says. `create constraint` raises for good, with a message that
says why, instead of "not supported yet".

`not_yet!/1` and the `{:not_yet, …}` warnings of `on_delete`/`on_update`
are gone once this task is done: nothing of #12 is left to do.

### 4.6 The example and the guide

`examples/blog` gains a migration that runs on records:

```elixir
alter table(:posts) do
  add :published, :boolean, default: false
end

create unique_index(:posts, [:title])
```

`Blog.Post` gains the field and `unique_constraint(:title)`. The CI job
migrates up to the version before it, inserts posts with `mix run`,
migrates the rest, and checks that the posts read `published: false`. The
tests prove that a second post with the same title returns `{:error,
changeset}` with the error on `:title`. Then `mix ecto.rollback --all`, and
`scripts/rolled_back.exs` as now. The comments' `references(:posts)` takes
`on_delete: :delete_all`, and a test deletes a post with comments.

[guides/migrations.md](../guides/migrations.md), where the README's
"Migrations" section went (#13), lists what is supported. Its "Not
supported yet" section is gone, and what always raises is listed, with the
reason: check and exclusion constraints, partial unique indexes, SQL
defaults, renaming a table. It says what costs: `alter` rewrites every
record, writes to a table with a unique index are serialised, and an
action on an unindexed foreign key reads the whole table. The guides quote
`examples/blog` (`test/docs_test.exs`): a line of the example that changes
changes the guide that quotes it, and the new migration is quoted there.

## 5. Tests

- ExUnit through `Ecto.Migrator.run/4`, as in workstream 2, for each
  subcommand and option of §2, up and down.
- `alter` on a table holding records: every record has the new column, its
  default and its indexes. A query cached before the `alter` reads the new
  layout. The Ecto index of a removed column is gone, and one on another
  column still works.
- Unique: a duplicate is refused on insert, on update and in `insert_all`.
  `nil` passes, unless `nulls_distinct: false`. An update that keeps its own
  values passes. A composite index refuses only the same combination.
  Creating the index on duplicates raises and leaves no index.
- Two processes inserting the same value at once, each in a transaction
  that waits on a message between the check and the commit: one record is
  written and the other is refused. No test compares durations.
- `on_conflict`: `:nothing` on a unique index, a `conflict_target` naming
  one, one naming nothing, `{:replace, …}` on a unique index.
- Each action of §4.5 on delete and update, a refused one undoing the
  statement, a cycle of `:delete_all`, and `drop … :cascade`.
- The conversion of a foreign key written as 0.3 wrote it (§4.1).
- The example in CI (§4.6), which alone proves that the alter and the
  index are on disc after the VM stops.
- CI's lowest job (ecto_sql 3.11): `:default_all` is a 3.15 value, and its
  tests are skipped below it by the version of ecto_sql, not left out.

## 6. Checks

Each task passes what [migrations.md](migrations.md) §7 lists: on the newest
toolchain, `mix compile --warnings-as-errors` with and without ecto_sql,
`mix test`, `mix format --check-formatted`, `mix credo --strict`,
`mix dialyzer`, the example, and CI with its lowest job. Each task adds its
lines to `CHANGELOG.md`.

**Workstream 3** (Query speed) is done. Task 3.3 rewrote how `update/6`,
`delete/5`, `update_all` and `delete_all` read their records
(`Query.MatchSpec.read_filtered/2`, [performance.md](performance.md) §5.2),
and 4.3 and 4.5 add a call per record they write or delete, on top of it.

## 7. Open questions

- **`on_conflict` as a query** (`[set: …]`, `[inc: …]`): a feature of its
  own after this one, or a task of this workstream? This plan raises a clear
  error and leaves it out.
- **Defaults on `create`.** This plan records a literal `:default` in the
  property for `add` and the `:default_all` action. In `create table` it is
  passed over today, "Mnesia has no use for it". Should it be recorded there
  too, so that `:default_all` works on a column made by `create`? The plan
  says yes: recording it is free, and the warning goes.

## 8. Tasks

Workstream 4, milestone `v1 2: Complete and fast`, each a sub-issue of #12.

| Task | Outcome | Requires |
|---|---|---|
| 4.1 ([#28](https://github.com/jeanparpaillon/ecto3_mnesia/issues/28)) | The old API is gone: migrations create every table, and foreign keys of 0.3 are converted | — |
| 4.2 ([#29](https://github.com/jeanparpaillon/ecto3_mnesia/issues/29)) | A unique index refuses a duplicate as a changeset error | 4.1 |
| 4.3 ([#30](https://github.com/jeanparpaillon/ecto3_mnesia/issues/30)) | `on_conflict` and `conflict_target` work on unique indexes, and `insert_all` raises on a violation | 4.2 |
| 4.4 ([#31](https://github.com/jeanparpaillon/ecto3_mnesia/issues/31)) | `alter table` adds, modifies, removes and renames columns of a table holding records | 4.2 |
| 4.5 ([#32](https://github.com/jeanparpaillon/ecto3_mnesia/issues/32)) | `on_delete`, `on_update` and `drop … mode: :cascade` keep references consistent, and `drop constraint` drops a foreign key | 4.4 |
| 4.6 ([#33](https://github.com/jeanparpaillon/ecto3_mnesia/issues/33)) | The example alters a table holding records and adds a unique index, in CI, and the README lists what is supported | 4.3, 4.5 |

4.3 and 4.4 can run in parallel once 4.2 is done. A skill for the
workstream, as for workstreams 1 to 3, comes with the issues.
