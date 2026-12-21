defmodule Ecto.Adapters.Mnesia.Query.MatchSpec do
  @moduledoc false
  # A query on one source, without a join, as a match specification built
  # when Ecto prepares the query, which Ecto caches: executing it substitutes
  # the parameters into data, and neither transforms nor interprets code
  # (docs/performance.md §5.2).
  #
  # The head binds :"$i" to the attribute at position i of the record, the
  # guards are the `wheres`, and the body is the whole record, :"$_": the
  # rows are sorted, cut by `offset` and `limit`, then reduced to the fields
  # selected, so that `order_by` may name a field the query does not select.
  #
  # The access path is chosen here too, from the conditions every row must
  # meet: `==` or `in` on the key of Mnesia reads with :mnesia.read/3, on an
  # indexed attribute with :mnesia.index_read/3, and the specification then
  # runs on what was read; anything else is :mnesia.select/3.

  alias Ecto.Adapters.Mnesia.Query
  alias Ecto.Adapters.Mnesia.Source
  alias Ecto.Query.BooleanExpr

  # A parameter in the guards until execution, when it becomes
  # {:const, value}. Every value of the query is {:const, value} by then, and
  # bind/2 does not look into one: a value equal to this tuple stays a value.
  @param :"$ecto3_mnesia_param"

  @comparisons [:==, :!=, :<, :>, :<=, :>=]

  @typedoc "How the rows are read, recorded in `%Query{path: path}`."
  @type path :: :select | {:read, [ref()]} | {:index_read, atom(), [ref()]}
  @type ref :: {:param, non_neg_integer()} | {:value, term()}

  @doc """
  Sets the query, the sort and the answers of `query`, whose one source is
  `source`.
  """
  @spec build(Query.t(), Source.t()) :: Query.t()
  def build(%Query{original: original} = query, %Source{} = source) do
    expr = where_expr(original.wheres)
    path = path(expr, source)
    guards = if expr == nil, do: [], else: [guard(expr, source, original)]

    %{
      query
      | path: path,
        query: reader(source, path, guards),
        sort: sorter(original.order_bys, source, original),
        answers: answers(original.limit, original.offset, original.select, source, original)
    }
  end

  @doc """
  The records `filters` name, as `update/6` and `delete/4` of
  `Ecto.Adapter.Schema` give them: the primary key, and the field of an
  optimistic lock. Read by key, with the lock to write them; the other
  filters are compared with `=:=`.

  Nothing of it is cached, as Ecto does not cache these calls: what it builds
  at each call is the key.
  """
  @spec read_filtered(Source.t(), Keyword.t()) :: [tuple()]
  def read_filtered(%Source{table: table, index: index} = source, filters) do
    table
    |> :mnesia.read(filtered_key(source, filters), :write)
    |> Enum.filter(fn record ->
      Enum.all?(filters, fn {attribute, value} -> elem(record, index[attribute]) === value end)
    end)
  end

  # The tuple of a composite primary key is :__key__, in the order of the
  # primary key (Record).
  defp filtered_key(
         %Source{attributes: [:__key__ | _], primary_key: primary_key} = source,
         filters
       ),
       do: primary_key |> Enum.map(&filter!(source, filters, &1)) |> List.to_tuple()

  defp filtered_key(%Source{attributes: [key | _]} = source, filters),
    do: filter!(source, filters, key)

  defp filter!(source, filters, attribute) do
    case Keyword.fetch(filters, attribute) do
      {:ok, value} ->
        value

      :error ->
        raise ArgumentError,
              "the key #{inspect(attribute)} of table #{inspect(source.table)} is not among " <>
                "the filters #{inspect(filters)}"
    end
  end

  ## The conditions

  # The `wheres` of a query, joined by the operator of each: `or_where` is an
  # :or, not a condition every row must meet.
  defp where_expr(wheres) do
    Enum.reduce(wheres, nil, fn %BooleanExpr{op: op, expr: expr}, acc ->
      expr = untype(expr)

      case acc do
        nil -> expr
        acc -> {op, [], [acc, expr]}
      end
    end)
  end

  # type/2, which Ecto's planner makes an %Ecto.Query.Tagged{}, is its inner
  # expression: Mnesia stores terms, and Ecto has cast the parameter.
  defp untype(expr) do
    Macro.prewalk(expr, fn
      %Ecto.Query.Tagged{value: value} -> value
      other -> other
    end)
  end

  defp guard(true, _source, _query), do: true
  defp guard(false, _source, _query), do: false

  defp guard({:and, [], [a, b]}, source, query),
    do: {:andalso, guard(a, source, query), guard(b, source, query)}

  defp guard({:or, [], [a, b]}, source, query),
    do: {:orelse, guard(a, source, query), guard(b, source, query)}

  defp guard({:not, [], [a]}, source, query), do: {:not, guard(a, source, query)}

  defp guard({:is_nil, [], [field]}, source, query),
    do: {:"=:=", operand(field, source, query), {:const, nil}}

  defp guard({:in, [], [field, values]} = expr, source, query) do
    var = operand(field, source, query)

    case in_values(values) do
      {:ok, refs} -> any_of(var, Enum.map(refs, &operand(&1, source, query)))
      :error -> unsupported!(expr, query)
    end
  end

  defp guard({op, [], [left, right]}, source, query) when op in @comparisons,
    do: {operator(op), operand(left, source, query), operand(right, source, query)}

  defp guard(expr, _source, query), do: unsupported!(expr, query)

  # `x in ^list` is a parameter per element of the list, from index on.
  defp in_values({:^, [], [index, length]}),
    do: {:ok, Enum.map(index..(index + length - 1)//1, &{:^, [], [&1]})}

  defp in_values(values) when is_list(values), do: {:ok, values}
  defp in_values(_values), do: :error

  defp any_of(_var, []), do: false

  defp any_of(var, values) do
    values
    |> Enum.map(&{:"=:=", var, &1})
    |> Enum.reduce(&{:orelse, &2, &1})
  end

  # Ecto has dumped each parameter to the type of its field, so `==` cannot
  # meet 1 and 1.0; `=:=` is what lets a key or an index be used.
  defp operator(:==), do: :"=:="
  defp operator(:!=), do: :"=/="
  defp operator(:<=), do: :"=<"
  defp operator(op), do: op

  defp operand({{:., _, [{:&, [], [0]}, attribute]}, _, []}, source, _query),
    do: var(source, attribute)

  defp operand({:^, [], [index]}, _source, _query), do: {@param, index}

  # A literal of the query: wrapped, never bare, so that a tuple or an atom
  # such as :"$1" is not read as the syntax of a specification.
  defp operand(value, _source, _query) when not is_tuple(value) or tuple_size(value) != 3,
    do: {:const, value}

  defp operand(expr, _source, query), do: unsupported!(expr, query)

  defp var(source, attribute), do: :"$#{position!(source, attribute)}"

  defp position!(%Source{index: index} = source, attribute) do
    case index do
      %{^attribute => position} ->
        position

      _ ->
        raise ArgumentError,
              "#{inspect(attribute)} is not an attribute of table #{inspect(source.table)}, " <>
                "whose attributes are #{inspect(source.attributes)}"
    end
  end

  defp unsupported!(expr, query) do
    raise Ecto.QueryError,
      query: query,
      message: "Ecto.Adapters.Mnesia does not support #{inspect(expr)} in a query"
  end

  ## The access path

  # A condition every row must meet: one of the operands of the `and`s at the
  # top of the expression. `==` or `in` on the key, else on an indexed
  # attribute, gives what to read.
  defp path(nil, _source), do: :select

  defp path(expr, source) do
    lookups = expr |> conjuncts() |> Enum.flat_map(&lookup/1)
    key = key(source)
    indexed = indexed(source)

    cond do
      refs = lookups[key] ->
        {:read, refs}

      lookup = Enum.find(lookups, fn {attribute, _refs} -> attribute in indexed end) ->
        {attribute, refs} = lookup
        {:index_read, attribute, refs}

      true ->
        :select
    end
  end

  defp conjuncts({:and, [], [a, b]}), do: conjuncts(a) ++ conjuncts(b)
  defp conjuncts(expr), do: [expr]

  defp lookup({:==, [], [{{:., _, [{:&, [], [0]}, attribute]}, _, []}, value]}),
    do: refs(attribute, [value])

  defp lookup({:==, [], [value, {{:., _, [{:&, [], [0]}, attribute]}, _, []}]}),
    do: refs(attribute, [value])

  defp lookup({:in, [], [{{:., _, [{:&, [], [0]}, attribute]}, _, []}, values]}) do
    case in_values(values) do
      {:ok, values} -> refs(attribute, values)
      :error -> []
    end
  end

  defp lookup(_expr), do: []

  # Only values and parameters: `a == b` between two fields reads nothing.
  defp refs(attribute, values) do
    if Enum.all?(values, &value?/1),
      do: [{attribute, Enum.map(values, &ref/1)}],
      else: []
  end

  defp value?({{:., _, _}, _, []}), do: false
  defp value?(_value), do: true

  defp ref({:^, [], [index]}), do: {:param, index}
  defp ref(value), do: {:value, value}

  # The key of Mnesia is the first attribute; :__key__, the tuple of a
  # composite primary key, is no field a query names.
  defp key(%Source{attributes: [:__key__ | _]}), do: nil
  defp key(%Source{attributes: [key | _]}), do: key

  # Read from Mnesia when the query is prepared: a migration that adds an
  # index empties Ecto's cache of queries. A table that does not exist has
  # none; reading it raises in the caller, as any query on it.
  defp indexed(%Source{table: table, attributes: attributes}) do
    table
    |> :mnesia.table_info(:index)
    |> Enum.map(fn
      {position, _type} -> Enum.at(attributes, position - 2)
      position -> Enum.at(attributes, position - 2)
    end)
  catch
    :exit, {:aborted, {:no_exists, ^table, :index}} -> []
  end

  ## Execution

  defp reader(%Source{table: table} = source, path, guards) do
    head = List.to_tuple([:_ | Enum.map(source.attributes, &var(source, &1))])
    index_position = index_position(source, path)

    fn params ->
      params = List.to_tuple(params)
      spec = [{head, bind(guards, params), [:"$_"]}]

      case path do
        :select ->
          :mnesia.select(table, spec, :read)

        {:read, refs} ->
          refs
          |> values(params)
          |> Enum.flat_map(&:mnesia.read(table, &1, :read))
          |> run(spec)

        {:index_read, _attribute, refs} ->
          refs
          |> values(params)
          |> Enum.flat_map(&:mnesia.index_read(table, &1, index_position))
          |> run(spec)
      end
    end
  end

  # The position Mnesia gives an attribute: the record name is the first.
  defp index_position(source, {:index_read, attribute, _refs}),
    do: position!(source, attribute) + 1

  defp index_position(_source, _path), do: nil

  # A value read twice would give its rows twice.
  defp values(refs, params) do
    refs
    |> Enum.map(fn
      {:param, index} -> elem(params, index)
      {:value, value} -> value
    end)
    |> Enum.uniq()
  end

  defp run([], _spec), do: []
  defp run(records, spec), do: :ets.match_spec_run(records, :ets.match_spec_compile(spec))

  defp bind({:const, _value} = value, _params), do: value
  defp bind({@param, index}, params), do: {:const, elem(params, index)}
  defp bind(list, params) when is_list(list), do: Enum.map(list, &bind(&1, params))

  defp bind(tuple, params) when is_tuple(tuple),
    do: tuple |> Tuple.to_list() |> bind(params) |> List.to_tuple()

  defp bind(other, _params), do: other

  ## Sort, offset, limit and the fields selected

  defp sorter([], _source, _query), do: & &1

  defp sorter(order_bys, source, query) do
    # An order_by is a %QueryExpr{} up to Ecto 3.11 and an
    # %Ecto.Query.ByExpr{} from 3.12; both hold the clauses in `expr`.
    keys =
      for %{expr: expr} <- order_bys, {direction, field} <- expr do
        case {direction, untype(field)} do
          {direction, {{:., _, [{:&, [], [0]}, attribute]}, _, []}}
          when direction in [:asc, :desc] ->
            {position!(source, attribute), direction}

          {direction, field} ->
            unsupported!({direction, field}, query)
        end
      end

    case keys do
      [{position, direction}] ->
        &Enum.sort_by(&1, fn record -> elem(record, position) end, direction)

      keys ->
        &Enum.sort(&1, fn a, b -> ordered?(a, b, keys) end)
    end
  end

  defp ordered?(_a, _b, []), do: true

  defp ordered?(a, b, [{position, direction} | keys]) do
    case {elem(a, position), elem(b, position)} do
      {x, y} when x == y -> ordered?(a, b, keys)
      {x, y} when direction == :asc -> x < y
      {x, y} -> x > y
    end
  end

  defp answers(limit, offset, select, source, query) do
    positions = selected(select, source, query)

    fn records, params ->
      records
      |> Enum.drop(bound(offset, params, 0))
      |> take(bound(limit, params, :all))
      |> Enum.map(fn record -> positions |> Enum.map(&elem(record, &1)) |> List.to_tuple() end)
    end
  end

  defp bound(nil, _params, default), do: default
  defp bound(%{expr: {:^, [], [index]}}, params, _default), do: Enum.at(params, index)
  defp bound(%{expr: value}, _params, _default) when is_integer(value), do: value

  defp take(records, :all), do: records
  defp take(records, limit), do: Enum.take(records, limit)

  # update_all and delete_all select nothing: they get every attribute, the
  # key first.
  defp selected(%Ecto.Query.SelectExpr{fields: fields}, source, query) do
    Enum.map(fields, fn field ->
      case untype(field) do
        {{:., _, [{:&, [], [0]}, attribute]}, _, []} -> position!(source, attribute)
        expr -> unsupported!(expr, query)
      end
    end)
  end

  defp selected(_select, %Source{attributes: attributes} = source, _query),
    do: Enum.map(attributes, &position!(source, &1))
end
