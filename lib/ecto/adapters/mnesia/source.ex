defmodule Ecto.Adapters.Mnesia.Source do
  @moduledoc false

  defstruct table: nil,
            schema: nil,
            loaded: nil,
            default: nil,
            match_all: nil,
            autogenerate_id: nil,
            index: %{},
            source_field: %{},
            schema_erl_prefix: nil,
            record_name: nil,
            attributes: [],
            extra_key: nil,
            erl_vars: %{},
            # Added fields only, never renamed: the foreign keys of the old
            # API persist this struct.
            primary_key: []

  @type t :: %__MODULE__{}

  @doc """
  Returns the source of a table: its layout (record name, attributes) is read
  from Mnesia, and the schema, when there is one, maps its fields to those
  attributes by name.

  A table that does not exist yet takes its layout from the schema: the old
  API creates tables from it. Without a schema, it raises
  `Ecto.Adapters.Mnesia.Error`.
  """
  def new({table, schema, _prefix}) do
    new(%{source: table, schema: schema})
  end

  def new(%{source: table, schema: schema} = meta) do
    table = String.to_atom(table)
    {record_name, attributes, primary_key} = layout(table, schema)

    %__MODULE__{
      table: table,
      schema: schema,
      record_name: record_name,
      attributes: attributes,
      primary_key: primary_key,
      loaded: schema && schema.__schema__(:loaded),
      autogenerate_id: meta[:autogenerate_id]
    }
    |> build_extra_key()
    |> build_index()
    |> build_default()
    |> build_match_all()
    |> build_source_field()
  end

  def new(%{schema: schema} = meta) do
    new(Map.put(meta, :source, schema.__schema__(:source)))
  end

  @doc false
  def attributes(%{attributes: attributes}) do
    attributes
  end

  @doc false
  def fields(%{schema: nil, attributes: attributes}) do
    attributes -- [:__key__]
  end

  def fields(%{schema: schema}) do
    schema.__schema__(:fields)
  end

  @doc false
  @spec uniques(t(), Keyword.t()) :: [{atom(), term()}]
  def uniques(%{schema: schema}, params) do
    keys = schema.__schema__(:primary_key)

    keys
    |> Enum.reduce([], fn key, acc ->
      case Keyword.fetch(params, key) do
        {:ok, value} -> [{key, value} | acc]
        :error -> acc
      end
    end)
  end

  @doc """
  The source with the Erlang variable of each attribute, which only a query
  through QLC reads (`qlc_attributes_pattern/1`, `to_erl_var/2`).
  """
  @spec with_erl_vars(t()) :: t()
  def with_erl_vars(%{attributes: attributes} = source) do
    {p, refix} = source |> erl_prefix() |> String.split_at(1)
    prefix = String.capitalize(p) <> refix

    erl_vars =
      Enum.reduce(attributes, %{}, fn attr, acc ->
        Map.put(acc, attr, String.to_atom(prefix <> "_" <> to_string(attr)))
      end)

    %{source | schema_erl_prefix: prefix, erl_vars: erl_vars}
  end

  @doc false
  def qlc_attributes_pattern(%{erl_vars: erl_vars} = source) do
    Enum.map(source.attributes, &{:var, 1, erl_vars[&1]})
  end

  @doc false
  def to_erl_var(%{erl_vars: erl_vars} = source, attribute) do
    case Map.fetch(erl_vars, attribute) do
      {:ok, var} ->
        var

      :error ->
        raise ArgumentError,
              "#{inspect(attribute)} is not an attribute of table #{inspect(source.table)}, " <>
                "whose attributes are #{inspect(source.attributes)}"
    end
  end

  ###
  ### Priv
  ###
  defp erl_prefix(%{schema: nil, table: table}), do: to_string(table)
  defp erl_prefix(%{schema: schema}), do: to_string(schema)

  # The record name and the attributes are the table's: Mnesia refuses a
  # record whose first element is not its record name, and a table made by a
  # migration knows no schema.
  defp layout(table, schema) do
    case table_layout(table) do
      {:ok, record_name, attributes, properties} ->
        check_fields(schema, table, attributes)
        {record_name, attributes, primary_key(properties, schema, attributes)}

      :error when schema != nil ->
        attributes = schema_sources(schema)
        primary_key = schema_primary_key(schema)

        case primary_key do
          [_, _ | _] -> {record_name(schema), [:__key__ | attributes], primary_key}
          _ -> {record_name(schema), attributes, primary_key}
        end

      :error ->
        raise Ecto.Adapters.Mnesia.Error, reason: {:no_exists, table}
    end
  end

  defp table_layout(table) do
    {:ok, :mnesia.table_info(table, :record_name), :mnesia.table_info(table, :attributes),
     :mnesia.table_info(table, :user_properties)}
  catch
    # Also what Mnesia answers when it is not running, at compile time.
    :exit, {:aborted, {:no_exists, ^table, _}} -> :error
  end

  defp check_fields(nil, _table, _attributes), do: :ok

  defp check_fields(schema, table, attributes) do
    case schema_sources(schema) -- attributes do
      [] ->
        :ok

      missing ->
        raise ArgumentError,
              "the fields #{inspect(missing)} of #{inspect(schema)} are not attributes of " <>
                "table #{inspect(table)}, whose attributes are #{inspect(attributes)}"
    end
  end

  # The table property, written by a migration, knows the primary key; a table
  # of 0.3 or of the old API has none, and the schema says it. Without either,
  # the key of Mnesia, the first attribute, is the only one known.
  defp primary_key(properties, schema, attributes) do
    case List.keyfind(properties, :ecto3_mnesia, 0) do
      {:ecto3_mnesia, %{version: 1, primary_key: primary_key}} ->
        primary_key

      {:ecto3_mnesia, other} ->
        raise ArgumentError,
              "unknown metadata of ecto3_mnesia in a table: #{inspect(other)}, " <>
                "written by a later version"

      nil when schema != nil ->
        schema_primary_key(schema)

      nil ->
        case attributes do
          [:__key__ | _] -> []
          [key | _] -> [key]
        end
    end
  end

  defp schema_primary_key(schema) do
    schema.__schema__(:primary_key) |> Enum.map(&schema.__schema__(:field_source, &1))
  end

  defp record_name(schema) do
    if function_exported?(schema, :__record_name__, 0) do
      schema.__record_name__()
    else
      schema
    end
  end

  defp build_extra_key(%{primary_key: [_, _ | _] = keys, attributes: [:__key__ | _]} = source) do
    extra_key = keys |> Enum.with_index() |> Map.new()
    %{source | extra_key: extra_key}
  end

  defp build_extra_key(%{primary_key: [_, _ | _] = keys} = source) do
    raise ArgumentError,
          "the primary key #{inspect(keys)} of table #{inspect(source.table)} is composite, " <>
            "and its first attribute is not :__key__: #{inspect(source.attributes)}"
  end

  defp build_extra_key(source), do: source

  defp build_index(%{attributes: attributes} = source) do
    index =
      attributes
      |> Enum.with_index()
      |> Enum.reduce(%{}, fn {a, i}, acc -> Map.put(acc, a, i + 1) end)

    %{source | index: index}
  end

  defp build_source_field(%{schema: nil, attributes: attributes} = source) do
    %{source | source_field: Map.new(attributes -- [:__key__], &{&1, &1})}
  end

  defp build_source_field(%{schema: schema} = source) do
    map =
      schema.__schema__(:fields)
      |> Enum.reduce(%{}, &Map.put(&2, schema.__schema__(:field_source, &1), &1))

    %{source | source_field: map}
  end

  defp build_default(%{attributes: attributes, record_name: record_name} = source) do
    default =
      nil
      |> Tuple.duplicate(length(attributes))
      |> Tuple.insert_at(0, record_name)
      |> maybe_default_extra_key(source)

    %{source | default: default}
  end

  defp build_match_all(%{attributes: attributes, record_name: record_name} = source) do
    pattern =
      :_
      |> Tuple.duplicate(length(attributes))
      |> Tuple.insert_at(0, record_name)

    %{source | match_all: pattern}
  end

  defp maybe_default_extra_key(record, %{extra_key: nil}), do: record

  defp maybe_default_extra_key(record, %{extra_key: extra_key}) do
    put_elem(record, 1, Tuple.duplicate(nil, Enum.count(extra_key)))
  end

  defp schema_sources(schema) do
    schema.__schema__(:fields)
    |> Enum.map(&schema.__schema__(:field_source, &1))
  end
end
