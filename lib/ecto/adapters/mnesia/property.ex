defmodule Ecto.Adapters.Mnesia.Property do
  @moduledoc false
  # What Mnesia does not keep of a table that a migration made, kept as its
  # user property :ecto3_mnesia (docs/migrations.md §4, docs/schema-changes.md
  # §3): the primary key, the Ecto indexes, the defaults of the columns.
  #
  # Persisted, so versioned: every version before the current one is read, and
  # given as the current one. A later version raises, rather than a unique
  # index it does not know being ignored.

  @property :ecto3_mnesia
  @version 2

  @type index :: %{columns: [atom()], unique: boolean(), nulls_distinct: boolean()}
  @type t :: %{
          version: 2,
          primary_key: [atom()],
          indexes: %{atom() => index()},
          defaults: %{atom() => term()}
        }

  @doc "The property of a new table."
  @spec new([atom()]) :: t()
  def new(primary_key),
    do: %{version: @version, primary_key: primary_key, indexes: %{}, defaults: %{}}

  @doc "An index, as the property keeps it."
  @spec index([atom()], boolean(), boolean()) :: index()
  def index(columns, unique, nulls_distinct),
    do: %{columns: columns, unique: unique, nulls_distinct: nulls_distinct}

  @doc "The user property that holds it, for :mnesia.create_table/2."
  @spec user_property(t()) :: {atom(), t()}
  def user_property(property), do: {@property, property}

  @doc "The property of `table`, or `:error` for a table no migration made."
  @spec fetch(atom()) :: {:ok, t()} | :error
  def fetch(table), do: table |> :mnesia.table_info(:user_properties) |> from_properties(table)

  @doc "The same, from the user properties of `table`."
  @spec from_properties([tuple()], atom()) :: {:ok, t()} | :error
  def from_properties(properties, table) do
    case List.keyfind(properties, @property, 0) do
      {@property, %{version: @version} = property} ->
        {:ok, property}

      # 2.3 to 4.1: an index is its columns, and none is unique.
      {@property, %{version: 1, primary_key: primary_key, indexes: indexes}} ->
        indexes = Map.new(indexes, fn {name, columns} -> {name, index(columns, false, true)} end)
        {:ok, %{new(primary_key) | indexes: indexes}}

      {@property, other} ->
        raise ArgumentError,
              "unknown metadata of ecto3_mnesia in table #{table}: #{inspect(other)}, " <>
                "written by a later version"

      nil ->
        :error
    end
  end

  @doc """
  The unique indexes of `table` that a write can violate, with their name as
  ecto_sql gives it: one that holds every column of the primary key cannot be.

  Read from the table at each write, in its transaction, not from a source
  built before it: an index created meanwhile is checked from the next write
  on, and the records written before are checked by its creation.
  """
  @spec unique_indexes(atom()) :: [{String.t(), [atom()], boolean()}]
  def unique_indexes(table) do
    case fetch(table) do
      {:ok, %{primary_key: primary_key, indexes: indexes}} ->
        for {name, %{unique: true, columns: columns} = index} <- indexes,
            primary_key -- columns != [],
            do: {Atom.to_string(name), columns, index.nulls_distinct}

      :error ->
        []
    end
  end
end
