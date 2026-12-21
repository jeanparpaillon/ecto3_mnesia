defmodule Ecto.Adapters.Mnesia.Constraint.Reference do
  @moduledoc false
  # A foreign key made by references/2 in a migration. It names tables and
  # columns, where Constraint.ForeignKey, made from a schema by the old API,
  # holds the %Source{} of both ends: the sources are built when it is
  # checked, so a change of a table's layout cannot leave them stale.
  #
  # Persisted in mnesia_constraints: fields are added, never renamed or
  # removed, and version says which were written.

  defstruct version: 1, name: nil, table: nil, column: nil, to_table: nil, to_column: nil

  @type t :: %__MODULE__{
          version: 1,
          name: String.t(),
          table: atom(),
          column: atom(),
          to_table: atom(),
          to_column: atom()
        }

  defimpl Ecto.Adapters.Mnesia.Constraint.Proto do
    alias Ecto.Adapters.Mnesia.Record
    alias Ecto.Adapters.Mnesia.Source

    # A row that references nothing, nil, is not checked, as in SQL.
    def check(%{column: column} = reference, params) do
      case Keyword.get(params, column) do
        nil -> :ok
        value -> check_value(reference, value)
      end
    end

    def table(%{table: table}), do: table

    defp check_value(reference, value) do
      to = Source.new(%{source: Atom.to_string(reference.to_table), schema: nil})
      pattern = Record.update(to.match_all, [{reference.to_column, value}], to)

      case :mnesia.match_object(reference.to_table, pattern, :read) do
        [] -> {:error, {:foreign_key, reference.name}}
        _ -> :ok
      end
    end
  end
end
