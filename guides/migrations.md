# Migrations

The migrations of ecto_sql run on Mnesia: `mix ecto.create`,
`mix ecto.migrate`, `mix ecto.rollback` and `mix ecto.gen.migration` work as
on any ecto_sql adapter. An application that migrates depends on ecto_sql
itself, as [Getting started](getting-started.md) shows. This guide says what
each command does on Mnesia, what it passes over, and what it refuses.

Mnesia is not SQL. A table is a set of records, keyed by their first
attribute. It keeps no column type, no default, and no `NULL` constraint,
and its indexes are one per attribute, with no name. The adapter keeps what
Mnesia does not, such as the primary key, the indexes by name, the defaults
and the foreign keys, in a property of each table and in its own table
`mnesia_constraints`.

## Running migrations

- **No transaction.** Mnesia cannot create a table inside a transaction, so
  each command of a migration runs on its own. A migration that fails part
  way leaves the commands before it done.
- **One migrator at a time.** A migration takes a lock over the `:nodes` of
  the repository, which share the schema of Mnesia.
- **`execute/1`** takes a function, which runs as any other code. SQL given
  as a string always raises: it can neither run nor be skipped, since the
  rest of the migration may depend on it.

## Tables

`create table` creates a Mnesia table whose attributes are the columns, in
the order of the migration, its primary key first:

```elixir
    # Mnesia options: comments are read by post, never in the order of
    # their id, so a :set rather than the default :ordered_set.
    create table(:comments, options: [type: :set]) do
      add :body, :text
      add :post_id, references(:posts, on_delete: :delete_all)
    end
```

- **A primary key, and a column beside it.** Mnesia keys a record by its
  first attribute: a table without a primary key raises, and so does a table
  of its key alone. With several `primary_key: true` columns, the first
  attribute is `__key__`, the tuple of their values.
- **Table options** are the options of Mnesia, as a keyword list:
  `:disc_copies`, `:ram_copies`, `:disc_only_copies`, `:type` (`:set` or
  `:ordered_set`), `:load_order`, `:majority`, `:storage_properties`,
  `:local_content` and `:access_mode`. A table is in `disc_copies` on the
  `:nodes` of the repository, as an `:ordered_set`, unless they say
  otherwise. `Ecto.Adapters.Mnesia` describes each one under "Table
  options".
- **`create_if_not_exists`** leaves a table that exists as it is, whatever
  its columns.
- **`drop`** and **`drop_if_exists`** delete the table, its records, the
  counter of its ids and its foreign keys. A foreign key of another table
  to it makes them raise, unless `mode: :cascade`, which drops those
  foreign keys and keeps their records. `drop index … mode: :cascade` is a
  plain drop: nothing in Mnesia depends on an index.

ecto_sql types `options:` as a string, the SQL of a table. Dialyzer may
warn about a keyword list in a migration of your application. The warning
is about the type only: the adapter reads the list.

## Indexes

`create index` adds a Mnesia index on each of its columns, but the primary
key, which Mnesia reads by key already:

```elixir
    create index(:posts, [:title])
```

The adapter keeps the index by its name, so that `drop index` and
`rename index … to: …` find it. Two indexes that share a column share its
Mnesia index, which stays until the last of them is dropped. A query uses
an index when its `where` holds `==` or `in` on an indexed column, as
[What Mnesia changes](mnesia.md) says.

### Unique indexes

`create unique_index(:users, [:email])` is checked by the adapter, on
insert, update and `update_all`. A changeset that declares
`unique_constraint(:email)` gets the error; without it,
`Ecto.ConstraintError` is raised. The error is named as ecto_sql names the
index, `users_email_index` here, which is also the default of
`unique_constraint/3`.

- **`nil` is distinct from `nil`**, as in SQL: a record with `nil` in a
  column of the index is not checked against it. `nulls_distinct: false`
  makes `nil` a value like any other.
- **Creating one checks the records already in the table.** On a
  duplicate, it raises with the values, and leaves no index.
- **`where:` raises.** A partial index is an SQL expression, and leaving it
  out would refuse the records it does not cover.
- **Writes to a table with a unique index are serialised.** The check reads
  the table through an index with a lock on the whole table: of two
  transactions that write the same value, the second waits, then sees the
  first's record and is refused.
- **`on_conflict` acts on a unique index** as on the primary key.
  `on_conflict: :nothing` skips a record that conflicts on either; a
  `conflict_target` names the primary key or one unique index by its
  columns, in any order, and only that one is then a conflict.

## Foreign keys

`references/2` registers a foreign key. It is checked on insert and update:
a record whose column names no record of the referenced table is refused,
and one whose column is `nil` references nothing, and passes. A changeset
that declares `foreign_key_constraint/3` gets the error, named as ecto_sql
names it, `comments_post_id_fkey` for `post_id` of `comments`. `:name` and
`:column` are honoured.

The check reads the referenced table by key when the reference is to its
primary key, as it is by default; a reference to another column reads the
whole table. Index a foreign key that you filter on, as the example indexes
`post_id`: a query on it without an index reads its whole table.

A record that a foreign key references cannot be deleted, nor its
referenced column changed, while a record holds its value: the delete or
the update gets the error of the foreign key, which `no_assoc_constraint/3`
or `foreign_key_constraint/3` declares, as on SQL. `on_delete` and
`on_update` say otherwise:

| Option | On delete of the referenced record | On change of the referenced column |
|---|---|---|
| `:nothing` (the default), `:restrict` | refused | refused |
| `:delete_all` | the records that reference it are deleted, and what references them acts in turn | — |
| `:update_all` | — | the new value is written into them |
| `:nilify_all`, `{:nilify, columns}` | `nil` is written into the column, or into `columns` | `nil` is written into the column |
| `:default_all`, `{:default, columns}` | the `:default` of the column is written, or `nil` (ecto_sql 3.15) | — |

All of it runs in the transaction of the delete or the update: an action
refused anywhere, or a record it rewrites that breaks a constraint of its
own table, undoes the whole statement, `delete_all` and `update_all`
included. A cycle of `:delete_all` ends. Each action reads the records that
reference the value through an index of the column; **without one, it reads
the whole referencing table**, at each delete or update of a referenced
record. Index the column of a foreign key with an action, as the example
indexes `post_id`.

`drop constraint` drops a foreign key by its name,
`comments_post_id_fkey`, and `drop_if_exists constraint` does nothing for
one that does not exist. To change the action of a foreign key, drop it,
then `modify` the column with a new `references`. `create constraint`, a
check or an exclusion, is an SQL expression that Mnesia cannot run, and
raises: check the value in a changeset.

## Altering a table

`alter table` changes the columns of a table that holds records, with
`add`, `add_if_not_exists`, `modify`, `remove` and `remove_if_exists`, and
`rename table(:posts), :title, to: :headline` renames one. The example
adds a column to its posts, and makes their titles unique, once the table
holds posts:

```elixir
    # On a table that holds posts: each one is rewritten, published: false.
    alter table(:posts) do
      add :published, :boolean, default: false
    end

    # Titles become unique. The unique index takes the name of the index of
    # the third migration, which goes first; creating it checks the posts
    # already there.
    drop index(:posts, [:title])
    create unique_index(:posts, [:title])
```

- **`add` and `remove` rewrite every record of the table**, with
  `:mnesia.transform_table/3`: `add` writes the column's `:default`, or
  `nil`, into each record, and `remove` takes the column out of each. A large
  table takes as long as reading and writing all of it.
- **`modify` and `rename` rewrite no record.** Mnesia stores any value, so a
  change of type changes nothing; `modify` records a new `:default`, and a
  `references` in it registers the foreign key of the column, or replaces
  it. `rename` renames the attribute in place, and the indexes, the default
  and the foreign keys of the column follow.
- **`remove` drops the indexes that use the column**, as SQL does, and the
  foreign keys from it. A foreign key of another table to the column makes
  it raise: drop that one first.
- **A `references` in `add` or `modify` checks the records** already in the
  table, and raises on one that names no record, unless the reference has
  `validate: false`.
- **The whole `alter` is checked first.** Each subcommand runs on its own,
  and one done cannot be undone, so a column that does not exist, or any
  other mistake, raises before the first one runs.
- **The primary key never changes.** `add … primary_key: true`, the
  `remove` of a key column, and a `modify` that changes `:primary_key`
  raise. A key column may be renamed. To change the key, create a new table
  and copy the records in a migration.
- **A table cannot be renamed**: Mnesia has no rename, and a copy is neither
  atomic nor cheap. `rename table(…), to: table(…)` raises.
- **`:default`** is a value, kept for the column: `fragment/1` is SQL, and
  raises.

## What always raises

What Mnesia cannot do raises an `ArgumentError` before the command runs,
whatever `:unsupported_ddl` says, since passing over it would leave a table
other than the one the migration describes:

- **SQL**: `execute/1` with a string, a check or an exclusion of
  `create constraint`, a unique index with `where:`, a `fragment/1`
  default, and a column of an index given as a string. Mnesia runs no SQL,
  and leaving one out would accept records it refuses, or refuse records
  it accepts.
- **A table without a primary key**, or of its key alone: Mnesia keys a
  record by its first attribute.
- **A change of the primary key**: Mnesia keys every record by it, and has
  no way to change that in place.
- **Renaming a table**: Mnesia has no rename, and a copy is neither atomic
  nor cheap.
- **`type: :bag`**: a bag holds several records under one key, which a
  primary key forbids.
- **Dropping a table that another references**, without `mode: :cascade`:
  its foreign keys would reference nothing.

## What costs

- **`add` and `remove` rewrite every record** of their table, and a large
  one takes as long as reading and writing all of it.
- **Creating a unique index reads every record** of its table, and **the
  writes to a table with a unique index are serialised**, each locking the
  table while it checks the index.
- **A foreign key without an index** costs a read of its whole table at
  each delete or update of a record it references, when it has an
  `on_delete` or an `on_update`, and at each query that filters on it.
  Index the column of a foreign key, as the example indexes `post_id`.

## What Mnesia has no use for

Mnesia keeps no column type, so `:string`, `:text` or `:integer` only tell
the reader what a column holds; a record stores any value. The other options
of SQL are passed over as the repository's `:unsupported_ddl` says:

```elixir
config :blog, Blog.Repo,
  # What Mnesia has no use for, such as the `null: false` of `timestamps()`:
  # :warn (the default) logs it, :ignore does not, :raise refuses the
  # migration.
  unsupported_ddl: :warn
```

`:raise` refuses the migration before anything is done. What is passed
over:

| Of | Options |
|---|---|
| a table | `:prefix`, `:comment`, `:engine`, `:modifiers`, and `:options` given as a string |
| a column | `:null`, `:size`, `:precision`, `:scale`, `:comment`, `:after`, `:collation`, `:generated`, `:start_value`, `:increment`, `:fields` |
| an index | `:concurrently`, `:using`, `:include`, `:only`, `:comment`, `:options`, `:prefix`, `:where` of an index that is not unique (the column is indexed whole), and the direction of a column, `{:desc, :title}` |
| a reference | `:match`, `:with`, `:prefix`, and `:validate` in `create table`, whose table holds no record yet |

`timestamps()` gives its columns `null: false`, so `:warn` logs it once for
each of them. A column of an index given as an SQL expression, a string,
raises.
