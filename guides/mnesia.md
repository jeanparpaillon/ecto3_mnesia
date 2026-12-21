# What Mnesia changes

An application on this adapter is written as on any Ecto adapter: schemas,
changesets, queries, preloads, transactions. This guide says where Mnesia
makes a difference, and what is not supported. The Mnesia
[documentation](https://www.erlang.org/doc/apps/mnesia/mnesia.html) says
what it is good at, and what it is not; read it before you choose it for
an application.

## What works

- **Queries:** `where` with `and`, `or`, `in` and parameters; `select`;
  `order_by` on one field or several; `limit` and `offset`; joins one level
  deep; queries on a table without a schema, `from(m in "table", …)`.
- **Writes:** `insert`, `insert_all`, `update`, `update_all`, `delete` and
  `delete_all`; ids generated as integers or as binary ids; `on_conflict`
  with `:raise`, `:nothing`, `:replace_all`, `{:replace, fields}` or
  `{:replace_all_except, fields}`, on the primary key or on a unique index,
  which `conflict_target` names by its columns.
- **Constraints:** the primary key, unique indexes and foreign keys, with
  their `on_delete` and `on_update`, each reported to a changeset that
  declares it ([Migrations](migrations.md)).
- **Associations:** `belongs_to`, `has_one` and `has_many`, with their
  preloads.
- **Transactions:** `Repo.transaction/2` and `Repo.rollback/1`.

## Tables and records

A table is created by a migration, and its records are named after it. The
adapter reads the layout of a table from Mnesia, its attributes and its
record name, and maps the fields of a schema to the attributes of the same
name, in any order. A field that is not an attribute of the table raises,
naming both. An attribute that the schema does not have is `nil` when a
record is inserted.

A table that a migration did not make, by 0.3 or by hand with
`:mnesia.create_table/2`, works the same way: its record name and its
attributes are read from Mnesia, and its primary key from the schema. A
table that does not exist raises `Ecto.Adapters.Mnesia.Error` with
`{:no_exists, table}`.

## Values

Mnesia stores any Erlang term, and keeps no column type. A value is stored
as Ecto gives it to the adapter: a string as a binary, a `Decimal` as its
struct, a map as a map. Dates and times are stored as integers, so that
they sort and compare as numbers:

| Ecto type | Stored as |
|---|---|
| `:utc_datetime`, `:naive_datetime` | seconds since the Unix epoch |
| `:utc_datetime_usec`, `:naive_datetime_usec` | microseconds since the Unix epoch |
| `:date` | days since year 0 (`:calendar.date_to_gregorian_days/1`) |
| `:time` | seconds since midnight |
| `:time_usec` | microseconds since midnight |

A naive datetime is taken as UTC. Code that reads the tables with Mnesia
directly, not through Ecto, finds those integers.

## Nodes and copies

`mix ecto.create` creates the schema of Mnesia on the `:nodes` of the
repository, by default the node that runs it. A table that a migration
creates has a copy on disc on each of those nodes, unless its `options:`
name other nodes, or `ram_copies`. Mnesia keeps the copies in step.
`Ecto.Adapters.Mnesia` describes the options under "Options" and "Table
options".

A write reaches the disc up to two seconds after it returns: Mnesia writes
the log of a commit with a delay. A VM that stops its applications, as a
release does on `stop`, writes the log first, but one that halts without
stopping them loses the writes of its last two seconds on that node: a
crash of the VM, a kill by the system, `System.halt/1`, a power loss. A
copy of the table on another of the `:nodes` of the repository keeps them.

`durable_writes: true`, in the configuration of the repository, makes each
write wait for the disc before it returns, `Repo.transaction/2` once it
commits. It costs a write to disc for each: milliseconds, where a write
costs microseconds. Without it, `mix run` halts after its script, and a
script that writes ends with `:mnesia.sync_log()`, as the example's
`scripts/insert_posts.exs` does.

When the repository starts, it waits for every table of Mnesia to be
loaded, within its `:timeout`, 15 seconds by default. A table on disc is
loaded after Mnesia starts, and a query that ran before would find no
table. A repository whose tables are not loaded in time does not start,
and neither does one whose storage `mix ecto.create` has not created.

## Transactions

`Repo.transaction/2` is a transaction of Mnesia, and so is each query and
each write outside one.

- **Mnesia may run a transaction more than once.** When two transactions
  want the same lock, Mnesia restarts one of them, from the start of its
  function. A side effect inside `Repo.transaction/2`, such as a message
  sent or a file written, may then happen twice. Keep side effects out of
  the function, after it returns.
- **`Repo.rollback/1`** ends the transaction, and `Repo.transaction/2`
  returns `{:error, value}`.
- **An exception** raised inside the function rolls the transaction back,
  and is raised again as it was. When Mnesia aborts for a reason of its
  own, a node down or a table that does not exist,
  `Ecto.Adapters.Mnesia.Error` is raised, with Mnesia's reason.
- **A write that breaks a constraint** writes nothing. The changeset gets
  the error when it declares the constraint, and `Ecto.ConstraintError` is
  raised otherwise. `Repo.insert_all/3`, `Repo.update_all/3` and
  `Repo.delete_all/2` write none of their records when one of them breaks
  a constraint, and raise `Ecto.Adapters.Mnesia.Error` with
  `{:invalid, constraints}`.

## How a query reads

A query on one table, or whose joins are inner or cross joins, is a match
specification of Mnesia, built once, when Ecto prepares the query:

- a `where` with `==` or `in` on the primary key reads the records by key;
- else, `==` or `in` on an indexed column reads them through the index;
- anything else reads the whole table.

A joined table is read by key, or through an index, when the `on` of the
join is an equality on that column; otherwise the adapter builds a map of
the table once for the query. So index the columns you filter or join on
([Migrations](migrations.md#indexes)).

What a query costs through Ecto, as a factor of the same read or write
written by hand with Mnesia: inside a transaction, the records turned into
structs; for the join, a QLC query written by hand. Measured with the
benchmark of this repository on 2026-12-21, at commit
[`e07ce8d`](https://github.com/jeanparpaillon/ecto3_mnesia/tree/e07ce8dc8b241ec390a242880c5f56fa701bb18d):
Ecto 3.15.0, Elixir 1.20.2, Erlang/OTP 29.0.3, a `disc_copies` `ordered_set`
table of 1000 rows with two indexed fields, 100 queries a sample.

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

Ecto adds about 5 µs to a query, and about 2 µs to each row it loads,
whatever the adapter: most of the factor of a fast read. The factor of a
query moves by up to ±0.4 from one run to another. To measure on your
machine, in a clone of the repository:

```sh
mix deps.get
mix benchmark                 # every kind of query
mix benchmark get.id join     # some of them
```

[`docs/performance.md`](https://github.com/jeanparpaillon/ecto3_mnesia/blob/master/docs/performance.md),
in the repository, says how each kind of query is run, and why.

## Not supported

- **SQL.** `fragment/1` in a query is not supported, and SQL given to
  `execute/1` in a migration raises.
- **Aggregates**, `Repo.aggregate/3` or `count/1` in a `select`, raise
  `Ecto.QueryError`.
- **A `left_join`** returns the rows of an inner join.
- **Joins deeper than one level**, and `many_to_many` associations.
- **`Repo.insert_all/3` with `:placeholders`** raises an `ArgumentError`.
- **`on_conflict` given as a query or a keyword list**, such as
  `[inc: [count: 1]]`, and a `conflict_target` of `{:unsafe_fragment, _}`,
  raise an `ArgumentError`.
- **`Repo.delete_all/2` of a query with a `select`** deletes by the first
  value selected, which must be the primary key.
- **`Repo.stream/2`** reads every row in one transaction, then gives them:
  it does not save memory over `Repo.all/2`.
- **A sandbox for tests.** `Ecto.Adapters.SQL.Sandbox` is for SQL databases:
  [Getting started](getting-started.md#tests) says how to test.
