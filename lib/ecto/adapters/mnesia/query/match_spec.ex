defmodule Ecto.Adapters.Mnesia.Query.MatchSpec do
  @moduledoc false
  # A query as match specifications built when Ecto prepares it, which Ecto
  # caches: executing it substitutes the parameters into data, and neither
  # transforms nor interprets code (docs/performance.md §5.2, §5.3).
  #
  # A head binds :"$i" to the attributes of the records, the guards are the
  # `wheres`, and the body is the whole row, :"$_": the rows are sorted, cut
  # by `offset` and `limit`, then reduced to the fields selected, so that
  # `order_by` may name a field the query does not select.
  #
  # The first source is read by a path chosen here, from the conditions on it
  # alone that every row must meet: `==` or `in` on the key of Mnesia reads
  # with :mnesia.read/3, on an indexed attribute with :mnesia.index_read/3,
  # and its specification then runs on what was read; anything else is
  # :mnesia.select/3. A row of a query with one source is a record.
  #
  # A join adds a record to each row: those of its source whose field is
  # equal to a field of the row, read by key, through an index, or from a map
  # of the table built once; with no such equality, every record of the
  # source. A row of a join is then the tuple of its records, and one
  # specification, over that tuple, checks the `wheres` and the `on`s.

  alias Ecto.Adapters.Mnesia.Query
  alias Ecto.Adapters.Mnesia.Source
  alias Ecto.Query.BooleanExpr
  alias Ecto.Query.JoinExpr

  # A parameter in the guards until execution, when it becomes
  # {:const, value}. Every value of the query is {:const, value} by then, and
  # bind/2 does not look into one: a value equal to this tuple stays a value.
  @param :"$ecto3_mnesia_param"

  @comparisons [:==, :!=, :<, :>, :<=, :>=]

  @typedoc "How the first source is read, recorded in `%Query{path: path}`."
  @type path :: :select | {:read, [ref()]} | {:index_read, atom(), [ref()]}
  @type ref :: {:param, non_neg_integer()} | {:value, term()}

  @typedoc """
  How each joined source is read, recorded in `%Query{join_paths: paths}`:
  by key or through an index on its field equal to one of the row, from a
  map of the table by that field, or every record.
  """
  @type join_path :: {:read | :index_read | :map, atom()} | :all

  @doc "Sets the query, the sort and the answers of `query`."
  @spec build(Query.t()) :: Query.t()
  def build(%Query{original: original, sources: sources} = query) do
    context = %{
      sources: List.to_tuple(sources),
      offsets: offsets(sources),
      query: original,
      single?: length(sources) == 1
    }

    joins = Enum.map(original.joins, &join(&1, context))
    expr = where_expr(original.wheres)
    first = first_source_expr(expr, context)
    path = path(first, hd(sources))

    %{
      query
      | path: path,
        join_paths: Enum.map(joins, & &1.path),
        query: reader(context, path, first, expr, joins),
        sort: sorter(original.order_bys, context),
        answers: answers(original.limit, original.offset, original.select, context)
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

  # The conditions on the first source alone that every row must meet: those
  # it is read by. With one source, all of them.
  defp first_source_expr(expr, %{single?: true}), do: expr
  defp first_source_expr(nil, _context), do: nil

  defp first_source_expr(expr, _context) do
    expr
    |> conjuncts()
    |> Enum.filter(&(sources_of(&1) == [0]))
    |> all_of()
  end

  defp all_of([]), do: nil
  defp all_of(conditions), do: Enum.reduce(conditions, &{:and, [], [&2, &1]})

  defp sources_of(expr) do
    {_expr, sources} =
      Macro.prewalk(expr, [], fn
        {:&, [], [index]} = source, acc -> {source, [index | acc]}
        other, acc -> {other, acc}
      end)

    Enum.uniq(sources)
  end

  defp guard(true, _context), do: true
  defp guard(false, _context), do: false

  defp guard({:and, [], [a, b]}, context),
    do: {:andalso, guard(a, context), guard(b, context)}

  defp guard({:or, [], [a, b]}, context),
    do: {:orelse, guard(a, context), guard(b, context)}

  defp guard({:not, [], [a]}, context), do: {:not, guard(a, context)}

  defp guard({:is_nil, [], [field]}, context),
    do: {:"=:=", operand(field, context), {:const, nil}}

  defp guard({:in, [], [field, values]} = expr, context) do
    var = operand(field, context)

    case in_values(values) do
      {:ok, refs} -> any_of(var, Enum.map(refs, &operand(&1, context)))
      :error -> unsupported!(expr, context)
    end
  end

  defp guard({op, [], [left, right]}, context) when op in @comparisons,
    do: {operator(op), operand(left, context), operand(right, context)}

  defp guard(expr, context), do: unsupported!(expr, context)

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

  defp operand({{:., _, [{:&, [], [index]}, attribute]}, _, []}, context),
    do: var(context, index, attribute)

  defp operand({:^, [], [index]}, _context), do: {@param, index}

  # A literal of the query: wrapped, never bare, so that a tuple or an atom
  # such as :"$1" is not read as the syntax of a specification.
  defp operand(value, _context) when not is_tuple(value) or tuple_size(value) != 3,
    do: {:const, value}

  defp operand(expr, context), do: unsupported!(expr, context)

  # The variables of a row are numbered across its sources, in their order:
  # those of a source start after the attributes of the sources before it.
  defp offsets(sources) do
    sources
    |> Enum.map_reduce(0, fn source, offset -> {offset, offset + length(source.attributes)} end)
    |> elem(0)
    |> List.to_tuple()
  end

  defp var(%{sources: sources, offsets: offsets}, index, attribute),
    do: match_var(elem(offsets, index) + position!(elem(sources, index), attribute))

  # A query of any table is prepared again at each execution when Ecto does
  # not cache it, as with `in ^list` (docs/performance.md §3): the variables
  # are not made from strings each time.
  @match_vars List.to_tuple(for i <- 1..255, do: :"$#{i}")

  defp match_var(n) when n <= tuple_size(@match_vars), do: elem(@match_vars, n - 1)
  defp match_var(n), do: :"$#{n}"

  defp head(context, index) do
    source = elem(context.sources, index)
    List.to_tuple([:_ | Enum.map(source.attributes, &var(context, index, &1))])
  end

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

  # Where a field is in a row: in the record, or in the record of its source.
  defp locate(%{single?: true, sources: sources}, 0, attribute),
    do: position!(elem(sources, 0), attribute)

  defp locate(%{sources: sources}, index, attribute),
    do: {index, position!(elem(sources, index), attribute)}

  defp at(row, position) when is_integer(position), do: elem(row, position)
  defp at(row, {index, position}), do: row |> elem(index) |> elem(position)

  defp unsupported!(expr, %{query: query}) do
    raise Ecto.QueryError,
      query: query,
      message: "Ecto.Adapters.Mnesia does not support #{inspect(expr)} in a query"
  end

  ## The path of the first source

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

  # The position Mnesia gives an attribute: the record name is the first.
  defp index_position(source, attribute), do: position!(source, attribute) + 1

  ## The path of a joined source

  # An inner join, or a cross join, which is one on `true`. Its `on` is
  # checked with the `wheres`; an equality between a field of its source and
  # one of an earlier source gives how to read it for each row.
  defp join(%JoinExpr{qual: qual, ix: index, on: %{expr: on}}, context)
       when qual in [:inner, :cross] do
    on = untype(on)
    source = elem(context.sources, index)

    {path, read} =
      on
      |> conjuncts()
      |> Enum.find_value(&equality(&1, index))
      |> join_path(source, context)

    %{index: index, on: on, path: path, read: read, table: source.table}
  end

  defp join(%JoinExpr{qual: qual}, context), do: unsupported!({qual, :join}, context)

  defp equality({:==, [], [a, b]}, index) do
    case {field(a), field(b)} do
      {{^index, attribute}, {other, row_attribute}} when other < index ->
        {attribute, other, row_attribute}

      {{other, row_attribute}, {^index, attribute}} when other < index ->
        {attribute, other, row_attribute}

      _ ->
        nil
    end
  end

  defp equality(_expr, _index), do: nil

  defp field({{:., _, [{:&, [], [index]}, attribute]}, _, []}), do: {index, attribute}
  defp field(_expr), do: nil

  defp join_path(nil, _source, _context), do: {:all, :all}

  defp join_path({attribute, row_index, row_attribute}, source, context) do
    row_value = locate(context, row_index, row_attribute)

    cond do
      attribute == key(source) ->
        {{:read, attribute}, {:read, row_value}}

      attribute in indexed(source) ->
        {{:index_read, attribute}, {:index_read, row_value, index_position(source, attribute)}}

      true ->
        {{:map, attribute}, {:map, row_value, position!(source, attribute)}}
    end
  end

  ## Execution

  defp reader(context, path, first, expr, joins) do
    source = elem(context.sources, 0)
    guards = if first == nil, do: [], else: [guard(first, context)]
    head = head(context, 0)

    index_position =
      with {:index_read, attribute, _} <- path, do: index_position(source, attribute)

    row = row_spec(context, expr, joins)

    fn params ->
      params = List.to_tuple(params)

      records =
        read(source.table, path, index_position, [{head, bind(guards, params), [:"$_"]}], params)

      case row do
        nil ->
          records

        {head, guards} ->
          joins
          |> Enum.reduce(Enum.map(records, &{&1}), &add(&2, &1))
          |> run([{head, bind(guards, params), [:"$_"]}])
      end
    end
  end

  defp read(table, :select, _index_position, spec, _params),
    do: :mnesia.select(table, spec, :read)

  defp read(table, {:read, refs}, _index_position, spec, params) do
    refs
    |> values(params)
    |> Enum.flat_map(&:mnesia.read(table, &1, :read))
    |> run(spec)
  end

  defp read(table, {:index_read, _attribute, refs}, index_position, spec, params) do
    refs
    |> values(params)
    |> Enum.flat_map(&:mnesia.index_read(table, &1, index_position))
    |> run(spec)
  end

  # The specification of a row of a join: the head is the tuple of the
  # records of its sources, the guards the `wheres` and every `on`.
  defp row_spec(%{single?: true}, _expr, _joins), do: nil

  defp row_spec(context, expr, joins) do
    head = for index <- 0..(tuple_size(context.sources) - 1), do: head(context, index)

    conditions =
      [expr | Enum.map(joins, & &1.on)] |> Enum.reject(&(&1 in [nil, true])) |> all_of()

    guards = if conditions == nil, do: [], else: [guard(conditions, context)]
    {List.to_tuple(head), guards}
  end

  # Each row, with each record of the joined source that may meet its `on`.
  defp add(rows, %{table: table, read: {:read, row_value}}),
    do:
      for(
        row <- rows,
        record <- :mnesia.read(table, at(row, row_value), :read),
        do: append(row, record)
      )

  defp add(rows, %{table: table, read: {:index_read, row_value, position}}) do
    for row <- rows,
        record <- :mnesia.index_read(table, at(row, row_value), position),
        do: append(row, record)
  end

  # Read once, and found by the value of the field: a map compares its keys
  # as =:= does.
  defp add([], _join), do: []

  defp add(rows, %{table: table, read: {:map, row_value, position}}) do
    records = table |> all() |> Enum.group_by(&elem(&1, position))
    for row <- rows, record <- Map.get(records, at(row, row_value), []), do: append(row, record)
  end

  defp add(rows, %{table: table, read: :all}) do
    records = all(table)
    for row <- rows, record <- records, do: append(row, record)
  end

  defp all(table), do: :mnesia.select(table, [{:_, [], [:"$_"]}], :read)

  defp append(row, record), do: Tuple.insert_at(row, tuple_size(row), record)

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
  defp run(rows, spec), do: :ets.match_spec_run(rows, :ets.match_spec_compile(spec))

  defp bind({:const, _value} = value, _params), do: value
  defp bind({@param, index}, params), do: {:const, elem(params, index)}
  defp bind(list, params) when is_list(list), do: Enum.map(list, &bind(&1, params))

  defp bind(tuple, params) when is_tuple(tuple),
    do: tuple |> Tuple.to_list() |> bind(params) |> List.to_tuple()

  defp bind(other, _params), do: other

  ## Sort, offset, limit and the fields selected

  defp sorter([], _context), do: & &1

  defp sorter(order_bys, context) do
    # An order_by is a %QueryExpr{} up to Ecto 3.11 and an
    # %Ecto.Query.ByExpr{} from 3.12; both hold the clauses in `expr`.
    keys =
      for %{expr: expr} <- order_bys, {direction, field} <- expr do
        case {direction, untype(field)} do
          {direction, {{:., _, [{:&, [], [index]}, attribute]}, _, []}}
          when direction in [:asc, :desc] ->
            {locate(context, index, attribute), direction}

          {direction, field} ->
            unsupported!({direction, field}, context)
        end
      end

    case keys do
      [{position, direction}] ->
        &Enum.sort_by(&1, fn row -> at(row, position) end, direction)

      keys ->
        &Enum.sort(&1, fn a, b -> ordered?(a, b, keys) end)
    end
  end

  defp ordered?(_a, _b, []), do: true

  defp ordered?(a, b, [{position, direction} | keys]) do
    case {at(a, position), at(b, position)} do
      {x, y} when x == y -> ordered?(a, b, keys)
      {x, y} when direction == :asc -> x < y
      {x, y} -> x > y
    end
  end

  defp answers(limit, offset, select, context) do
    positions = selected(select, context)

    fn rows, params ->
      rows
      |> Enum.drop(bound(offset, params, 0))
      |> take(bound(limit, params, :all))
      |> Enum.map(fn row -> positions |> Enum.map(&at(row, &1)) |> List.to_tuple() end)
    end
  end

  defp bound(nil, _params, default), do: default
  defp bound(%{expr: {:^, [], [index]}}, params, _default), do: Enum.at(params, index)
  defp bound(%{expr: value}, _params, _default) when is_integer(value), do: value

  defp take(rows, :all), do: rows
  defp take(rows, limit), do: Enum.take(rows, limit)

  # update_all and delete_all select nothing: they get every attribute of the
  # first source, its key first.
  defp selected(%Ecto.Query.SelectExpr{fields: fields}, context) do
    Enum.map(fields, fn field ->
      case untype(field) do
        {{:., _, [{:&, [], [index]}, attribute]}, _, []} -> locate(context, index, attribute)
        expr -> unsupported!(expr, context)
      end
    end)
  end

  defp selected(_select, context) do
    source = elem(context.sources, 0)
    Enum.map(source.attributes, &locate(context, 0, &1))
  end
end
