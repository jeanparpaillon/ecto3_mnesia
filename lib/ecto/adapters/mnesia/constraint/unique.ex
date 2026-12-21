defmodule Ecto.Adapters.Mnesia.Constraint.Unique do
  @moduledoc false
  # The unique indexes of a table, checked before a record is written, in the
  # write's transaction (docs/schema-changes.md §3, §4.2). Mnesia has no
  # unique secondary index.
  #
  # :mnesia.index_read/3 takes a read lock on the whole table
  # (mnesia_locker:ixrlock/5): of two transactions writing the same value,
  # the younger is restarted once it meets the other's lock, and then reads
  # its record. Writes to a table with a unique index are serialised. A
  # dirty read, or a read outside the write's transaction, would let both
  # through.

  alias Ecto.Adapters.Mnesia.Property
  alias Ecto.Adapters.Mnesia.Source

  @doc """
  The unique indexes that `record`, about to be written to the table of
  `source`, violates: `[{:unique, name}]`.
  """
  @spec check(Source.t(), tuple()) :: [{:unique, String.t()}]
  def check(%Source{table: table, index: index}, record) do
    for {name, columns, nulls_distinct} <- Property.unique_indexes(table),
        positions = Enum.map(columns, &Map.fetch!(index, &1)),
        values = Enum.map(positions, &elem(record, &1)),
        # nil is distinct from nil, as in SQL, unless nulls_distinct: false.
        not (nulls_distinct and nil in values),
        violated?(table, record, hd(columns), Enum.zip(positions, values)),
        do: {:unique, name}
  end

  # The index holds a column that is not the key of Mnesia, or it would hold
  # the whole primary key, and Property.unique_indexes/1 leaves those out:
  # its first column has a Mnesia index (DDL).
  defp violated?(table, record, column, [{_position, value} | _] = values) do
    key = elem(record, 1)

    table
    |> :mnesia.index_read(value, column)
    |> Enum.any?(fn other ->
      # The record itself, when it is updated, conflicts with nothing.
      elem(other, 1) !== key and
        Enum.all?(values, fn {position, value} -> elem(other, position) === value end)
    end)
  end
end
