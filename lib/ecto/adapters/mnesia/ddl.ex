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
    alias Ecto.Adapters.Mnesia.Property
    alias Ecto.Migration.Constraint
    alias Ecto.Migration.Index
    alias Ecto.Migration.Reference
    alias Ecto.Migration.Table

    @id_seq :mnesia_id_seq
    @constraints :mnesia_constraints

    # What a SQL database makes of a table, a column or an index, and Mnesia
    # has no use for (docs/migrations.md §5.3): passed over under
    # :unsupported_ddl. The type of a column is never warned about: Mnesia
    # keeps none, and guides/migrations.md says so.
    @table_options [:prefix, :comment, :engine, :modifiers]
    # :default is not one: a literal is kept in the table property, a fragment
    # raises.
    @column_options [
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
    # nulls_distinct is not one: ecto_sql gives it to a unique index only,
    # which keeps it. Nor is where: of a unique index, which raises.
    @index_options [
      concurrently: false,
      using: nil,
      include: [],
      only: false,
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

    @spec execute_ddl(Ecto.Adapter.adapter_meta(), Ecto.Adapter.Migration.command(), Keyword.t()) ::
            {:ok, [{Logger.level(), Logger.message(), Logger.metadata()}]}
    def execute_ddl(meta, command, _options) do
      mode = unsupported_ddl!(meta)
      {passed_over, run} = plan(meta, command)
      # Before the command runs: under :raise, nothing is done.
      logs = pass_over(passed_over, mode)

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

      defaults =
        for {column, opts, _type} <- columns,
            {:ok, default} <- [default!(name, column, opts)],
            into: %{},
            do: {column, default}

      property = %{Property.new(primary_key) | defaults: defaults}

      passed_over =
        table_passed_over(table, name) ++
          for {column, opts, type} <- columns,
              item <- column_passed_over(name, column, opts, type),
              do: item

      {passed_over,
       fn ->
         if create_table(name, kind, attributes, property, options, meta.timeout) == :created,
           do: Enum.each(references, &register!/1)
       end}
    end

    # The foreign keys of other tables to it: :restrict refuses the drop,
    # :cascade drops them, and their records stay.
    defp plan(_meta, {kind, %Table{} = table, mode})
         when kind in [:drop, :drop_if_exists] and mode in [:restrict, :cascade] do
      name = table_name(table)
      to_it = &(&1.to_table == name and &1.table != name)

      case references(to_it) do
        [_ | _] = references when mode == :restrict ->
          raise ArgumentError,
                "table #{name} cannot be dropped: the foreign keys " <>
                  "#{Enum.map_join(references, ", ", & &1.name)} reference it. Drop them " <>
                  "first, or drop the table with mode: :cascade"

        _references ->
          {table_passed_over(table, name),
           fn ->
             if mode == :cascade, do: unregister!(to_it)
             drop_table(name, kind)
           end}
      end
    end

    # A partial index is SQL: a unique one cannot be passed over, as the
    # records it leaves out would be refused.
    defp plan(_meta, {_kind, %Index{unique: true, where: where} = index}) when where != nil do
      raise ArgumentError,
            "unique index #{elem(index_names(index), 1)} has where: #{inspect(where)}, " <>
              "an SQL expression: Mnesia cannot check a partial index"
    end

    defp plan(_meta, {kind, %Index{} = index}) when kind in [:create, :create_if_not_exists] do
      {table, name} = index_names(index)
      {columns, directions} = index_columns!(index, name)
      # nil, the default of ecto_sql, is SQL's: nil is distinct from nil.
      definition = Property.index(columns, index.unique, index.nulls_distinct != false)

      {index_passed_over(index, name) ++ directions,
       fn -> create_index(table, name, definition, kind) end}
    end

    # Nothing in Mnesia depends on an index: :cascade is a plain drop.
    defp plan(_meta, {kind, %Index{} = index, mode})
         when kind in [:drop, :drop_if_exists] and mode in [:restrict, :cascade] do
      {table, name} = index_names(index)
      {index_passed_over(index, name), fn -> drop_index(table, name, kind) end}
    end

    defp plan(_meta, {:rename, %Index{} = index, new_name}) do
      {table, name} = index_names(index)
      new_name = if is_binary(new_name), do: String.to_atom(new_name), else: new_name
      {[], fn -> rename_index(table, name, new_name) end}
    end

    # Each subcommand is a schema transaction of its own, and none can be
    # undone: the whole command is checked first, against the attributes the
    # table will have at each step, so that a mistake changes nothing.
    defp plan(_meta, {:alter, %Table{} = table, subcommands}) do
      name = table_name(table)
      attributes = attributes_of!(name)
      %{primary_key: primary_key} = metadata!(name, attributes)

      {runs, _attributes, passed_over} =
        Enum.reduce(subcommands, {[], attributes, table_passed_over(table, name)}, fn
          subcommand, {runs, attributes, passed_over} ->
            {run, attributes, more} = alter!(name, attributes, primary_key, subcommand)
            {[run | runs], attributes, passed_over ++ more}
        end)

      {passed_over, fn -> runs |> Enum.reverse() |> Enum.each(& &1.()) end}
    end

    # Mnesia has no rename, and a copy of the records is neither atomic nor
    # cheap: it is the user's to write.
    defp plan(_meta, {:rename, %Table{} = from, %Table{} = to}) do
      raise ArgumentError,
            "table #{table_name(from)} cannot be renamed to #{table_name(to)}: Mnesia has " <>
              "no rename. Create the new table, and copy the records in a migration"
    end

    defp plan(_meta, {:rename, %Table{} = table, from, to}) do
      name = table_name(table)
      attributes = attributes_of!(name)
      existing!(name, attributes, from)

      if to in attributes do
        raise ArgumentError, "column #{name}.#{to} already exists"
      end

      {[], fn -> rename_column(name, from, to) end}
    end

    # A check or an exclusion is an SQL expression, which Mnesia cannot run.
    defp plan(_meta, {kind, %Constraint{} = constraint})
         when kind in [:create, :create_if_not_exists] do
      raise ArgumentError,
            "constraint #{constraint.name} of table #{constraint.table} is a check or an " <>
              "exclusion, an SQL expression: Mnesia cannot run it. Check the value in a " <>
              "changeset instead"
    end

    # A foreign key, by its name: how an ecto_sql migration changes its
    # on_delete, with modify after it.
    defp plan(_meta, {kind, %Constraint{} = constraint, _mode})
         when kind in [:drop, :drop_if_exists] do
      table = String.to_atom(to_string(constraint.table))
      name = to_string(constraint.name)
      named = &(&1.table == table and &1.name == name)

      if kind == :drop and references(named) == [] do
        raise ArgumentError, "there is no foreign key #{name} on table #{table}"
      end

      {[], fn -> unregister!(named) end}
    end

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

    defp create_table(name, kind, attributes, property, options, timeout) do
      property = Property.user_property(property)

      options =
        [attributes: attributes, record_name: name, user_properties: [property]] ++ options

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
    # autogenerated ids, its foreign keys. Those of other tables to it were
    # refused or dropped by the plan.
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
        to_column: reference.column,
        on_delete: reference.on_delete,
        on_update: reference.on_update
      }
    end

    defp register!(foreign_key), do: :ok = Constraints.register(foreign_key)

    ###
    ### Columns (alter)
    ###

    # What a subcommand of alter does to the table, checked: the function
    # that runs it, the attributes after it, and what it passes over.
    defp alter!(table, attributes, primary_key, {:add_if_not_exists, column, type, opts}) do
      if column in attributes,
        do: {fn -> :ok end, attributes, []},
        else: alter!(table, attributes, primary_key, {:add, column, type, opts})
    end

    defp alter!(table, attributes, _primary_key, {:add, column, type, opts}) do
      if column in attributes do
        raise ArgumentError, "column #{table}.#{column} already exists"
      end

      if opts[:primary_key], do: key_never_changes!(table, column)

      default = default!(table, column, opts)
      attributes = attributes ++ [column]
      reference = reference!(table, attributes, column, type)

      # Every record gets the default: it must name a record, as any value
      # of a foreign key.
      with %Constraints.Reference{} <- reference,
           {:ok, value} when value != nil <- default,
           true <- validate?(type) and :mnesia.table_info(table, :size) > 0 do
        check_values!(reference, [value])
      end

      {fn -> add_column(table, column, default, reference) end, attributes,
       altered_passed_over(table, column, opts, type)}
    end

    defp alter!(table, attributes, primary_key, {:remove_if_exists, column}),
      do: remove_if_exists!(table, attributes, primary_key, column)

    defp alter!(table, attributes, primary_key, {:remove_if_exists, column, _type}),
      do: remove_if_exists!(table, attributes, primary_key, column)

    # The type and options are what ecto_sql's rollback adds back.
    defp alter!(table, attributes, primary_key, {:remove, column, _type, _opts}),
      do: alter!(table, attributes, primary_key, {:remove, column})

    defp alter!(table, attributes, primary_key, {:remove, column}) do
      existing!(table, attributes, column)
      if column in primary_key, do: key_never_changes!(table, column)

      case references(&(&1.to_table == table and &1.to_column == column and &1.table != table)) do
        [] ->
          :ok

        references ->
          raise ArgumentError,
                "column #{table}.#{column} cannot be removed: the foreign keys " <>
                  "#{Enum.map_join(references, ", ", & &1.name)} reference it. Drop them first"
      end

      {fn -> remove_column(table, column) end, List.delete(attributes, column), []}
    end

    # Mnesia stores any term: no record is rewritten.
    defp alter!(table, attributes, primary_key, {:modify, column, type, opts}) do
      existing!(table, attributes, column)

      # primary_key: given, it must say what the column already is.
      with {:ok, key?} <- Keyword.fetch(opts, :primary_key),
           true <- key? == true != column in primary_key do
        key_never_changes!(table, column)
      end

      default = default!(table, column, opts)
      reference = reference!(table, attributes, column, type)

      if reference != nil and validate?(type) and column in attributes_of!(table),
        do: check_records!(table, reference)

      # from: references(…) is what a rollback restores: the foreign key it
      # added goes.
      drop? = reference == nil and match?(%Reference{}, opts[:from])

      {fn -> modify_column(table, column, default, reference, drop?) end, attributes,
       altered_passed_over(table, column, opts, type)}
    end

    defp alter!(table, _attributes, _primary_key, subcommand) do
      raise ArgumentError,
            "#{inspect(subcommand)}, in the alteration of table #{table}, " <>
              "is not supported by Ecto.Adapters.Mnesia"
    end

    # validate: of a reference is honoured here: the table holds records.
    defp altered_passed_over(table, column, opts, type) do
      table
      |> column_passed_over(column, opts, type)
      |> Enum.reject(&match?({_subject, :validate}, &1))
    end

    defp remove_if_exists!(table, attributes, primary_key, column) do
      if column in attributes,
        do: alter!(table, attributes, primary_key, {:remove, column}),
        else: {fn -> :ok end, attributes, []}
    end

    defp existing!(table, attributes, column) do
      unless column in attributes do
        raise ArgumentError,
              "column #{table}.#{column} does not exist: #{inspect(attributes)}"
      end
    end

    # A new table and a copy of the records is the way, and it is the user's
    # to write (docs/schema-changes.md §3).
    defp key_never_changes!(table, column) do
      raise ArgumentError,
            "column #{table}.#{column}: the primary key of a table never changes on Mnesia. " <>
              "Create a new table, and copy the records"
    end

    # A literal is kept in the table property, and written into the records
    # an alter adds the column to; SQL is not a value.
    defp default!(table, column, opts) do
      case Keyword.fetch(opts, :default) do
        {:ok, {:fragment, expression}} ->
          raise ArgumentError,
                "column #{table}.#{column} has default: fragment(#{inspect(expression)}), " <>
                  "an SQL expression: Mnesia keeps a value only"

        default ->
          default
      end
    end

    defp reference!(table, attributes, column, %Reference{} = reference),
      do: foreign_key!(table, attributes, column, reference)

    defp reference!(_table, _attributes, _column, _type), do: nil

    defp validate?(%Reference{} = reference), do: Map.get(reference, :validate, true) != false

    # Every value of the column names a record of the referenced table, nil
    # excepted, as on insert.
    defp check_records!(table, %Constraints.Reference{column: column} = reference) do
      position = position(attributes_of!(table), column)

      {:atomic, values} =
        :mnesia.transaction(fn ->
          :mnesia.foldl(&[elem(&1, position) | &2], [], table)
        end)

      check_values!(reference, values)
    end

    defp check_values!(%Constraints.Reference{} = reference, values) do
      {:atomic, orphans} =
        :mnesia.transaction(fn ->
          for value <- Enum.uniq(values),
              Constraints.Proto.check(reference, [{reference.column, value}]) != :ok,
              do: value
        end)

      if orphans != [] do
        raise ArgumentError,
              "column #{reference.table}.#{reference.column} cannot reference " <>
                "#{reference.to_table}.#{reference.to_column}: no record of " <>
                "#{reference.to_table} has #{inspect(Enum.take(orphans, 5), charlists: :as_lists)}. " <>
                "Give the reference validate: false to keep them"
      end
    end

    defp add_column(table, column, default, reference) do
      attributes = attributes_of!(table)
      metadata = metadata!(table, attributes)

      value =
        case default do
          {:ok, value} -> value
          :error -> nil
        end

      transform!(table, &:erlang.append_element(&1, value), attributes ++ [column])

      defaults =
        case default do
          {:ok, value} -> Map.put(metadata.defaults, column, value)
          :error -> metadata.defaults
        end

      write_metadata!(table, %{metadata | defaults: defaults})
      if reference, do: register!(reference)
      :ok
    end

    # As SQL does, the indexes that use the column go with it, and so do its
    # foreign keys.
    defp remove_column(table, column) do
      attributes = attributes_of!(table)
      metadata = metadata!(table, attributes)
      position = position(attributes, column)

      {dropped, kept} =
        metadata.indexes
        |> Enum.split_with(fn {_name, index} -> column in index.columns end)
        |> then(fn {dropped, kept} -> {dropped, Map.new(kept)} end)

      kept_columns = kept |> Map.values() |> Enum.flat_map(& &1.columns)
      unindexed = (Enum.flat_map(dropped, &elem(&1, 1).columns) -- [column]) -- kept_columns
      indexed = indexed_attributes(table, attributes)

      # Mnesia keeps its indexes by position across a transform: one after
      # the column would index the attribute that takes its place.
      moved = Enum.filter(indexed, &(position(attributes, &1) > position))

      for attribute <- Enum.uniq([column | moved] ++ unindexed),
          attribute in indexed,
          do: del_index!(table, attribute)

      transform!(table, &Tuple.delete_at(&1, position), List.delete(attributes, column))
      for attribute <- moved -- unindexed, do: add_index!(table, attribute)

      write_metadata!(table, %{
        metadata
        | indexes: kept,
          defaults: Map.delete(metadata.defaults, column)
      })

      unregister!(&(&1.table == table and &1.column == column))
    end

    defp modify_column(table, column, default, reference, drop?) do
      with {:ok, value} <- default do
        metadata = metadata!(table, attributes_of!(table))
        write_metadata!(table, %{metadata | defaults: Map.put(metadata.defaults, column, value)})
      end

      if reference != nil or drop?, do: unregister!(&(&1.table == table and &1.column == column))
      if reference, do: register!(reference)
      :ok
    end

    # :ignore rewrites no record: the attribute is renamed in place, and
    # Mnesia's indexes stay on their positions. A column of the key may be
    # renamed: the key is the same.
    defp rename_column(table, from, to) do
      attributes = attributes_of!(table)
      metadata = metadata!(table, attributes)
      rename = fn column -> if column == from, do: to, else: column end

      transform!(table, :ignore, Enum.map(attributes, rename))

      indexes =
        Map.new(metadata.indexes, fn {name, index} ->
          {name, %{index | columns: Enum.map(index.columns, rename)}}
        end)

      write_metadata!(table, %{
        metadata
        | primary_key: Enum.map(metadata.primary_key, rename),
          indexes: indexes,
          defaults: Map.new(metadata.defaults, fn {column, value} -> {rename.(column), value} end)
      })

      update_references!(fn reference ->
        %{
          reference
          | column:
              if(reference.table == table, do: rename.(reference.column), else: reference.column),
            to_column:
              if(reference.to_table == table,
                do: rename.(reference.to_column),
                else: reference.to_column
              )
        }
      end)
    end

    # One schema transaction, in which Mnesia rewrites every record and
    # rebuilds its indexes; the table property is kept.
    defp transform!(table, fun, attributes) do
      case :mnesia.transform_table(table, fun, attributes) do
        {:atomic, :ok} -> :ok
        {:aborted, reason} -> raise Error, reason: reason
      end
    end

    defp indexed_attributes(table, attributes),
      do:
        for(position <- :mnesia.table_info(table, :index), do: Enum.at(attributes, position - 2))

    ###
    ### Foreign keys of every table
    ###

    # The rows of mnesia_constraints are keyed by the table a foreign key is
    # from: those *to* a table are found by reading them all, a few at most.
    defp references(keep?) do
      for {@constraints, _table, reference} <- reference_rows(keep?), do: reference
    end

    defp reference_rows(keep?) do
      {:atomic, rows} =
        :mnesia.transaction(fn ->
          :mnesia.foldl(
            fn
              {@constraints, _table, %Constraints.Reference{} = reference} = row, rows ->
                if keep?.(reference), do: [row | rows], else: rows

              _row, rows ->
                rows
            end,
            [],
            @constraints
          )
        end)

      rows
    end

    defp unregister!(keep?) do
      rows = reference_rows(keep?)
      {:atomic, :ok} = :mnesia.transaction(fn -> Enum.each(rows, &:mnesia.delete_object/1) end)
      :ok
    end

    defp update_references!(update) do
      rows = reference_rows(&(update.(&1) != &1))

      {:atomic, :ok} =
        :mnesia.transaction(fn ->
          Enum.each(rows, fn {@constraints, _table, reference} = row ->
            :ok = :mnesia.delete_object(row)
            updated = update.(reference)
            :ok = :mnesia.write({@constraints, updated.table, updated})
          end)
        end)

      :ok
    end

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

    defp create_index(table, name, %{columns: columns} = index, kind) do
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
          write_metadata!(table, %{metadata | indexes: Map.put(indexes, name, index)})
          check_unique!(table, name, index, attributes, metadata.primary_key)
      end
    end

    # The property is written first: from then on every write is checked, and
    # a record written during the scan is checked by the scan or by the
    # write. A duplicate found leaves no index behind.
    defp check_unique!(table, name, %{unique: true, columns: columns} = index, attributes, key) do
      # One that holds the primary key: no two records share it.
      case key -- columns != [] and duplicate(table, index, attributes) do
        falsy when falsy in [false, nil] ->
          :ok

        values ->
          drop_index(table, name, :drop)

          raise ArgumentError,
                "unique index #{name} cannot be created: more than one record of table " <>
                  "#{table} holds #{inspect(Enum.zip(columns, values))}"
      end
    end

    defp check_unique!(_table, _name, _index, _attributes, _primary_key), do: :ok

    # O(n), with every value seen kept: what a migration does once. The read
    # lock of foldl on the whole table holds the writes until the scan ends.
    defp duplicate(table, %{columns: columns, nulls_distinct: nulls_distinct}, attributes) do
      positions = Enum.map(columns, fn column -> position(attributes, column) end)

      {:atomic, {_seen, duplicate}} =
        :mnesia.transaction(fn ->
          :mnesia.foldl(
            fn
              _record, {_seen, values} = found when values != nil ->
                found

              record, {seen, nil} ->
                values = Enum.map(positions, &elem(record, &1))

                cond do
                  nulls_distinct and nil in values -> {seen, nil}
                  MapSet.member?(seen, values) -> {seen, values}
                  true -> {MapSet.put(seen, values), nil}
                end
            end,
            {MapSet.new(), nil},
            table
          )
        end)

      duplicate
    end

    # The first element of a record is its record name.
    defp position(attributes, column),
      do: Enum.find_index(attributes, &(&1 == column)) + 1

    defp rename_index(table, name, new_name) do
      attributes = attributes_of!(table)
      metadata = metadata!(table, attributes)

      case metadata.indexes do
        %{^new_name => _} ->
          raise ArgumentError, "index #{new_name} already exists on table #{table}"

        %{^name => index} = indexes ->
          indexes = indexes |> Map.delete(name) |> Map.put(new_name, index)
          write_metadata!(table, %{metadata | indexes: indexes})

        _indexes ->
          raise ArgumentError, "there is no index #{name} on table #{table}"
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
        {%{columns: columns}, indexes} ->
          kept = indexes |> Map.values() |> Enum.flat_map(& &1.columns)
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
    # A property of version 1 is written back as the current version.
    defp metadata!(table, attributes) do
      case {Property.fetch(table), attributes} do
        {{:ok, metadata}, _attributes} ->
          metadata

        {:error, [:__key__ | _]} ->
          raise ArgumentError,
                "table #{table} has a composite key, and was not created by a migration: " <>
                  "its primary key is unknown"

        {:error, [key | _]} ->
          Property.new([key])
      end
    end

    defp write_metadata!(table, metadata) do
      case :mnesia.write_table_property(table, Property.user_property(metadata)) do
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
  end
end
