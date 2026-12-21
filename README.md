![Tests](https://github.com/jeanparpaillon/ecto3_mnesia/actions/workflows/ci.yml/badge.svg)

# Ecto Mnesia Adapter
This adapter brings the strength of Ecto providing validation, and persistance layer to interact to Mnesia databases.

Mnesia is Distributed Database Management System shipped with Erlang runtime. Be aware of strengths and weaknesses listed in [erlang documentation](https://erlang.org/doc/man/mnesia.html) and read the [known issues](#known-issues) to be sure the solution is adapted for your use case.


## What works
1. Queries
- [x] Basic all queries
- [x] Select queries
- [x] Simple where queries
- [x] and/or/in in where clauses
- [x] Bindings
- [ ] Fragments
- [x] Limit/Offset queries
- [x] Sort by one field
- [x] Sort by multiple fields
- [x] One level joins
- [ ] Deeper joins

2. Writing operations
- [x] insert/insert_all
- [x] update/update_all
- [x] delete/delete_all
- [x] Auto incremented ids
- [x] Binary ids
- [ ] Delete without primary key
- [x] Unique constraint (primary keys)
- [x] Unique constraint (arbitrary fields), from a unique index
- [x] on_conflict (raise, nothing, replace), on the primary key or a unique index

3. Associations
- [x] has_one associations
- [x] has_many associations
- [x] belongs_to associations
- [ ] many_to_many associations

4. Transactions
- [x] Create transactions
- [x] Rollback transactions

## Query speed

What a query costs through Ecto, as a factor of the same read or write
written by hand with Mnesia: inside a transaction, the records turned into
structs; for the join, a QLC query written by hand. Measured with the
benchmark of this repository (below) on 2026-12-21, at commit [`e07ce8d`](https://github.com/jeanparpaillon/ecto3_mnesia/tree/e07ce8dc8b241ec390a242880c5f56fa701bb18d): Ecto 3.15.0, Elixir 1.20.2,
Erlang/OTP 29.0.3, a `disc_copies` `ordered_set` table of 1000 rows with two
indexed fields, 100 queries a sample.

| Query | by hand | through Ecto | factor |
|---|---:|---:|---:|
| `Repo.get/2`, by key | 9.7 µs | 14.6 µs | ×1.5 |
| `Repo.get_by/2` on an indexed integer | 10.5 µs | 16.8 µs | ×1.6 |
| `Repo.get_by/2` on an indexed string | 10.3 µs | 16.3 µs | ×1.6 |
| `Repo.get_by/2` on an integer without index (a scan) | 25.4 µs | 37.8 µs | ×1.5 |
| `Repo.get_by/2` on a string without index (a scan) | 30.9 µs | 41.3 µs | ×1.3 |
| `in ^list` of 10 values on an indexed field (a preload) | 33.8 µs | 72.6 µs | ×2.1 |
| `order_by` and `limit: 10` on a field without index | 106.5 µs | 107.8 µs | ×1.0 |
| a join, by key on one side and by an indexed field on the other | 18.0 µs | 29.2 µs | ×1.6 |
| `Repo.update/2` | 17.7 µs | 35.6 µs | ×2.0 |
| `Repo.delete/2` | 17.8 µs | 23.8 µs | ×1.3 |
| `Repo.update_all/3` of one row, through an index | 23.6 µs | 34.1 µs | ×1.4 |
| `Repo.delete_all/2` of one row, through an index | 26.8 µs | 31.7 µs | ×1.2 |

A query reads by key, or through an index, when its `where` holds `==` or
`in` on the key or on an indexed field; anything else reads the whole table
with a match specification. Ecto adds about 5 µs to a query, and about 2 µs
to each row it loads, whatever the adapter: most of the factor of a fast
read. The factor of a query moves by up to ±0.4 from one run to another.

To measure on your machine, in a clone of this repository:

```sh
mix deps.get
mix benchmark                 # every kind of query
mix benchmark get.id join     # some of them
```

[`docs/performance.md`](https://github.com/jeanparpaillon/ecto3_mnesia/blob/master/docs/performance.md) says how each query is run,
and why.

## Getting started

Requires Ecto 3.11 or later, Elixir 1.15 or later and Erlang/OTP 25 or later.
CI tests the lowest and the newest of each: Ecto 3.11 on Elixir 1.15 and OTP
25, and Ecto 3.15 on Elixir 1.20 and OTP 29.

<!-- not in examples/blog: the example depends on the adapter of its repository by path -->
```elixir
  defp deps do
    [
      {:ecto3_mnesia, "~> 1.0"},
      {:ecto, "~> 3.15"},
      {:ecto_sql, "~> 3.15"}
    ]
  end
```

[Getting started](guides/getting-started.md) goes from `mix new` to a
repository that migrates, writes, reads and is tested, and the options of
the repository are those of `Ecto.Adapters.Mnesia`.

## Migrations

`mix ecto.create`, `mix ecto.migrate` and `mix ecto.rollback` run on Mnesia, as
on any ecto_sql adapter, and the application depends on ecto_sql itself.

[`examples/blog`](https://github.com/jeanparpaillon/ecto3_mnesia/tree/master/examples/blog) is an application that does it, and CI runs
it on every push. Its migrations:

```elixir
defmodule Blog.Repo.Migrations.CreatePosts do
  use Ecto.Migration

  def change do
    create table(:posts) do
      add :title, :string
      add :body, :text

      timestamps()
    end
  end
end
```

```elixir
defmodule Blog.Repo.Migrations.CreateComments do
  use Ecto.Migration

  def change do
    # Mnesia options: comments are read by post, never in the order of
    # their id, so a :set rather than the default :ordered_set.
    create table(:comments, options: [type: :set]) do
      add :body, :text
      add :post_id, references(:posts)
    end

    create index(:comments, [:post_id])
  end
end
```

- **Tables.** A table is keyed by its primary key, and needs one. It is on
  disc on the repository's `nodes`, an `ordered_set`, unless `options:` gives
  Mnesia options: `disc_copies`, `ram_copies`, `disc_only_copies`, `type`
  (`:set` or `:ordered_set`), `load_order`, `majority`, `storage_properties`,
  `local_content`, `access_mode`.
- **Indexes** are one Mnesia index per column.
- **A unique index** (`create unique_index`) is checked by the adapter on
  insert, update and `update_all`: a changeset with `unique_constraint/3`
  gets its error, named as ecto_sql names the index. `nil` is distinct from
  `nil`, unless the index has `nulls_distinct: false`. Creating one checks
  the records already in the table, and raises on a duplicate, leaving no
  index; one with `where:` raises. The check reads the table through an
  index with a lock on the whole table: **writes to a table with a unique
  index are serialised**. `on_conflict` acts on a unique index as on the
  primary key, and `conflict_target` names one by its columns.
- **`references/2`** registers a foreign key, checked on insert and on update:
  a changeset with `foreign_key_constraint/3` gets its error. `on_delete` and
  `on_update` are not supported yet, and log a warning.
- **Not supported yet**, and raising: `alter`, constraints,
  `drop` with `:cascade` ([#12](https://github.com/jeanparpaillon/ecto3_mnesia/issues/12)).
  SQL given to `execute/1` always raises; give it a function.
- **No transaction.** Mnesia cannot create a table inside one: each command
  of a migration runs on its own.

Mnesia keeps no column type, default, `null` or size, and has no use for
`comment`, `concurrently` or a partial index. What a migration gives of them is
passed over as the repository's `:unsupported_ddl` says:

```elixir
config :blog, Blog.Repo,
  # What Mnesia has no use for, such as the `null: false` of `timestamps()`:
  # :warn (the default) logs it, :ignore does not, :raise refuses the
  # migration.
  unsupported_ddl: :warn
```

The repository starts once every table of Mnesia is loaded, within its
`:timeout`.

## Known issues

- Delete queries using a select must include primary key (https://gitlab.com/patatoid/ecto3_mnesia/-/issues/9)
- Ecto 3.6 has introduced the possibility to send `placeholders` when using
  `Repo.insert_all` (see https://github.com/elixir-ecto/ecto_sql/pull/290).
  `placeholders` are not supported yet.
- Aggregates (`Repo.aggregate/3`, `count/1` in a `select`) are not supported,
  and raise `Ecto.QueryError`.
- A `left_join` returns the rows of an inner join.

## Migrate to 0.3

You can follow [these steps](guides/migrate_to_03.md) to migrate from 0.2 to 0.3 version as it provides some breaking changes.

## From the old API

`mix mnesia.migrate`, `Ecto.Adapters.Mnesia.Migration.create_table/2` and
`__record_name__/0` are gone: migrations create every table. An application
that created its tables with them writes a migration per table, with
`create_if_not_exists`, which leaves a table that exists as it is, its
records included:

<!-- not in examples/blog: the upgrade of an application made with the old API, which the example never used -->
```elixir
defmodule MyApp.Repo.Migrations.CreatePosts do
  use Ecto.Migration

  def change do
    create_if_not_exists table(:posts) do
      add :title, :string
    end
  end
end
```

Such a table keeps working as it was made: its record name (the schema's
module, or what `__record_name__/0` gave) and its attributes are read from
Mnesia, its primary key from the schema. The foreign keys that the old API
stored are converted when the repository starts, and checked as those of
`references/2`. A table that does not exist raises
`Ecto.Adapters.Mnesia.Error` with `{:no_exists, table}`.

## Tests

```sh
git clone https://github.com/jeanparpaillon/ecto3_mnesia.git
cd ecto3_mnesia
mix deps.get
mix test
```

## Thanks
Many thanks to the contributors of ecto_sql and ecto_mnesia for their work on those topics that have inspired some of the design of this library

## Contributing
Contributions of any kind are welcome :)
