defmodule Ecto.Adapters.Mnesia.Constraint.Reference do
  @moduledoc false
  # A foreign key made by references/2 in a migration, or converted from one
  # that 0.3 stored (Connection). It names tables and columns, where 0.3's
  # held the %Source{} of both ends: the sources are built when it is
  # checked, so a change of a table's layout cannot leave them stale.
  #
  # Persisted in mnesia_constraints: fields are added, never renamed or
  # removed, and version says which were written. Version 1 has no
  # on_delete and on_update, read as :nothing (on_delete/1, on_update/1).

  defstruct version: 2,
            name: nil,
            table: nil,
            column: nil,
            to_table: nil,
            to_column: nil,
            on_delete: :nothing,
            on_update: :nothing

  @type on_delete ::
          :nothing
          | :restrict
          | :delete_all
          | :nilify_all
          | {:nilify, [atom()]}
          | :default_all
          | {:default, [atom()]}
  @type on_update :: :nothing | :restrict | :update_all | :nilify_all

  @type t :: %__MODULE__{
          version: 1 | 2,
          name: String.t(),
          table: atom(),
          column: atom(),
          to_table: atom(),
          to_column: atom(),
          on_delete: on_delete(),
          on_update: on_update()
        }

  @doc "What a delete of a referenced record does."
  @spec on_delete(t()) :: on_delete()
  def on_delete(reference), do: Map.get(reference, :on_delete, :nothing)

  @doc "What a change of the referenced column does."
  @spec on_update(t()) :: on_update()
  def on_update(reference), do: Map.get(reference, :on_update, :nothing)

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
