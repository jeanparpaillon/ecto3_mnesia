![Tests](https://github.com/jeanparpaillon/ecto3_mnesia/actions/workflows/ci.yml/badge.svg)

# Ecto Mnesia Adapter

An [Ecto](https://hexdocs.pm/ecto) adapter for
[Mnesia](https://www.erlang.org/doc/apps/mnesia/mnesia.html), the
distributed database that comes with Erlang/OTP. Schemas, changesets,
queries, preloads and transactions work on the tables of Mnesia, and the
migrations of ecto_sql create and drop them. A query costs a small factor
of the same read written by hand with Mnesia, which the guides measure.

It is for an application that keeps its data in Mnesia, in its own nodes,
with no database server to run. [What Mnesia changes](guides/mnesia.md) says
what differs from an SQL adapter, and what is not supported: read it to
know whether it fits your application.

## Getting started

Requires Ecto 3.11 or later, Elixir 1.15 or later and Erlang/OTP 25 or later.
CI tests the lowest and the newest of each: Ecto 3.11 on Elixir 1.15 and OTP
25, and Ecto 3.15 on Elixir 1.20 and OTP 29.

<!-- not in the examples: the example depends on the adapter of its repository by path -->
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

## Guides

- [Getting started](guides/getting-started.md): from `mix new` to a
  repository that migrates, writes, reads and is tested.
- [Migrations](guides/migrations.md): what each command of ecto_sql does on
  Mnesia, what it passes over, and what it refuses.
- [What Mnesia changes](guides/mnesia.md): records, values, nodes,
  transactions, how a query reads and what it costs, and what is not
  supported.
- `Ecto.Adapters.Mnesia`: the options of the repository and of a table, and
  what every 1.x keeps.

## With a coding agent

The package holds `usage-rules.md`, a summary of the guides for a coding
agent: what code written for an SQL adapter gets wrong on Mnesia.
[usage_rules](https://hexdocs.pm/usage_rules) copies it into the `AGENTS.md`
of your project, and leaves the rest of that file as it is. In `mix.exs`, a
dependency, then an entry in `project/0`:

<!-- not in the examples: the example has no coding agent, and syncs no rules -->
```elixir
{:usage_rules, "~> 1.3", only: :dev, runtime: false}
```

<!-- not in the examples: the example has no coding agent, and syncs no rules -->
```elixir
usage_rules: [file: "AGENTS.md", usage_rules: [:ecto3_mnesia]]
```

Then, and again after each update of ecto3_mnesia, `mix usage_rules.sync`
shows what it is about to write, and asks; in a script, it needs `--yes`.

## Upgrading

- [From 0.3 to 1.0](guides/upgrading.md): the requirements, a migration
  per table in place of `mix mnesia.migrate`, and what behaves otherwise.
- [From 0.2 to 0.3](guides/migrate_to_03.md): a script for the records of
  0.2.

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
