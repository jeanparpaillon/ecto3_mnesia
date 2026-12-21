# ecto_sql is an optional dependency: without it, this module is not compiled,
# and the adapter does not declare Ecto.Adapter.Migration.
if Code.ensure_loaded?(Ecto.Adapter.Migration) do
  defmodule Ecto.Adapters.Mnesia.DDL do
    @moduledoc false
    # The commands of a migration, run on Mnesia (docs/migrations.md §5.2).
    # Never inside a transaction: :mnesia.create_table/2 in one aborts with
    # nested_transaction, which is why the adapter's
    # supports_ddl_transaction?/0 is false.

    alias Ecto.Adapters.Mnesia.Constraint, as: Constraints
    alias Ecto.Adapters.Mnesia.Error
    alias Ecto.Migration.Constraint
    alias Ecto.Migration.Index
    alias Ecto.Migration.Reference
    alias Ecto.Migration.Table

    # What Mnesia does not keep, persisted: a later release reads every
    # version before it.
    @property :ecto3_mnesia
    @version 1

    @id_seq :mnesia_id_seq
    @constraints :mnesia_constraints

    # What a SQL database makes of a table, a column or an index, and Mnesia
    # has no use for (docs/migrations.md §5.3): passed over under
    # :unsupported_ddl. The type of a column is never warned about: Mnesia
    # keeps none, and the README says so.
    @table_options [:prefix, :comment, :engine, :modifiers]
    @column_options [
      :default,
      :null,
      :size,
      :precision,
      :scale,
      :comment,
      :after,
      :collation,
      :generated,
      :start_value,
      :increment,
      :fields
    ]
    # With their defaults in %Index{}: an option is met when it is not that.
    @index_options [
      concurrently: false,
      using: nil,
      include: [],
      only: false,
      nulls_distinct: nil,
      where: nil,
      comment: nil,
      options: nil,
      prefix: nil
    ]

    @mnesia_options [
      :disc_copies,
      :ram_copies,
      :disc_only_copies,
      :type,
      :load_order,
      :majority,
      :storage_properties,
      :local_content,
      :access_mode
    ]
    @copies [:disc_copies, :ram_copies, :disc_only_copies]

    # With their defaults in %Reference{}. ecto_sql 3.11 has no :options,
    # which only carries the prefix.
    @reference_options [validate: true, match: nil, with: [], prefix: nil]

    @not_yet "https://github.com/jeanparpaillon/ecto3_mnesia/issues/12"

    @spec execute_ddl(Ecto.Adapter.adapter_meta(), Ecto.Adapter.Migration.command(), Keyword.t()) ::
            {:ok, [{Logger.level(), Logger.message(), Logger.metadata()}]}
    def execute_ddl(meta, command, _options) do
      mode = unsupported_ddl!(meta)
      {passed_over, run} = plan(meta, command)
      {not_yet, passed_over} = Enum.split_with(passed_over, &match?({:not_yet, _, _, _}, &1))
      # Before the command runs: under :raise, nothing is done.
      logs =
        Enum.map(not_yet, &{:warning, not_yet_message(&1), []}) ++ pass_over(passed_over, mode)

      run.()

      # Ecto's cached queries hold the layout of their tables, and read the
      # old positions after it changes, without an error.
      :ets.delete_all_objects(meta.cache)

      {:ok, logs}
    end

    # Each command gives what it passes over, and the function that runs it.
    defp plan(meta, {kind, %Table{} = table, subcommands})
         when kind in [:create, :create_if_not_exists] do
      name = table_name(table)
      columns = Enum.map(subcommands, &column!(&1, name))
      primary_key = for {column, opts, _type} <- columns, opts[:primary_key], do: column
      attributes = attributes!(name, Enum.map(columns, &elem(&1, 0)), primary_key)
      options = mnesia_options!(table, name, meta.nodes)

      references =
        for {column, _opts, %Reference{} = reference} <- columns,
            do: foreign_key!(name, attributes, column, reference)

      passed_over =
        table_passed_over(table, name) ++
          for {column, opts, type} <- columns,
              item <- column_passed_over(name, column, opts, type),
              do: item

      {passed_over,
       fn ->
         if create_table(name, kind, attributes, primary_key, options, meta.timeout) == :created,
           do: Enum.each(references, &register!/1)
       end}
    end

    defp plan(_meta, {_kind, %Table{}, :cascade} = command), do: not_yet!(command)

    defp plan(_meta, {kind, %Table{} = table, :restrict})
         when kind in [:drop, :drop_if_exists] do
      name = table_name(table)
      {table_passed_over(table, name), fn -> drop_table(name, kind) end}
    end

    defp plan(_meta, {_kind, %Index{unique: true}} = command), do: not_yet!(command)
    defp plan(_meta, {_kind, %Index{unique: true}, _mode} = command), do: not_yet!(command)
    defp plan(_meta, {_kind, %Index{}, :cascade} = command), do: not_yet!(command)

    defp plan(_meta, {kind, %Index{} = index}) when kind in [:create, :create_if_not_exists] do
      {table, name} = index_names(index)
      {columns, directions} = index_columns!(index, name)

      {index_passed_over(index, name) ++ directions,
       fn -> create_index(table, name, columns, kind) end}
    end

    defp plan(_meta, {kind, %Index{} = index, :restrict})
         when kind in [:drop, :drop_if_exists] do
      {table, name} = index_names(index)
      {index_passed_over(index, name), fn -> drop_index(table, name, kind) end}
    end

    defp plan(_meta, {:alter, %Table{}, _subcommands} = command), do: not_yet!(command)
    defp plan(_meta, {_kind, %Constraint{}} = command), do: not_yet!(command)
    defp plan(_meta, {_kind, %Constraint{}, _mode} = command), do: not_yet!(command)

    # It can neither be run nor skipped: the later steps of the migration may
    # depend on it.
    defp plan(_meta, sql) when is_binary(sql) do
      raise ArgumentError,
            "execute/1 with SQL cannot run on Mnesia: #{inspect(sql)}. " <>
              "Give execute/1 a function instead"
    end

    defp plan(_meta, command) do
      raise ArgumentError,
            "the migration command #{inspect(command)} is not supported by Ecto.Adapters.Mnesia"
    end

    ###
    ### Tables
    ###

    # ecto_sql types the name as a string, and table/2 makes it one, but
    # Ecto.Migrator sends schema_migrations as an atom. A table of Mnesia is
    # an atom.
    defp table_name(%Table{name: name}) when is_atom(name), do: name
    defp table_name(%Table{name: name}) when is_binary(name), do: String.to_atom(name)

    defp column!({:add, column, type, opts}, _table), do: {column, opts, type}

    defp column!(subcommand, table) do
      raise ArgumentError,
            "#{inspect(subcommand)}, in the creation of table #{table}, " <>
              "is not supported by Ecto.Adapters.Mnesia"
    end

    # Mnesia keys a record by its first attribute: without a primary key, a
    # table would keep one row per value of its first column, silently.
    defp attributes!(name, _columns, []) do
      raise ArgumentError,
            "table #{name} has no primary key: Mnesia keys a record by its first " <>
              "attribute. Give a column primary_key: true"
    end

    # Mnesia refuses a table of one attribute, {:bad_type, …}.
    defp attributes!(name, [key], [key]) do
      raise ArgumentError,
            "table #{name} has no column but its primary key #{key}: Mnesia needs one more"
    end

    defp attributes!(_name, columns, [key]), do: [key | List.delete(columns, key)]

    # As Source makes it of a schema: __key__ holds the tuple of the keys, in
    # the order of the migration, which the table property keeps.
    defp attributes!(_name, columns, _composite), do: [:__key__ | columns]

    defp mnesia_options!(%Table{options: options}, name, nodes) when is_list(options) do
      unless Keyword.keyword?(options) do
        raise ArgumentError,
              "the options of table #{name} are #{inspect(options)}: " <>
                "a keyword list of Mnesia options, or SQL as a string"
      end

      Enum.each(options, &mnesia_option!(&1, name))

      defaults =
        if Enum.any?(@copies, &Keyword.has_key?(options, &1)),
          do: [type: :ordered_set],
          else: [disc_copies: nodes, type: :ordered_set]

      Keyword.merge(defaults, options)
    end

    # SQL as a string, passed over; or none.
    defp mnesia_options!(_table, _name, nodes), do: [disc_copies: nodes, type: :ordered_set]

    # A bag keeps several records of one key: a primary key no longer
    # identifies a row.
    defp mnesia_option!({:type, :bag}, name) do
      raise ArgumentError,
            "table #{name} cannot be a :bag: a primary key identifies a row. " <>
              "Use :set or :ordered_set"
    end

    defp mnesia_option!({key, _value}, _name) when key in @mnesia_options, do: :ok

    defp mnesia_option!({key, _value}, name) do
      raise ArgumentError,
            "#{inspect(key)}, in the options of table #{name}, is not a Mnesia option " <>
              "that a migration takes: #{inspect(@mnesia_options)}"
    end

    defp table_passed_over(%Table{} = table, name) do
      subject = "table #{name}"
      met = for key <- @table_options, Map.get(table, key) != nil, do: {subject, key}
      if is_binary(table.options), do: met ++ [{subject, :options}], else: met
    end

    defp create_table(name, kind, attributes, primary_key, options, timeout) do
      metadata = %{version: @version, primary_key: primary_key, indexes: %{}}

      options =
        [attributes: attributes, record_name: name, user_properties: [{@property, metadata}]] ++
          options

      case :mnesia.create_table(name, options) do
        {:atomic, :ok} -> wait_for_table(name, timeout)
        # Whatever its layout, as in SQL.
        {:aborted, {:already_exists, ^name}} when kind == :create_if_not_exists -> :existed
        {:aborted, reason} -> raise Error, reason: reason
      end
    end

    defp wait_for_table(name, timeout) do
      case :mnesia.wait_for_tables([name], timeout) do
        :ok -> :created
        other -> raise "table #{inspect(name)} created, but not loaded: #{inspect(other)}"
      end
    end

    defp drop_table(name, kind) do
      case :mnesia.delete_table(name) do
        {:atomic, :ok} -> forget(name)
        {:aborted, {:no_exists, ^name}} when kind == :drop_if_exists -> :ok
        {:aborted, reason} -> raise Error, reason: reason
      end
    end

    # What the adapter keeps of a table in its own tables: the counters of its
    # autogenerated ids, its constraints. A foreign key of another table that
    # points to it stays, until #12.
    defp forget(name) do
      {:atomic, :ok} =
        :mnesia.transaction(fn ->
          @id_seq
          |> :mnesia.match_object({@id_seq, {name, :_}, :_}, :write)
          |> Enum.each(&:mnesia.delete_object/1)

          :mnesia.delete({@constraints, name})
        end)

      :ok
    end

    defp column_passed_over(table, column, opts, type) do
      subject = "column #{table}.#{column}"
      met = for {key, _} <- opts, key in @column_options, do: {subject, key}
      met ++ reference_passed_over(subject, type)
    end

    defp reference_passed_over(subject, %Reference{} = reference) do
      subject = "#{subject}, references #{reference.table}"

      # Not that Mnesia has no use for them: 1.0 will act on them (#12).
      # Warned about whatever :unsupported_ddl says.
      not_yet =
        for key <- [:on_delete, :on_update],
            (value = Map.fetch!(reference, key)) != :nothing,
            do: {:not_yet, subject, key, value}

      not_yet ++
        for {key, default} <- @reference_options,
            Map.get(reference, key, default) != default,
            do: {subject, key}
    end

    defp reference_passed_over(_subject, _type), do: []

    ###
    ### Foreign keys
    ###

    # The referenced table exists, or is the one created: a reference to
    # itself is registered once it is. The type of the column is Mnesia's
    # concern no more than any other column's.
    defp foreign_key!(table, attributes, column, %Reference{} = reference) do
      to_table = String.to_atom(reference.table)
      to_attributes = if to_table == table, do: attributes, else: attributes_of!(to_table)

      unless reference.column in to_attributes do
        raise ArgumentError,
              "column #{table}.#{column} references #{to_table}.#{reference.column}, " <>
                "which is not an attribute of #{to_table}: #{inspect(to_attributes)}"
      end

      %Constraints.Reference{
        name: to_string(reference.name || "#{table}_#{column}_fkey"),
        table: table,
        column: column,
        to_table: to_table,
        to_column: reference.column
      }
    end

    defp register!(foreign_key), do: :ok = Constraints.register(foreign_key)

    ###
    ### Indexes
    ###

    defp index_names(%Index{table: table, name: name}) do
      {String.to_atom(table), if(is_binary(name), do: String.to_atom(name), else: name)}
    end

    # Mnesia indexes an attribute, whole and unordered.
    defp index_columns!(%Index{columns: columns}, name) do
      columns
      |> Enum.map(fn
        column when is_atom(column) ->
          {column, []}

        {direction, column} when is_atom(column) ->
          {column, [{"index #{name}, column #{column}", direction}]}

        expression ->
          raise ArgumentError,
                "index #{name} is on #{inspect(expression)}, an SQL expression: " <>
                  "Mnesia indexes columns only"
      end)
      |> Enum.unzip()
      |> then(fn {columns, directions} -> {columns, List.flatten(directions)} end)
    end

    defp index_passed_over(%Index{} = index, name) do
      for {key, default} <- @index_options, Map.get(index, key, default) != default do
        {"index #{name}", key}
      end
    end

    defp create_index(table, name, columns, kind) do
      attributes = attributes_of!(table)
      metadata = metadata!(table, attributes)

      case columns -- attributes do
        [] ->
          :ok

        missing ->
          raise ArgumentError,
                "index #{name} is on #{inspect(missing)}, which are not attributes of " <>
                  "table #{table}: #{inspect(attributes)}"
      end

      case metadata.indexes do
        %{^name => _} when kind == :create_if_not_exists ->
          :ok

        %{^name => _} ->
          raise ArgumentError, "index #{name} already exists on table #{table}"

        indexes ->
          for column <- indexed(columns, attributes), do: add_index!(table, column)
          write_metadata!(table, %{metadata | indexes: Map.put(indexes, name, columns)})
      end
    end

    defp drop_index(table, name, kind) do
      case table_attributes(table) do
        {:ok, attributes} ->
          metadata = metadata!(table, attributes)
          drop_index(table, name, kind, attributes, metadata)

        :error when kind == :drop_if_exists ->
          :ok

        :error ->
          raise Error, reason: {:no_exists, table}
      end
    end

    defp drop_index(table, name, kind, attributes, metadata) do
      case Map.pop(metadata.indexes, name) do
        {nil, _indexes} when kind == :drop_if_exists ->
          :ok

        {nil, _indexes} ->
          raise ArgumentError, "there is no index #{name} on table #{table}"

        # Mnesia has one index per attribute, and no name: a column another
        # Ecto index still uses keeps its own.
        {columns, indexes} ->
          kept = indexes |> Map.values() |> List.flatten()
          for column <- indexed(columns, attributes) -- kept, do: del_index!(table, column)
          write_metadata!(table, %{metadata | indexes: indexes})
      end
    end

    # The first attribute is the key of Mnesia, which refuses to index it.
    defp indexed(columns, [key | _attributes]), do: Enum.uniq(columns) -- [key]

    defp add_index!(table, column) do
      case :mnesia.add_table_index(table, column) do
        {:atomic, :ok} -> :ok
        # By the old API, or by hand.
        {:aborted, {:already_exists, ^table, _position}} -> :ok
        {:aborted, reason} -> raise Error, reason: reason
      end
    end

    defp del_index!(table, column) do
      case :mnesia.del_table_index(table, column) do
        {:atomic, :ok} -> :ok
        {:aborted, {:no_exists, ^table, _column}} -> :ok
        {:aborted, reason} -> raise Error, reason: reason
      end
    end

    defp attributes_of!(table) do
      case table_attributes(table) do
        {:ok, attributes} -> attributes
        :error -> raise Error, reason: {:no_exists, table}
      end
    end

    defp table_attributes(table) do
      {:ok, :mnesia.table_info(table, :attributes)}
    catch
      :exit, {:aborted, {:no_exists, ^table, _}} -> :error
    end

    # A table made by 0.3 or by the old API has no property: its key is its
    # first attribute, unless that is __key__, whose columns only the schema
    # knew.
    defp metadata!(table, attributes) do
      case {List.keyfind(:mnesia.table_info(table, :user_properties), @property, 0), attributes} do
        {{@property, %{version: @version} = metadata}, _attributes} ->
          metadata

        {{@property, other}, _attributes} ->
          raise ArgumentError,
                "unknown metadata of ecto3_mnesia in table #{table}: #{inspect(other)}, " <>
                  "written by a later version"

        {nil, [:__key__ | _]} ->
          raise ArgumentError,
                "table #{table} has a composite key, and was not created by a migration: " <>
                  "its primary key is unknown"

        {nil, [key | _]} ->
          %{version: @version, primary_key: [key], indexes: %{}}
      end
    end

    defp write_metadata!(table, metadata) do
      case :mnesia.write_table_property(table, {@property, metadata}) do
        {:atomic, :ok} -> :ok
        {:aborted, reason} -> raise Error, reason: reason
      end
    end

    ###
    ### Passing over
    ###

    defp unsupported_ddl!(meta) do
      case Map.get(meta, :unsupported_ddl, :warn) do
        mode when mode in [:warn, :ignore, :raise] ->
          mode

        other ->
          raise ArgumentError,
                ":unsupported_ddl is :warn, :ignore or :raise, not #{inspect(other)}"
      end
    end

    defp pass_over(passed_over, :warn),
      do: Enum.map(passed_over, &{:warning, passed_over_message(&1), []})

    defp pass_over(_passed_over, :ignore), do: []
    defp pass_over([], :raise), do: []

    defp pass_over([first | _], :raise),
      do: raise(ArgumentError, passed_over_message(first) <> " (:unsupported_ddl is :raise)")

    defp passed_over_message({subject, option}),
      do: "#{subject}: #{inspect(option)} passed over, Mnesia has no use for it"

    defp not_yet_message({:not_yet, subject, option, value}),
      do:
        "#{subject}: #{option}: #{inspect(value)} passed over, not supported yet, see #{@not_yet}"

    # What 1.0 will do (#12): it raises until then, rather than being passed
    # over.
    defp not_yet!(command) do
      raise ArgumentError,
            "#{inspect(command)} is not supported by Ecto.Adapters.Mnesia yet, see #{@not_yet}"
    end
  end
end
