# Getting started

This guide goes from a new project to a repository on Mnesia that migrates,
writes and reads, and is tested. Its code is the code of
[`examples/blog`](https://github.com/jeanparpaillon/ecto3_mnesia/tree/master/examples/blog),
an application that CI creates, migrates, tests and rolls back on every
push. Look there for a file in full.

You need Elixir 1.15 or later and Erlang/OTP 25 or later. Mnesia comes with
Erlang/OTP, so there is nothing else to install and no server to run.

## A new project

Mnesia is started by the repository, which runs in the supervision tree of
your application, so the project needs one:

```sh
mix new blog --sup
cd blog
```

## Dependencies

Add the adapter, Ecto, and ecto_sql, which runs the migrations, to
`mix.exs`:

<!-- not in examples/blog: the example depends on the adapter by path, its repository's or the package CI builds -->
```elixir
  defp deps do
    [
      {:ecto3_mnesia, "~> 1.0"},
      {:ecto, "~> 3.15"},
      {:ecto_sql, "~> 3.15"}
    ]
  end
```

Then fetch them with `mix deps.get`. Any Ecto from 3.11 on works, with the
ecto_sql of the same minor version.

## The repository

A repository uses the adapter as it would any other. In
`lib/blog/repo.ex`:

```elixir
defmodule Blog.Repo do
  use Ecto.Repo,
    otp_app: :blog,
    adapter: Ecto.Adapters.Mnesia
end
```

It starts in the supervision tree of the application: add `Blog.Repo` to the
children that `mix new --sup` wrote in `lib/blog/application.ex`. In the
example, it is the only one:

```elixir
    Supervisor.start_link([Blog.Repo], strategy: :one_for_one, name: Blog.Supervisor)
```

## Configuration

`mix new` writes no configuration: create `config/config.exs`. There, the
repository is registered for the Mix tasks of Ecto, and given its options:

```elixir
import Config

config :blog, ecto_repos: [Blog.Repo]

config :blog, Blog.Repo,
  # What Mnesia has no use for, such as the `null: false` of `timestamps()`:
  # :warn (the default) logs it, :ignore does not, :raise refuses the
  # migration.
  unsupported_ddl: :warn
```

Mnesia keeps its data in a directory. Give each environment its own, so
that the tests never touch the records you work with:

```elixir
# A directory of Mnesia for each environment, so that the tests never touch
# the records of :dev.
config :mnesia, dir: ~c"#{Path.expand("../_build/mnesia/#{config_env()}", __DIR__)}"
```

Without it, the directory is `priv/mnesia` in the directory of the
application. The other options of the repository, such as the nodes of a
cluster, are under "Options" in `Ecto.Adapters.Mnesia`.

The adapter logs each query at `:debug`, which Elixir prints by default. To
read only what matters:

```elixir
# The adapter logs each query at :debug.
config :logger, level: :info
```

## The storage

```sh
mix ecto.create
```

This creates the schema of Mnesia in that directory, with the two tables the
adapter keeps: `mnesia_id_seq`, for the ids it generates, and
`mnesia_constraints`, for the foreign keys. The repository does not start
before this has been done.

## Migrations

Tables are created by migrations, as on any ecto_sql adapter. Generate one
with `mix ecto.gen.migration create_posts`, and write it in the file it
creates in `priv/repo/migrations`:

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

A second migration creates the comments, with a reference to their post and
an index on it:

```elixir
defmodule Blog.Repo.Migrations.CreateComments do
  use Ecto.Migration

  def change do
    # Mnesia options: comments are read by post, never in the order of
    # their id, so a :set rather than the default :ordered_set.
    create table(:comments, options: [type: :set]) do
      add :body, :text
      add :post_id, references(:posts, on_delete: :delete_all)
    end

    create index(:comments, [:post_id])
  end
end
```

Then run them:

```sh
mix ecto.migrate
```

Mnesia keeps no column type, so `:string` and `:text` only tell the reader
what the column holds. `options:` takes the options of a Mnesia table:
here, a `:set` instead of an `:ordered_set`. A reference is a foreign key,
checked when a record is written: a comment names a post that exists, and
`on_delete: :delete_all` deletes the comments of a post deleted.
`mix ecto.rollback` undoes a migration.

A third migration indexes the titles of the posts, which the example reads
by title:

```elixir
    create index(:posts, [:title])
```

Later, with posts in the table, a fourth adds a column and makes the titles
unique. Each post already there is rewritten with the default of the new
column, and creating the unique index checks that no two of them share a
title:

```elixir
  def change do
    # On a table that holds posts: each one is rewritten, published: false.
    alter table(:posts) do
      add :published, :boolean, default: false
    end

    # Titles become unique. The unique index takes the name of the index of
    # the third migration, which goes first; creating it checks the posts
    # already there.
    drop index(:posts, [:title])
    create unique_index(:posts, [:title])
  end
```

What a migration can do on Mnesia, and what it costs, is described in
[Migrations](migrations.md).

## Schemas

Schemas are written as for any adapter, here in `lib/blog/post.ex` and
`lib/blog/comment.ex`. Each field maps to the column of the same name:

```elixir
defmodule Blog.Post do
  @moduledoc false
  use Ecto.Schema

  import Ecto.Changeset

  schema "posts" do
    field(:title, :string)
    field(:body, :string)
    field(:published, :boolean, default: false)
    has_many(:comments, Blog.Comment)

    timestamps()
  end

  def changeset(post, params) do
    post
    |> cast(params, [:title, :body, :published])
    |> validate_required([:title])
    |> unique_constraint(:title)
  end
end
```

```elixir
defmodule Blog.Comment do
  @moduledoc false
  use Ecto.Schema

  import Ecto.Changeset

  schema "comments" do
    field(:body, :string)
    belongs_to(:post, Blog.Post)
  end

  def changeset(comment, params) do
    comment
    |> cast(params, [:body, :post_id])
    |> validate_required([:body, :post_id])
    |> foreign_key_constraint(:post_id)
  end
end
```

## Writing and reading

Inserts, queries and preloads are those of Ecto. The code below is from the
tests of the example, `test/blog_test.exs`, which start with:

```elixir
  use ExUnit.Case, async: false

  import Ecto.Query, only: [from: 2]

  alias Blog.Comment
  alias Blog.Post
  alias Blog.Repo
```

In a test, or in `iex -S mix` after the same `import` and `alias`:

```elixir
    {:ok, post} = %Post{} |> Post.changeset(%{title: "Hello", body: "On Mnesia"}) |> Repo.insert()

    for body <- ["First", "Second"] do
      {:ok, _} = %Comment{} |> Comment.changeset(%{body: body, post_id: post.id}) |> Repo.insert()
    end

    read = Repo.one!(from(p in Post, where: p.id == ^post.id, preload: :comments))
```

A comment on a post that does not exist is refused by its foreign key. Its
changeset declares `foreign_key_constraint(:post_id)`, so the error is in the
changeset rather than raised:

```elixir
    changeset = Comment.changeset(%Comment{}, %{body: "Lost", post_id: -1})

    assert {:error, changeset} = Repo.insert(changeset)
    assert {"does not exist", _} = changeset.errors[:post_id]
```

A second post with the same title is refused by the unique index, which
`unique_constraint(:title)` turns into an error of the changeset:

```elixir
    assert {:error, changeset} = %Post{} |> Post.changeset(%{title: "Once"}) |> Repo.insert()
    assert {"has already been taken", _} = changeset.errors[:title]
```

A query reads by key, or through an index, when its `where` holds `==` or
`in` on the primary key or on an indexed column. Any other query reads the
whole table, so index what you filter on. What Ecto does on SQL and this
adapter does not is under "Limitations" in `Ecto.Adapters.Mnesia`.

## Tests

There is no sandbox: `Ecto.Adapters.SQL.Sandbox` is for SQL databases, and
cannot undo what a test wrote to Mnesia. Tests share the tables, so they
run one at a time, as `async: false` above says, and each starts by
emptying the tables:

```elixir
  setup do
    # The comments go with their posts: on_delete: :delete_all.
    Repo.delete_all(Post)
    :ok
  end
```

The tests need their tables, in the directory of `:test`. An alias in
`mix.exs` creates and migrates it before they run:

```elixir
  # The tests run on the directory of :test, created and migrated first.
  defp aliases do
    [test: ["ecto.create --quiet", "ecto.migrate --quiet", "test"]]
  end
```

with `aliases: aliases()` in `project/0`, beside `deps: deps()`. Then
`mix test` runs them.
