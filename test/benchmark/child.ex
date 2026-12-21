defmodule Ecto.Adapters.Mnesia.Benchmark.Child do
  @moduledoc false
  # The inner source of the join: one child per row of the test table, found
  # by its indexed parent_id.
  use Ecto.Schema

  schema "child_table" do
    field(:parent_id, :integer)
    field(:value, :string)
  end
end
