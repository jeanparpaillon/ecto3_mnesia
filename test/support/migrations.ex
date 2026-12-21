defmodule Ecto.Adapters.Mnesia.Migrations do
  @moduledoc false
  # The tables of a test module, created as an application creates its own:
  # by ecto_sql migration modules, run through Ecto.Migrator.run/4.

  alias Ecto.Adapters.Mnesia.TestRepo

  @doc """
  Runs `migrations` up, in their order, from a clean state: the tables they
  name, the foreign keys of those tables and the versions recorded are gone
  first, so that a module can run them in each `setup`.
  """
  @spec up!([module()], [atom()]) :: :ok
  def up!(migrations, tables) do
    clean!(tables)

    versions =
      migrations
      |> Enum.with_index(1)
      |> Enum.map(fn {migration, version} -> {version, migration} end)

    applied = Ecto.Migrator.run(TestRepo, versions, :up, all: true, log: false)
    ^applied = Enum.map(versions, &elem(&1, 0))
    :ok
  end

  @doc """
  Creates `table` as 0.3 and its old API did, which no migration does: the
  schema's module as record name, a composite key as the tuple `:__key__`
  first, and no property, so that the primary key comes from the schema.
  """
  @spec create_as_0_3!(atom(), module(), [atom()]) :: :ok
  def create_as_0_3!(table, schema, attributes) do
    _ = :mnesia.delete_table(table)

    {:atomic, :ok} =
      :mnesia.create_table(table,
        attributes: attributes,
        record_name: schema,
        ram_copies: [node()],
        type: :ordered_set
      )

    :ok
  end

  @doc "Drops `tables`, their foreign keys and the versions recorded."
  @spec clean!([atom()]) :: :ok
  def clean!(tables) do
    for table <- [:schema_migrations | tables] do
      _ = :mnesia.delete_table(table)
      _ = :mnesia.dirty_delete(:mnesia_constraints, table)
    end

    :ok
  end
end
