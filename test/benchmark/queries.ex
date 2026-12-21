defmodule Ecto.Adapters.Mnesia.Benchmark.Queries do
  @moduledoc """
  One function per side of each kind of query, given the row it starts from.

  `ecto_*` goes through the repository. `mnesia_*` is the same read or write
  by hand, in a transaction, its records turned into structs: the reference
  of docs/performance.md §4. `qlc_join/1` is the reference of the join, QLC
  written with `=:=` as a developer's own would be. Each checks what it gets,
  so that a wrong answer is not measured as a fast one.
  """
  import Ecto.Query, only: [from: 2]

  alias Ecto.Adapters.Mnesia.Benchmark.Child
  alias Ecto.Adapters.Mnesia.Benchmark.Repo
  alias Ecto.Adapters.Mnesia.Benchmark.Schema
  alias Ecto.Adapters.Mnesia.Record
  alias Ecto.Adapters.Mnesia.Source

  # How many rows an `in ^list`, or an `order_by` with `limit`, reads.
  @span 10

  # The layout of the records, as Benchmark.setup!/2 creates the tables.
  @non_indexed_int_field 3
  @non_indexed_field 5
  @updated_at 7

  def span, do: @span

  @doc """
  Keeps the source of each table, which the references read to turn records
  into structs, once Benchmark.setup!/2 has created the tables: a source is
  read from its table.
  """
  @spec put_sources!() :: :ok
  def put_sources! do
    :persistent_term.put(
      {__MODULE__, :source},
      Source.new(%{source: "test_table", schema: Schema})
    )

    :persistent_term.put(
      {__MODULE__, :child_source},
      Source.new(%{source: "child_table", schema: Child})
    )
  end

  defp source, do: :persistent_term.get({__MODULE__, :source})
  defp child_source, do: :persistent_term.get({__MODULE__, :child_source})

  ## By key

  def ecto_get_id(x), do: Repo.get(Schema, x) |> one!(x)

  def mnesia_get_id(x), do: transaction(fn -> :mnesia.read(:test_table, x) end) |> one!(x)

  ## By an indexed field

  def ecto_get_int_idx(x), do: Repo.get_by(Schema, indexed_int_field: x) |> one!(x)

  def mnesia_get_int_idx(x),
    do: transaction(fn -> :mnesia.index_read(:test_table, x, :indexed_int_field) end) |> one!(x)

  def ecto_get_string_idx(x), do: Repo.get_by(Schema, indexed_field: "field-#{x}") |> one!(x)

  def mnesia_get_string_idx(x) do
    transaction(fn -> :mnesia.index_read(:test_table, "field-#{x}", :indexed_field) end)
    |> one!(x)
  end

  ## By a field without an index: a scan

  def ecto_get_int_non_idx(x), do: Repo.get_by(Schema, non_indexed_int_field: x) |> one!(x)

  def mnesia_get_int_non_idx(x) do
    transaction(fn ->
      :mnesia.match_object(:test_table, {Schema, :_, :_, x, :_, :_, :_, :_}, :read)
    end)
    |> one!(x)
  end

  def ecto_get_string_non_idx(x),
    do: Repo.get_by(Schema, non_indexed_field: "field-#{x}") |> one!(x)

  def mnesia_get_string_non_idx(x) do
    transaction(fn ->
      :mnesia.match_object(:test_table, {Schema, :_, :_, :_, :_, "field-#{x}", :_, :_}, :read)
    end)
    |> one!(x)
  end

  ## `in ^list` on an indexed field: what a preload sends

  def ecto_in_idx(x) do
    values = span(x)
    Repo.all(from(s in Schema, where: s.indexed_int_field in ^values)) |> span!(x)
  end

  def mnesia_in_idx(x) do
    transaction(fn ->
      Enum.flat_map(span(x), &:mnesia.index_read(:test_table, &1, :indexed_int_field))
    end)
    |> Enum.map(&Record.to_schema(&1, source()))
    |> span!(x)
  end

  ## `order_by` with `limit`, on a field without an index

  def ecto_order_limit(x) do
    Repo.all(
      from(s in Schema,
        where: s.non_indexed_int_field >= ^x,
        order_by: s.non_indexed_int_field,
        limit: ^@span
      )
    )
    |> span!(x)
  end

  def mnesia_order_limit(x) do
    spec = [{{Schema, :_, :_, :"$1", :_, :_, :_, :_}, [{:>=, :"$1", x}], [:"$_"]}]

    transaction(fn -> :mnesia.select(:test_table, spec) end)
    |> Enum.sort_by(&elem(&1, @non_indexed_int_field))
    |> Enum.take(@span)
    |> Enum.map(&Record.to_schema(&1, source()))
    |> span!(x)
  end

  ## A join, by key on the outer source and by an index on the inner one

  def ecto_join(x) do
    Repo.all(
      from(p in Schema,
        join: c in Child,
        on: c.parent_id == p.id,
        where: p.id == ^x,
        select: {p, c}
      )
    )
    |> join!(x)
  end

  def qlc_join(x) do
    transaction(fn -> :qlc_queries.join(x) end)
    |> Enum.map(fn {p, c} ->
      {Record.to_schema(p, source()), Record.to_schema(c, child_source())}
    end)
    |> join!(x)
  end

  ## Writes by key: the struct and the changeset are what an application has

  # non_indexed_field is nil in the struct, so that the change is not empty
  # and is sent; the value written is the one the row has, which every other
  # kind reads.
  def ecto_update(x) do
    loaded(x)
    |> Ecto.Changeset.change(non_indexed_field: "field-#{x}")
    |> Repo.update!()
    |> id!(x)
  end

  # Ecto writes updated_at as well, as seconds (Ecto.Adapters.Mnesia.Type).
  def mnesia_update(x) do
    transaction(fn ->
      [record] = :mnesia.read(:test_table, x, :write)

      record =
        record
        |> put_elem(@non_indexed_field, "field-#{x}")
        |> put_elem(@updated_at, System.os_time(:second))

      :ok = :mnesia.write(:test_table, record, :write)
      [record]
    end)
    |> one!(x)
  end

  def ecto_delete(x), do: x |> loaded() |> Repo.delete!() |> id!(x)

  def mnesia_delete(x), do: transaction(fn -> :mnesia.delete(:test_table, x, :write) end)

  ## Writes through a query, on an indexed field

  def ecto_update_all(x) do
    from(s in Schema, where: s.indexed_int_field == ^x)
    |> Repo.update_all(set: [non_indexed_field: "field-#{x}"])
    |> count!(1)
  end

  def mnesia_update_all(x) do
    transaction(fn ->
      records = :mnesia.index_read(:test_table, x, :indexed_int_field)

      Enum.each(records, fn record ->
        :ok =
          :mnesia.write(:test_table, put_elem(record, @non_indexed_field, "field-#{x}"), :write)
      end)

      {length(records), nil}
    end)
    |> count!(1)
  end

  def ecto_delete_all(x),
    do: from(s in Schema, where: s.indexed_int_field == ^x) |> Repo.delete_all() |> count!(1)

  def mnesia_delete_all(x) do
    transaction(fn ->
      records = :mnesia.index_read(:test_table, x, :indexed_int_field)
      Enum.each(records, &(:ok = :mnesia.delete_object(:test_table, &1, :write)))
      {length(records), nil}
    end)
    |> count!(1)
  end

  ## Helpers

  defp transaction(fun) do
    {:ok, result} = Repo.transaction(fun)
    result
  end

  defp span(x), do: Enum.to_list(x..(x + @span - 1))

  defp loaded(x), do: Ecto.put_meta(%Schema{id: x}, state: :loaded)

  defp one!([record], x) when is_tuple(record),
    do: record |> Record.to_schema(source()) |> one!(x)

  defp one!(%Schema{id: x, indexed_field: "field-" <> _} = item, x), do: item
  defp one!(other, _x), do: wrong!(other)

  # The struct a write returns holds only what the application gave it.
  defp id!(%Schema{id: x} = item, x), do: item
  defp id!(other, _x), do: wrong!(other)

  defp span!(items, x) do
    if Enum.sort(Enum.map(items, & &1.non_indexed_int_field)) == span(x),
      do: items,
      else: wrong!(items)
  end

  defp join!([{%Schema{id: x}, %Child{parent_id: x}}] = rows, x), do: rows
  defp join!(rows, _x), do: wrong!(rows)

  defp count!({n, _} = result, n), do: result
  defp count!(result, _n), do: wrong!(result)

  @spec wrong!(term()) :: no_return()
  defp wrong!(got), do: Mix.raise("a benchmark query returned a wrong answer: #{inspect(got)}")
end
