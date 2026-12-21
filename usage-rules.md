# Rules for using ecto3_mnesia

`ecto3_mnesia` is an Ecto adapter for Mnesia, the database of Erlang/OTP:
`adapter: Ecto.Adapters.Mnesia` in `use Ecto.Repo`. Mnesia is not SQL, and
these rules are what code written for an SQL adapter gets wrong. The guides
on [HexDocs](https://hexdocs.pm/ecto3_mnesia) say more:
[Getting started](https://hexdocs.pm/ecto3_mnesia/getting-started.html),
[Migrations](https://hexdocs.pm/ecto3_mnesia/migrations.html) and
[What Mnesia changes](https://hexdocs.pm/ecto3_mnesia/mnesia.html).

- **Public modules:** `Ecto.Adapters.Mnesia`, with the options of a
  repository and of a table, and `Ecto.Adapters.Mnesia.Error`; no other.
- **The old API is gone:** `mix mnesia.migrate`,
  `Ecto.Adapters.Mnesia.Migration` and `__record_name__/0`. ecto_sql's
  `mix ecto.create`, `mix ecto.migrate` and `mix ecto.rollback` do it all,
  with `ecto_sql` in the dependencies.
- The repository waits at start for every table to load, within its
  `:timeout`. It does not start before `mix ecto.create` has made its
  storage, in the `:dir` of `:mnesia`: give each environment its own.

## Tables come from migrations

- Each table has a primary key and at least one other column. With several
  primary key columns, the key is the tuple of their values.
- `options:` of `table/2` is a keyword list of Mnesia's options, not SQL.
  Dialyzer may warn about its type; the adapter reads the list:

```elixir
    create table(:comments, options: [type: :set]) do
      add :body, :text
      add :post_id, references(:posts, on_delete: :delete_all)
    end
```

- Mnesia keeps no column type or `NULL` constraint; the adapter keeps
  `:default`. `null:`, `:size` and the like are passed over as
  `:unsupported_ddl` says:

```elixir
config :blog, Blog.Repo,
  # What Mnesia has no use for, such as the `null: false` of `timestamps()`:
  # :warn (the default) logs it, :ignore does not, :raise refuses the
  # migration.
  unsupported_ddl: :warn
```

- A migration runs without a transaction: a failure leaves the commands
  before it done. `execute/1` takes a function; SQL as a string raises.
- `alter table` works on a table that holds records: `add` and `remove`
  rewrite every record, `modify` and `rename` none. Changing the primary
  key, renaming a table, a `fragment` default and `create constraint` raise.
- `:nothing` refuses to delete a referenced record, as on SQL; `on_delete`
  and `on_update` act. Index a foreign key: an action reads its table.
- `create unique_index` is checked by the adapter, and serialises the
  writes to its table; `where:` raises.

## Queries

- **No SQL**: no `fragment/1`, no `Ecto.Adapters.SQL.query/4`.
- **No aggregates**: `Repo.aggregate/3`, and `count/1` in a `select`, raise
  `Ecto.QueryError`.
- **A `left_join` returns the rows of an inner join**: it cannot find
  records without a match. Joins go one level deep; there is no
  `many_to_many`.
- **Index what you filter and join on.** `==` or `in` on the primary key
  reads by key, on an indexed column through the index; anything else reads
  the whole table. Add a `create index` for each such column.
- `Repo.stream/2` reads every row before it gives the first.
- `Repo.insert_all/3` takes no `:placeholders`. `on_conflict` is `:raise`,
  `:nothing`, `:replace_all`, `{:replace, fields}` or
  `{:replace_all_except, fields}`, never a query or a keyword list such as
  `[inc: …]`. `Repo.delete_all/2` with a `select` must select the key first.
- Dates and times are stored as integers: code that reads the tables with
  `:mnesia` directly, not through Ecto, finds those.

## Writes and constraints

- Declare `unique_constraint/3`, `foreign_key_constraint/3` and
  `no_assoc_constraint/3` in the changeset to get `{:error, changeset}`;
  without them, `Ecto.ConstraintError` is raised. Their names are ecto_sql's
  defaults (`users_email_index`, `comments_post_id_fkey`).
- `Repo.insert_all/3` writes none of its records if one breaks a
  constraint, and raises `Ecto.Adapters.Mnesia.Error`.

## Transactions

- **Mnesia may run the function of `Repo.transaction/2` more than once.**
  No side effect inside it: send messages, write files and call services
  after it returns.
- `Ecto.Adapters.Mnesia.Error` is raised when Mnesia aborts for its own
  reason (a node down, `{:no_exists, table}`); its `reason` is Mnesia's.
- A write is on disc up to 2 s after it returns, and a halt loses it then;
  `durable_writes: true` in the repository waits for the disc, in ms.

## Tests

- No sandbox: `Ecto.Adapters.SQL.Sandbox` does not work on Mnesia. Tests
  that share tables are `async: false`, and empty them in `setup`, where
  `on_delete: :delete_all` takes the comments with their posts:

```elixir
  setup do
    # The comments go with their posts: on_delete: :delete_all.
    Repo.delete_all(Post)
    :ok
  end
```

- Alias `test` to `["ecto.create --quiet", "ecto.migrate --quiet", "test"]`
  in `mix.exs`, so that the tables exist before the tests run.
