defmodule Ecto.Adapters.Mnesia.Constraint do
  @moduledoc false
  # The constraints of a table, kept in mnesia_constraints, and the check of
  # a record against them.
  alias Ecto.Adapters.Mnesia.Constraint.Proto
  alias Ecto.Adapters.Mnesia.Constraint.Reference
  alias Ecto.Adapters.Mnesia.Constraint.Unique
  alias Ecto.Adapters.Mnesia.Property
  alias Ecto.Adapters.Mnesia.Record, as: Row
  alias Ecto.Adapters.Mnesia.Source

  import Record

  defrecord :mnesia_constraints, table: nil, constraint: nil

  @table :mnesia_constraints

  @type constraint() :: {:unique | :foreign_key | :exclusion | :check, String.t()}

  @doc """
  Check parameters against constraints.

  Returns eventually violated constraints
  """
  @spec check(Source.t(), Keyword.t()) :: [constraint()]
  def check(source, params) do
    source.table
    |> get()
    |> Enum.reduce([], fn mnesia_constraints(constraint: c), acc ->
      case Proto.check(c, params) do
        :ok -> acc
        {:error, reason} -> [reason | acc]
      end
    end)
  end

  @doc """
  Returns constraints for the given table
  """
  def get(table) do
    :mnesia.transaction(fn ->
      :mnesia.read(@table, table, :read)
    end)
    |> case do
      {:atomic, c} -> c
    end
  end

  @doc """
  Register a constraint
  """
  def register(constraint) do
    :mnesia.transaction(fn ->
      :mnesia.write(mnesia_constraints(table: Proto.table(constraint), constraint: constraint))
    end)
    |> case do
      {:atomic, c} -> c
    end
  end

  @doc """
  What the foreign keys to `table` do of a record of it that was deleted
  (`new` is `:deleted`), or written over by `new`: each reference to a
  column whose value goes, or changes, acts on the records that hold that
  value, as its `on_delete` or `on_update` says (docs/schema-changes.md
  §4.5). In the transaction of the write, and after it: a record already
  deleted is not read again, which ends a cycle of `:delete_all`.

  `:nothing` and `:restrict` abort with `{:invalid, [foreign_key: name]}`.
  """
  @spec referenced(atom(), tuple(), tuple() | :deleted) :: :ok
  def referenced(table, old, new), do: referenced(references_to(table), table, old, new)

  @doc """
  `referenced/3` with the `references` to `table`, which a statement that
  writes many records looks up once, with `references_to/1`.
  """
  @spec referenced([Reference.t()], atom(), tuple(), tuple() | :deleted) :: :ok
  def referenced([], _table, _old, _new), do: :ok

  def referenced(references, table, old, new) do
    %Source{index: index} = source(table)
    Enum.each(references, &act(&1, Map.fetch!(index, &1.to_column), old, new))
  end

  @doc """
  The foreign keys to `table`, in a transaction. A pattern on a map matches
  the maps that hold its keys: the references, whatever the fields a version
  added.
  """
  @spec references_to(atom()) :: [Reference.t()]
  def references_to(table) do
    for mnesia_constraints(constraint: reference) <-
          :mnesia.match_object(
            @table,
            mnesia_constraints(table: :_, constraint: %{__struct__: Reference, to_table: table}),
            :read
          ),
        do: reference
  end

  defp act(reference, position, old, new) do
    value = elem(old, position)

    cond do
      # nil references nothing.
      value == nil -> :ok
      new != :deleted and elem(new, position) === value -> :ok
      true -> act(reference, action(reference, new), referencing(reference, value), new, position)
    end
  end

  defp action(reference, :deleted), do: Reference.on_delete(reference)
  defp action(reference, _new), do: Reference.on_update(reference)

  defp act(_reference, _action, [], _new, _position), do: :ok

  defp act(reference, action, _records, _new, _position) when action in [:nothing, :restrict],
    do: :mnesia.abort({:invalid, [foreign_key: reference.name]})

  defp act(%Reference{table: table}, :delete_all, records, :deleted, _position) do
    Enum.each(records, fn record ->
      :ok = :mnesia.delete(table, elem(record, 1), :write)
      referenced(table, record, :deleted)
    end)
  end

  defp act(reference, :update_all, records, new, position),
    do: set(reference, records, [{reference.column, elem(new, position)}])

  defp act(reference, :nilify_all, records, _new, _position),
    do: set(reference, records, [{reference.column, nil}])

  defp act(reference, {:nilify, columns}, records, _new, _position),
    do: set(reference, records, Enum.map(columns, &{&1, nil}))

  defp act(reference, :default_all, records, _new, _position),
    do: set(reference, records, defaults(reference.table, [reference.column]))

  defp act(reference, {:default, columns}, records, _new, _position),
    do: set(reference, records, defaults(reference.table, columns))

  # The referencing records, written with their new values, are themselves
  # records whose columns change: they meet the constraints of their table,
  # as in SQL, where a default that references nothing refuses the delete.
  defp set(%Reference{table: table}, records, values) do
    source = source(table)

    Enum.each(records, fn record ->
      updated = Row.update(record, values, source)

      # A column of a composite key changes the key of Mnesia.
      if elem(updated, 1) != elem(record, 1),
        do: :ok = :mnesia.delete(table, elem(record, 1), :write)

      case check(source, Row.select_all(updated, source)) ++ Unique.check(source, updated) do
        [] -> :ok = :mnesia.write(table, updated, :write)
        violated -> :mnesia.abort({:invalid, violated})
      end

      referenced(table, record, updated)
    end)
  end

  # The default of the column in the table property, or nil.
  defp defaults(table, columns) do
    defaults =
      case Property.fetch(table) do
        {:ok, %{defaults: defaults}} -> defaults
        :error -> %{}
      end

    Enum.map(columns, &{&1, Map.get(defaults, &1)})
  end

  # By key, through a Mnesia index, or by reading the whole table: an
  # action on a foreign key without an index costs a scan of its table.
  defp referencing(%Reference{table: table, column: column}, value) do
    %Source{attributes: [key | _]} = source = source(table)

    cond do
      column == key ->
        :mnesia.read(table, value, :write)

      (Map.fetch!(source.index, column) + 1) in :mnesia.table_info(table, :index) ->
        :mnesia.index_read(table, value, column)

      true ->
        :mnesia.match_object(
          table,
          Row.update(source.match_all, [{column, value}], source),
          :write
        )
    end
  end

  defp source(table), do: Source.new(%{source: Atom.to_string(table), schema: nil})
end
