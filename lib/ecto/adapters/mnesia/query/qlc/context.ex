defmodule Ecto.Adapters.Mnesia.Query.Qlc.Context do
  @moduledoc false

  alias Ecto.Adapters.Mnesia.Source

  defstruct sources: [],
            sources_index: %{},
            qualifiers: [],
            joins: [],
            bindings: [],
            extra_bindings: [],
            extra_index: 0

  @type t :: %__MODULE__{}

  # The Erlang variables of each source are QLC's alone: built here, and not
  # by Source.new/1, which every query and every write calls.
  def new(sources) do
    sources = Enum.map(sources, &Source.with_erl_vars/1)

    sources_index =
      sources
      |> Enum.with_index()
      |> Map.new(fn {s, i} -> {i, s} end)

    %__MODULE__{
      sources: sources,
      sources_index: sources_index
    }
  end

  def source_var(%{sources_index: sources}, index, field) do
    sources
    |> Map.get(index)
    |> Source.to_erl_var(field)
  end

  # B<i> is the parameter of Ecto at index i.
  def binding_var(context, i) do
    v = :"B#{i}"
    {v, %{context | bindings: [{v, i} | context.bindings]}}
  end

  # {var, index} for each parameter the query reads.
  def bindings(context), do: Enum.reverse(context.bindings)

  def extra_binding(context, value) do
    var = :"EB#{context.extra_index}"

    {var,
     %{
       context
       | extra_index: context.extra_index + 1,
         extra_bindings: [{var, value} | context.extra_bindings]
     }}
  end

  def extra_bindings(context), do: Enum.reverse(context.extra_bindings)
end
