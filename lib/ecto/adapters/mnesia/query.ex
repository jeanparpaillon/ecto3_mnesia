defmodule Ecto.Adapters.Mnesia.Query do
  @moduledoc """
  This module is responsible for building a query out of an Ecto Query.

  Based on the complexity of the query, different translators can be used:
  * `Ecto.Adapters.Mnesia.Query.MatchSpec` for a query on one table, or with
    inner joins
  * `Ecto.Adapters.Mnesia.Query.Qlc` for the others
  """
  alias Ecto.Adapters.Mnesia
  alias Ecto.Adapters.Mnesia.Query
  alias Ecto.Adapters.Mnesia.Record
  alias Ecto.Adapters.Mnesia.Source
  alias Ecto.Query.QueryExpr

  defstruct original: nil,
            type: nil,
            sources: nil,
            query: nil,
            sort: nil,
            answers: nil,
            new_record: nil,
            path: nil,
            join_paths: nil,
            cache: :nocache

  # `query` reads the rows, `sort` orders them, `answers` cuts them by
  # `offset` and `limit` and gives a tuple per row; QLC passes a query handle
  # between them, Query.MatchSpec a list of rows. `path` is how
  # Query.MatchSpec reads the first source and `join_paths` how it reads each
  # joined one, nil through QLC. Each function is nil until
  # from_ecto_query/2 has set it.
  @type t :: %__MODULE__{
          original: Ecto.Query.t(),
          type: :all | :update_all | :delete_all,
          sources: [Source.t()] | nil,
          query: (params :: list() -> term()) | nil,
          sort: (term() -> term()) | nil,
          answers: (term(), params :: list() -> Enumerable.t()) | nil,
          new_record: (tuple(), list() -> tuple()) | nil,
          path: Query.MatchSpec.path() | nil,
          join_paths: [Query.MatchSpec.join_path()] | nil,
          cache: :nocache | :cache
        }

  @callback query(select :: term(), joins :: term(), sources :: term()) ::
              {:cache | :nocache, (params :: term() -> term())}
  @callback sort(order_bys :: term(), select :: term(), sources :: term()) :: (term() -> term())
  @callback answers(limit :: term(), offset :: term()) ::
              (term(), context :: term() -> Enumerable.t())

  @spec from_ecto_query(type :: atom(), ecto_query :: Ecto.Query.t()) ::
          mnesia_query :: t()
  def from_ecto_query(type, %Ecto.Query{} = original) do
    query = set_sources(%Mnesia.Query{original: original, type: type, cache: :cache})

    case select_impl(query) do
      Query.MatchSpec ->
        query
        |> Query.MatchSpec.build()
        |> set_new_record()

      Query.Qlc ->
        query
        |> set_query(Query.Qlc)
        |> set_sort(Query.Qlc)
        |> set_answers(Query.Qlc)
        |> set_new_record()
    end
  end

  # Match specifications for one source and for inner joins
  # (docs/performance.md §5.3); QLC for the other joins.
  @doc false
  def select_impl(%__MODULE__{original: %Ecto.Query{joins: joins}}) do
    if Enum.all?(joins, &(&1.qual in [:inner, :cross])),
      do: Query.MatchSpec,
      else: Query.Qlc
  end

  defp set_sources(%__MODULE__{original: original} = q) do
    %{q | sources: sources(original.sources)}
  end

  defp set_query(%__MODULE__{original: original, sources: sources} = q, impl) do
    {cache, prepared} = impl.query(original.select, original.joins, sources)
    query = prepared.(original.wheres)
    %{q | query: query, cache: cache}
  end

  defp set_sort(%__MODULE__{original: original, sources: sources} = q, impl) do
    %{q | sort: impl.sort(original.order_bys, original.select, sources)}
  end

  defp set_answers(%__MODULE__{original: original} = q, impl) do
    %{q | answers: impl.answers(original.limit, original.offset)}
  end

  defp set_new_record(%__MODULE__{original: original, sources: sources} = q) do
    %{q | new_record: new_record(Enum.at(sources, 0), original.updates)}
  end

  defp sources(sources) do
    sources
    |> Tuple.to_list()
    # Built in the process that queries, so that an error raises there.
    |> Enum.map(&Source.new/1)
  end

  defp new_record(source, updates) do
    fn tuple, params ->
      record = Record.new(tuple, source)

      params =
        params |> Enum.with_index() |> Enum.reduce(%{}, fn {p, i}, acc -> Map.put(acc, i, p) end)

      case updates do
        [%QueryExpr{expr: [set: replacements]}] ->
          replacements
          |> Enum.reduce(record, fn {field, {:^, [], [param_index]}}, acc ->
            Record.update(acc, [{field, Map.get(params, param_index)}], source)
          end)

        _ ->
          record
      end
    end
  end
end
