defmodule Ecto.Adapters.Mnesia.Constraint do
  @moduledoc false
  # The constraints of a table, kept in mnesia_constraints, and the check of
  # a record against them.
  alias Ecto.Adapters.Mnesia.Constraint.Proto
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
end
