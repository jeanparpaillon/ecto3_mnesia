# Migrations

How `mix ecto.migrate` and `mix ecto.rollback` of ecto_sql create and drop
the tables of an application on Mnesia. It is the design of feature
[#11](https://github.com/jeanparpaillon/ecto3_mnesia/issues/11), part of the
story [#9](https://github.com/jeanparpaillon/ecto3_mnesia/issues/9);
[docs/ecto-versions.md](ecto-versions.md) (feature #10) comes first.

Lines of code are cited at commit
[`fb483dc`](https://github.com/jeanparpaillon/ecto3_mnesia/tree/fb483dc0ce87348d966e1f8f9336e2de05333bf4).
ecto_sql is read at 3.11.3 and 3.15.0, which agree on everything cited here.

## 1. Goal

A developer writes migrations as for any ecto_sql adapter (`create table`,
`create index`, `references`, `drop`) and runs `mix ecto.migrate` and
`mix ecto.rollback` on Mnesia. An option Mnesia has no use for is passed
over, with a warning or silently, as the repository is configured.

Out of scope, in feature
[#12](https://github.com/jeanparpaillon/ecto3_mnesia/issues/12): `alter
table`, unique indexes, `create constraint` (check, exclude), `drop` with
`:cascade`, `on_delete`/`on_update` actions, and the removal of the old API
(`mix mnesia.migrate`, `Ecto.Adapters.Mnesia.Migration`,
`Ecto.Adapters.Mnesia.Migrator`). Also out: writes without a schema
(`Repo.insert_all("table", …)`), `mix ecto.dump` and `mix ecto.load`
(`Ecto.Adapter.Structure`), tables spread over several nodes beyond the
`nodes` of the repository.

## 2. What ecto_sql asks of the adapter

The behaviour
[`Ecto.Adapter.Migration`](https://hexdocs.pm/ecto_sql/Ecto.Adapter.Migration.html)
has three callbacks; `Ecto.Migrator` and `Ecto.Migration.Runner` use them, and
the repository, as follows:

1. **`execute_ddl/3`** receives one command at a time: `{:create, %Table{},
   [subcommand]}`, `{:create, %Index{}}`, `{:drop, %Table{}, mode}`… or a raw
   string for `execute/1`. A function given to `execute/1` is run by the
   Runner and never reaches the adapter. It returns `{:ok, logs}`; the Runner
   logs each `{level, message, metadata}` at the level given, unless the
   migration's logging is off.
2. **`schema_migrations`**: before anything, the Migrator calls
   `execute_ddl(meta, {:create_if_not_exists, %Table{name: :schema_migrations},
   [{:add, :version, :bigint, primary_key: true}, {:add, :inserted_at,
   :naive_datetime, []}]})`.
3. **`lock_for_migrations/3`** wraps a function that reads the versions,
   `from(m in "schema_migrations", select: m.version)` — **a query without a
   schema**; the column may be cast with `type(m.version, :integer)` when
   `migration_cast_version_column` is set.
4. A version is recorded with `repo.insert` of `%Ecto.Migration.SchemaMigration{}`
   (a schema module of ecto_sql, `@primary_key false`, `version` as primary
   key, `inserted_at`), and removed with
   `delete_all(from m in "schema_migrations", where: m.version == type(^v, :integer))`.
5. **`supports_ddl_transaction?/0`**: when true, each migration runs inside
   `repo.transaction/2`.

## 3. What stands in the way today

- **The layout of a record comes from the schema module.**
  [`Source.new/2`](https://github.com/jeanparpaillon/ecto3_mnesia/blob/fb483dc0ce87348d966e1f8f9336e2de05333bf4/lib/ecto/adapters/mnesia/source.ex#L31-L52)
  takes the attributes from the schema's fields, in their order, and the
  record name from the schema module (or `__record_name__/0`). A table made by
  a migration knows no schema, and Mnesia refuses a record whose first element
  is not the table's record name: `{:aborted, {:bad_type, …}}` (tried). The
  rows of `schema_migrations` are written through ecto_sql's own schema
  module, which no migration can name.
- **A query without a schema crashes the adapter's connection.** `Source.new/2`
  calls `nil.__schema__/1` inside the `handle_call/3` of
  [`Connection`](https://github.com/jeanparpaillon/ecto3_mnesia/blob/fb483dc0ce87348d966e1f8f9336e2de05333bf4/lib/ecto/adapters/mnesia/connection.ex#L54-L68),
  which dies (tried with `from(m in "table", select: m.version)`).
- **`type/2` is not translated**: `where: m.version == type(^v, :integer)`
  raises a `RuntimeError` in `Query.Qlc` (tried).
- **DDL cannot run in a transaction**: `:mnesia.create_table/2` and
  `:mnesia.add_table_index/2` inside `:mnesia.transaction/1` abort with
  `nested_transaction` (tried).
- **Foreign keys are stored as schema-based structs.**
  [`Constraint.ForeignKey`](https://github.com/jeanparpaillon/ecto3_mnesia/blob/fb483dc0ce87348d966e1f8f9336e2de05333bf4/lib/ecto/adapters/mnesia/constraint/foreign_key.ex)
  is built from a `belongs_to` of a schema, and the `%Source{}` of both ends is
  written as is in `mnesia_constraints`. `references(:posts)` names a table.
- **At start, only the adapter's own tables are waited for**
  ([`Storage.wait_for_tables/2`](https://github.com/jeanparpaillon/ecto3_mnesia/blob/fb483dc0ce87348d966e1f8f9336e2de05333bf4/lib/ecto/adapters/mnesia/storage.ex#L49-L52)),
  plus those `Migrator.run/3` was told to wait for. A table on disc is loaded
  after Mnesia starts; reading it before then aborts with `no_exists`.
- ecto_sql is not a dependency.

## 4. Prior art

- **ecto_mnesia** (Nebo15, Ecto 2,
  [`EctoMnesia.Storage.Migrator`](https://hex.pm/packages/ecto_mnesia/0.9.1)):
  `supports_ddl_transaction?` is `false`; the layout of a table is read with
  `:mnesia.table_info(table, :attributes)`, not from a schema; an index on
  several columns is one Mnesia index per column; `alter` is
  `:mnesia.transform_table/3`.
- **mongodb_ecto** ([docs](https://hexdocs.pm/mongodb_ecto/Mongo.Ecto.html),
  "Indexes and Migrations"): options of the store are given as a keyword list
  in `table(:my_table, options: [capped: true, size: 1024])`; what has no
  meaning for the store is not supported rather than emulated.

## 5. Decisions

- **The table gives the layout; the schema gives the fields.** A `Source` is
  built from `:mnesia.table_info/2` (`record_name`, `attributes`) and, when
  there is one, the schema maps its fields to those attributes by name
  (`field_source`). Records are written with the table's record name. A
  schema field that is not an attribute of the table raises, naming both; an
  attribute the schema does not have is left `nil` on insert. Tables made by
  0.3 or by the old API keep working: their record name and attributes are
  read the same way.
- **Metadata of the adapter is a table property.** What Mnesia does not keep
  is written with `:mnesia.write_table_property/2` as
  `{:ecto3_mnesia, %{version: 1, primary_key: [atom()], indexes: %{name => [atom()]}}}`:
  the columns of the primary key in order (Mnesia knows only the first
  attribute as key) and the Ecto indexes. A table without it (0.3, old API)
  takes its primary key from the schema, as today. The map is versioned
  because it is persisted: a later release reads every version before it.
- **Composite primary keys keep today's layout**: more than one primary key
  column makes `__key__` the first attribute, holding the tuple of the keys
  in the order of the migration, as `Source` does for a schema.
- **A table needs a primary key.** Mnesia keys a record by its first
  attribute; a table with none would silently keep one row per value of its
  first column. `create table(…, primary_key: false)` with no
  `primary_key: true` column raises.
- **Queries without a schema** read any attribute by name: `Repo.all`,
  `delete_all`, `select`, `where`. Writes without a schema are out (§1).
- **`type/2`** in a query is its inner expression: Mnesia stores terms, and
  Ecto has already cast the parameter.
- **`supports_ddl_transaction?/0` is `false`**, as ecto_mnesia's, because of
  `nested_transaction`. Issue #5 proposed `true`; the plan departs from it.
- **`lock_for_migrations/3` is `:global.trans/3`** on
  `{{Ecto.Adapters.Mnesia, :migrations, migration_source}, self()}`, over the
  `nodes` of the repository: one migrator at a time across the cluster, which
  is what Mnesia's schema is shared by. It returns what the function returns.
- **What Mnesia can never do is passed over; what 1.0 will do raises until
  then.** Passed over (§6.3): SQL-only options. Raised, `ArgumentError` naming
  the command and #12: `alter`, `unique: true`, `create constraint`,
  `:cascade`. Always raised: a raw string to `execute/1`, which cannot be
  run and must not be skipped, since the migration's later steps may depend
  on it.
- **The switch** is the repository's `:unsupported_ddl`: `:warn` (default)
  returns a `{:warning, message, []}` log per option passed over, which the
  Runner prints; `:ignore` returns none; `:raise` raises `ArgumentError`, for
  a CI that wants to know.
- **Mnesia options of a table** are `table(:posts, options: [...])`, a
  keyword list, as mongodb_ecto does: `disc_copies`, `ram_copies`,
  `disc_only_copies`, `type` (`:set` or `:ordered_set`; `:bag` breaks the
  primary key and raises), `load_order`, `majority`, `storage_properties`,
  `local_content`, `access_mode`. The default is
  `disc_copies: <nodes of the repository>, type: :ordered_set`, as the old
  API's. A string in `options` is SQL and is passed over. ecto_sql types
  `options` as a string: dialyzer may warn in the application; the guide says
  so.
- **`references` registers a foreign key**, checked on insert and update as
  today's. The new form names tables and columns, not `%Source{}`: the
  sources are built when the constraint is checked, so a later `alter` (#12)
  cannot leave them stale. Today's form, already persisted by the old API,
  is still read. `on_delete` and `on_update` other than `:nothing` are passed
  over with a warning until #12, whatever `:unsupported_ddl` says: they are
  not unsupported, only not yet.
- **Dropping a table** deletes it, its row in `mnesia_id_seq` and its rows in
  `mnesia_constraints`. A foreign key of another table pointing to it is left
  to #12 (`:restrict` and `:cascade`).
- **At start, the repository waits for every table of the schema**
  (`:mnesia.system_info(:tables)`), within the repository's `timeout`, not
  only the adapter's own.
- **ecto_sql is an optional dependency, `~> 3.11`**, as Ecto. The adapter
  declares `@behaviour Ecto.Adapter.Migration` and defines its callbacks only
  when `Ecto.Adapter.Migration` is loaded, so an application without
  ecto_sql compiles without warnings. An application that migrates depends on
  ecto_sql itself.

## 6. Design

### 6.1 Source from a table

`Source.new/2` takes its `record_name`, `attributes` and `index` from
`:mnesia.table_info/2`, and its primary key from the table property, or from
the schema when there is none. With a schema, `source_field` and `loaded`
come from the schema as today; without one, every attribute but `__key__` is
a field of the same name, and a row is a list of values in the order
selected. The building moves out of `Connection.handle_call/3` into the
caller, so an error in it raises in the process that queried. The
`Connection.source/1` call and its ETS table, which is read and never
written, go; caching the sources is #7's to decide.

Ecto caches the prepared query per repository, and the prepared query holds
the layout of its tables: a table dropped and created again with its
attributes in another order is read with the old positions, silently (tried,
once 2.1 was done). Every DDL command therefore empties Ecto's query cache,
the ETS table `adapter_meta.cache` that `execute_ddl/3` is given.

`%Source{}` is persisted inside the foreign keys of the old API: its fields
keep their names, and new ones are added, not renamed.

### 6.2 The migration commands

`execute_ddl/3` lives in a module of its own (`Ecto.Adapters.Mnesia.DDL`,
internal) and runs outside any transaction:

| Command | Mnesia |
|---|---|
| `{:create, table, subcommands}` | `create_table/2` with the attributes of the `:add` subcommands in order (`__key__` first if the key is composite), record name the table's name, the options of §5; `write_table_property/2`; `wait_for_tables/2` |
| `{:create_if_not_exists, …}` | the same, `:ok` when it exists, whatever its layout (as in SQL) |
| `{:drop, table, :restrict}` | `delete_table/1`, then its rows of `mnesia_id_seq` and `mnesia_constraints` |
| `{:drop_if_exists, table, :restrict}` | the same, `:ok` when it does not exist |
| `{:create, index}`, `{:create_if_not_exists, index}` | `add_table_index/2` for each column not yet indexed; the index's name and columns added to the table property |
| `{:drop, index, :restrict}`, `{:drop_if_exists, …}` | the name removed from the property; `del_table_index/2` for each column no other Ecto index of the table still uses |
| `{:add, column, %Reference{}, opts}` in a `create` | a column, and a foreign key registered after the table is created |
| `{:alter, …}`, `unique: true`, `{:create, %Constraint{}}`, `:cascade` | `ArgumentError`, until #12 |
| a raw string | `ArgumentError` |

Indexes are counted by column because Mnesia has one index per attribute and
no name: two Ecto indexes sharing a column must not lose it when one is
dropped.

### 6.3 Options passed over

Under `:unsupported_ddl`, one log per option met, naming the table, the
column or index, and the option:

- **table:** `prefix`, `comment`, `engine`, `modifiers`, `options` when a
  string;
- **column:** `default`, `null`, `size`, `precision`, `scale`, `comment`,
  `after`, `collation`, `generated`, `start_value`, `increment`, `fields`,
  and the column's type, which Mnesia does not keep: the type is never
  warned about, it is documented. `timestamps()` gives its columns
  `null: false`, so it is passed over twice under `:warn`;
- **index:** `concurrently`, `using`, `include`, `only`, `nulls_distinct`,
  `where` (the column is indexed whole), `comment`, `options`, `prefix`, and
  the direction of a column (`{:desc, :title}`); a column given as an SQL
  expression (a string) raises;
- **reference:** `on_delete` and `on_update` other than `:nothing` (always
  warned, §5), `validate`, `match`, `with`, `prefix`.

The list is the table of the guide, and a test walks it.

### 6.4 Lock, transactions, start

`lock_for_migrations/3` and `supports_ddl_transaction?/0` as decided. At
start, `Connection` waits for all tables of `:mnesia.system_info(:tables)`
but `schema`; `Migrator.run/3`'s `sync` option becomes useless and goes with
the old API in #12.

### 6.5 The example

`examples/blog`, a Mix project of its own that depends on the repository by
path, on `ecto ~> 3.15` and `ecto_sql ~> 3.15`, with a repository on Mnesia
and three migrations: `posts`, `comments` (referencing `posts`, an index on
`post_id`), and an index on `posts.title`. Its tests, in a VM started after
the migrations, insert, read with a preload, and check the foreign key. CI
runs, in it: `mix ecto.create`, `mix ecto.migrate`, `mix test`,
`mix ecto.rollback --all`, then checks that only `schema_migrations` and the
adapter's own tables are left. The example is what the guide (#13) quotes and
what the release (#14) installs from Hex.

## 7. Tests

- ExUnit in the repository, against Mnesia, for each command of §6.2 and
  each option of §6.3, through `Ecto.Migrator.run/4` with migration modules
  defined in the tests, not by calling `execute_ddl/3` directly, so that
  what ecto_sql sends is what is tested.
- A table created by a migration with its columns in another order than the
  schema's fields, and one with a composite key, read and written through a
  schema.
- Queries without a schema: `select`, `where` with `type/2`, `delete_all`.
- Two migrators at once (two processes, one `:global` lock): the second waits,
  then finds the first's version recorded.
- The example in CI (§6.5).

## 8. Checks

Each task passes, on the newest toolchain, `mix compile --warnings-as-errors`
with and without ecto_sql in the dependencies, `mix test`,
`mix format --check-formatted`, `mix credo --strict`, `mix dialyzer`, and the
CI of task 1.4. The lowest job of 1.4 resolves ecto_sql 3.11 with Ecto 3.11.

## 9. Tasks

Workstream 2 — Migrations, repository ecto3_mnesia.

| Task | Outcome | Requires |
|---|---|---|
| 2.1 | A table's layout is read from Mnesia: records written with the table's record name and attributes, mapped to a schema by name, or read without a schema; `type/2` in queries; the source built in the caller, not in `Connection` | 1.2 |
| 2.2 | `mix ecto.migrate` and `mix ecto.rollback` run on Mnesia: ecto_sql optional, `schema_migrations` created, versions recorded and removed, `lock_for_migrations/3` (#4), `supports_ddl_transaction?/0` (#5) | 2.1 |
| 2.3 | Migrations create and drop tables and indexes: the commands of §6.2 but references, the table property, Mnesia options, the passing over of §6.3 under `:unsupported_ddl`, the "not yet" errors; at start, every table is waited for | 2.2 |
| 2.4 | `references` in a migration registers a foreign key: the form by names, checked on insert and update, removed with its table | 2.3 |
| 2.5 | `examples/blog` migrates, runs and rolls back in CI; the README's section on migrations | 2.4, 1.4 |

Issues #4 and #5 are 2.2's; #6 (`execute_ddl/3`) is 2.3 and 2.4, its
`alter`, unique indexes and constraints going to #12.

The feature is done when the job of 2.5 is green.
