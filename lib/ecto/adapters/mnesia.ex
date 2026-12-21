defmodule Ecto.Adapters.Mnesia do
  @moduledoc """
  The Ecto adapter for Mnesia, the database of Erlang/OTP.

  A repository uses it as any adapter:

  ```elixir
  defmodule Blog.Repo do
    use Ecto.Repo,
      otp_app: :blog,
      adapter: Ecto.Adapters.Mnesia
  end
  ```

  `mix ecto.create` creates the schema of Mnesia, and the repository does
  not start before. Tables are created by migrations, with ecto_sql: see
  [Migrations](migrations.md). [Getting started](getting-started.md)
  goes from a new project to a repository that migrates, writes, reads and
  is tested.

  ## Options

  The options of the repository, in its configuration:

    * `:path` - the directory of Mnesia. Defaults to the application
      environment `:mnesia, :dir`, and without it to `priv/mnesia` in the
      directory of the `:otp_app`. If Mnesia runs with another directory, the
      repository stops it, and starts it again with this one.
    * `:nodes` - the nodes that hold the schema of Mnesia, which
      `mix ecto.create` creates, and a copy on disc of each table that a
      migration creates without saying where. A migration takes its lock over
      them. Defaults to `[node()]`.
    * `:timeout` - in milliseconds, how long the repository waits at start
      for every table of Mnesia to be loaded, and a migration for a table it
      creates. Defaults to `15_000`. A repository whose tables are not loaded
      in time does not start.
    * `:unsupported_ddl` - what a migration does with an option that Mnesia
      has no use for, such as `null: false`: `:warn` logs it, `:ignore` does
      not, `:raise` refuses the migration. Defaults to `:warn`.
    * `:durable_writes` - `true` makes each write reach the disc before it
      returns: insert, update, delete, `insert_all`, `update_all`,
      `delete_all`, and `Repo.transaction/2` when it commits. Defaults to
      `false`, where Mnesia writes the log of a commit to disc up to two
      seconds after it returns, and a VM that halts meanwhile without
      stopping Mnesia loses it. A durable write waits for the disc, which
      costs milliseconds where a write costs microseconds. A disc that
      cannot be written raises `Ecto.Adapters.Mnesia.Error`, the write
      committed. [What Mnesia changes](mnesia.md) says when it matters.

  ## Table options

  A migration gives Mnesia options to a table as a keyword list,
  `table(:comments, options: [type: :set])`:

    * `:disc_copies`, `:ram_copies` and `:disc_only_copies` - the nodes that
      hold a copy of the table, as `:mnesia.create_table/2` takes them. Without
      any of them, the table is in `:disc_copies` on the `:nodes` of the
      repository.
    * `:type` - `:ordered_set`, the default, or `:set`. `:bag` raises: a
      primary key identifies one record.
    * `:load_order`, `:majority`, `:storage_properties`, `:local_content` and
      `:access_mode` - given to Mnesia as they are.

  Any other key raises an `ArgumentError`. Options given as a string are
  SQL, and are passed over as `:unsupported_ddl` says.

  ## Limitations

  What an SQL adapter does, and this one does not, in short;
  [What Mnesia changes](mnesia.md) says more:

    * No SQL. `fragment/1` is not supported in a query, and a string given to
      `execute/1` in a migration raises.
    * Aggregates, `Repo.aggregate/3` or `count/1` in a `select`, raise
      `Ecto.QueryError`.
    * A `left_join` returns the rows of an inner join. Joins deeper than one
      level and `many_to_many` associations are not supported.
    * `Repo.insert_all/3` with `:placeholders` raises an `ArgumentError`.
    * `:on_conflict` as a query or a keyword list (`[inc: [count: 1]]`), and
      a `:conflict_target` of `{:unsafe_fragment, _}`, raise an
      `ArgumentError`. `:nothing`, `:replace_all`, `{:replace, fields}` and
      `{:replace_all_except, fields}` act on the primary key or on a unique
      index.
    * `Repo.delete_all/2` of a query with a `select` deletes by the first
      value selected, which must be the primary key.
    * Migrations do not run in a transaction: each command runs on its own.
    * `alter` rewrites every record of its table for each `add` and `remove`;
      the primary key never changes, and a table cannot be renamed.
    * Writes to a table with a unique index are serialised: the adapter checks
      the index, and its check locks the whole table.
    * The `on_delete` or `on_update` of a foreign key whose column has no
      index reads the whole referencing table, at each delete or update of a
      record it references.
    * There is no sandbox for tests: `Ecto.Adapters.SQL.Sandbox` is SQL's.
    * Mnesia runs a transaction again when it meets a lock conflict: a side
      effect inside `Repo.transaction/2` may happen more than once.
    * A write is on disc up to two seconds after it returns, unless the
      repository has `durable_writes: true`: a VM that halts meanwhile,
      without stopping Mnesia, loses it.

  ## Compatibility

  Every 1.x release keeps:

    * the names of `Ecto.Adapters.Mnesia` and `Ecto.Adapters.Mnesia.Error`,
      and the `:reason` of the error;
    * the options of the repository and the table options above, and what
      they mean;
    * the name under which a constraint reaches a changeset: the name that
      ecto_sql gives the index or the foreign key, which
      `Ecto.Changeset.unique_constraint/3` and
      `Ecto.Changeset.foreign_key_constraint/3` take by default;
    * the data on disc. The tables, their records, and what the adapter keeps
      beside them (the table property `:ecto3_mnesia`, and the tables
      `mnesia_constraints` and `mnesia_id_seq`), written by 0.3 or by an
      earlier 1.x, are read by every later 1.x.

  The other modules of this package are internal, and change in any release.
  """

  # @dialyzer :no_return

  @behaviour Ecto.Adapter
  @behaviour Ecto.Adapter.Queryable
  @behaviour Ecto.Adapter.Schema
  @behaviour Ecto.Adapter.Storage
  @behaviour Ecto.Adapter.Transaction

  @rollback {__MODULE__, :rollback}

  alias Ecto.Adapters.Mnesia
  alias Ecto.Adapters.Mnesia.Config
  alias Ecto.Adapters.Mnesia.Connection
  alias Ecto.Adapters.Mnesia.Constraint
  alias Ecto.Adapters.Mnesia.Constraint.Unique
  alias Ecto.Adapters.Mnesia.Property
  alias Ecto.Adapters.Mnesia.Query
  alias Ecto.Adapters.Mnesia.Record
  alias Ecto.Adapters.Mnesia.Source
  alias Ecto.Adapters.Mnesia.Storage
  alias Ecto.Adapters.Mnesia.Type

  require Logger

  @doc false
  @impl Ecto.Adapter
  defmacro __before_compile__(_env), do: []

  # Mnesia has no connection to check out: the repository starts once its
  # tables are loaded (Connection), and the function runs.
  @doc false
  @impl Ecto.Adapter
  def checkout(_meta, _options, function) do
    Process.put({__MODULE__, :checkout}, true)

    ret = function.()

    Process.delete({__MODULE__, :checkout})
    ret
  end

  @doc false
  @impl Ecto.Adapter
  def checked_out?(_adapter_meta) do
    Process.get({__MODULE__, :checkout}, false)
  end

  @doc false
  @impl Ecto.Adapter
  def ensure_all_started(options, _type) do
    _config =
      options
      |> Config.new()
      |> Config.ensure_mnesia_config()

    Application.ensure_all_started(:mnesia)
  end

  @doc false
  @impl Ecto.Adapter
  def init(options \\ []) do
    config = Config.new(options)

    if Storage.status(config) == :down do
      raise "Mnesia storage is down. Please run `mix ecto.create`"
    end

    {:ok, Connection.child_spec(config), config}
  end

  @doc false
  @impl Ecto.Adapter
  def dumpers(:utc_datetime, type), do: [type, &Type.dump_datetime(&1, :second)]

  def dumpers(:utc_datetime_usec, type), do: [type, &Type.dump_datetime(&1, :microsecond)]

  def dumpers(:naive_datetime, type), do: [type, &Type.dump_naive_datetime(&1, :second)]

  def dumpers(:naive_datetime_usec, type), do: [type, &Type.dump_naive_datetime(&1, :microsecond)]

  def dumpers(:date, type), do: [type, &Type.dump_date/1]

  def dumpers(:time, type), do: [type, &Type.dump_time/1]

  def dumpers(:time_usec, type), do: [type, &Type.dump_time_usec/1]

  def dumpers(_, type), do: [type]

  @doc false
  @impl Ecto.Adapter
  def loaders(:utc_datetime, type), do: [&Type.load_datetime(&1, :second), type]

  def loaders(:utc_datetime_usec, type), do: [&Type.load_datetime(&1, :microsecond), type]

  def loaders(:naive_datetime, type), do: [&Type.load_naive_datetime(&1, :second), type]

  def loaders(:naive_datetime_usec, type), do: [&Type.load_naive_datetime(&1, :microsecond), type]

  def loaders(:date, type), do: [&Type.load_date/1, type]

  def loaders(:time, type), do: [&Type.load_time/1, type]

  def loaders(:time_usec, type), do: [&Type.load_time_usec/1, type]

  def loaders(_primitive, type), do: [type]

  @doc false
  @impl Ecto.Adapter.Queryable
  def prepare(type, %Ecto.Query{} = query) do
    q = Query.from_ecto_query(type, query)
    {q.cache, q}
  end

  @doc false
  @impl Ecto.Adapter.Queryable
  def execute(adapter_meta, _query_meta, {:cache, update, prepared}, params, _opts) do
    {:ok, result} = mnesia_call(adapter_meta, prepared, params)
    update.(prepared)
    result
  end

  def execute(adapter_meta, _query_meta, {:cached, _update, _reset, cached}, params, _opts) do
    {:ok, result} = mnesia_call(adapter_meta, cached, params)
    result
  end

  def execute(adapter_meta, _query_meta, {:nocache, prepared}, params, _opts) do
    {:ok, result} = mnesia_call(adapter_meta, prepared, params)
    result
  end

  # `prepare/2` answers `:cache`, so Ecto passes `{:cache, …}` then
  # `{:cached, …}`, as to `execute/5`; `{:nocache, …}` was the only shape
  # matched, and every stream failed.
  @doc false
  @impl Ecto.Adapter.Queryable
  def stream(adapter_meta, query_meta, {:cache, update, prepared}, params, opts) do
    update.(prepared)
    stream(adapter_meta, query_meta, {:nocache, prepared}, params, opts)
  end

  def stream(adapter_meta, query_meta, {:cached, _update, _reset, cached}, params, opts) do
    stream(adapter_meta, query_meta, {:nocache, cached}, params, opts)
  end

  def stream(_adapter_meta, _query_meta, {:nocache, prepared}, params, _opts) do
    # Ecto reads a stream as chunks of `{count, rows}`: the rows are read in
    # one transaction, so they are one chunk.
    rows = stream_rows(prepared, params)
    [{length(rows), rows}]
  end

  defp stream_rows(%Mnesia.Query{query: query, sort: sort, answers: answers}, params) do
    case :mnesia.transaction(fn ->
           query.(params)
           |> sort.()
           |> answers.(params)
           |> Enum.map(&Tuple.to_list(&1))
         end) do
      {:atomic, result} -> result
      {:aborted, reason} -> abort!(reason)
    end
  end

  @doc false
  @impl Ecto.Adapter.Schema
  def autogenerate(:id), do: nil

  def autogenerate(:binary_id), do: Ecto.UUID.generate()

  # The next value of the autogenerated `key` of `table_name`; Record calls
  # it when an insert has no id.
  @doc false
  @spec next_id(atom(), atom()) :: integer()
  def next_id(table_name, key) do
    :mnesia.dirty_update_counter(Connection.id_seq({table_name, key}), 1)
  end

  @doc false
  @impl Ecto.Adapter.Schema
  def insert(adapter_meta, schema_meta, params, on_conflict, returning, _opts) do
    source = Source.new(schema_meta)
    on_conflict = on_conflict!(source, on_conflict)

    case write_tx(adapter_meta, fn -> upsert(source, params, on_conflict) end) do
      {time, {:atomic, written}} ->
        Logger.debug("QUERY OK source=#{inspect(schema_meta.source)} type=insert db=#{time}µs")

        # Nothing written, on_conflict: :nothing: no value, as an SQL
        # database returns no row, and the struct keeps what it had.
        case written do
          [record] -> {:ok, Record.select(record, returning, source)}
          [] -> {:ok, []}
        end

      {time, {:aborted, {:invalid, constraints}}} ->
        Logger.debug(
          "QUERY ERROR source=#{inspect(schema_meta.source)} type=insert db=#{time}µs #{inspect(constraints)}"
        )

        {:invalid, constraints}

      {_time, {:aborted, reason}} ->
        abort!(reason)
    end
  end

  @doc false
  @impl Ecto.Adapter.Schema
  def insert_all(adapter_meta, schema, header, records, on_conflict, returning, [], opts),
    do: do_insert_all(adapter_meta, schema, header, records, on_conflict, returning, opts)

  def insert_all(_, _, _, _, _, _, _placeholders, _),
    do: raise(ArgumentError, ":placeholders is not supported by mnesia")

  @doc false
  @impl Ecto.Adapter.Schema
  def update(adapter_meta, schema_meta, params, filters, returning, _opts) do
    source = Source.new(schema_meta)

    # The record is read and written in one transaction: in two, a record
    # deleted in between was written back.
    case write_tx(adapter_meta, fn -> update_one(source, filters, params) end) do
      {time, {:atomic, nil}} ->
        Logger.debug(
          "QUERY ERROR source=#{inspect(source.table)} type=update db=#{time}µs \"No results\""
        )

        {:error, :stale}

      {time, {:atomic, updated}} ->
        Logger.debug("QUERY OK source=#{inspect(source.table)} type=update db=#{time}µs")

        {:ok, Record.select(updated, returning, source)}

      {time, {:aborted, {:invalid, constraints}}} ->
        Logger.debug(
          "QUERY ERROR source=#{inspect(source.table)} type=update db=#{time}µs #{inspect(constraints)}"
        )

        {:invalid, constraints}

      {_time, {:aborted, reason}} ->
        abort!(reason)
    end
  end

  @doc false
  @impl Ecto.Adapter.Schema
  def delete(adapter_meta, schema_meta, filters, returning, _opts) do
    source = Source.new(schema_meta)

    # The record is read and deleted in one transaction, so that nothing
    # writes between the two, and `returning` is answered from what was read.
    case write_tx(adapter_meta, fn -> delete_one(source, filters) end) do
      {time, {:atomic, nil}} ->
        Logger.debug(
          "QUERY ERROR source=#{inspect(source.table)} type=delete db=#{time}µs \"No results\""
        )

        {:error, :stale}

      {time, {:atomic, record}} ->
        Logger.debug("QUERY OK source=#{inspect(source.table)} type=delete db=#{time}µs")

        {:ok, Record.select(record, returning, source)}

      # A foreign key to the record refuses its delete: no_assoc_constraint/3
      # makes it a changeset error.
      {time, {:aborted, {:invalid, constraints}}} ->
        Logger.debug(
          "QUERY ERROR source=#{inspect(source.table)} type=delete db=#{time}µs #{inspect(constraints)}"
        )

        {:invalid, constraints}

      {_time, {:aborted, reason}} ->
        abort!(reason)
    end
  end

  @doc false
  @impl Ecto.Adapter.Transaction
  def in_transaction?(_adapter_meta), do: :mnesia.is_transaction()

  @doc false
  @impl Ecto.Adapter.Transaction
  def transaction(adapter_meta, _options, function) when is_function(function, 0) do
    case function |> :mnesia.transaction() |> durable(adapter_meta) do
      {:atomic, result} -> {:ok, result}
      {:aborted, {@rollback, value}} -> {:error, value}
      {:aborted, reason} -> abort!(reason)
    end
  end

  @doc false
  @impl Ecto.Adapter.Transaction
  @spec rollback(Ecto.Adapter.adapter_meta(), term()) :: no_return()
  def rollback(_adapter_meta, value) do
    if :mnesia.is_transaction() do
      # Tagged, so that transaction/3 tells it from an abort of Mnesia, which
      # raises.
      :mnesia.abort({@rollback, value})
    else
      raise "not inside transaction"
    end
  end

  @doc false
  @impl Ecto.Adapter.Storage
  defdelegate storage_up(config), to: Storage, as: :up

  @doc false
  @impl Ecto.Adapter.Storage
  defdelegate storage_down(config), to: Storage, as: :down

  @doc false
  @impl Ecto.Adapter.Storage
  defdelegate storage_status(config), to: Storage, as: :status

  # ecto_sql is optional: an application that does not migrate compiles
  # without it, and without a warning.
  if Code.ensure_loaded?(Ecto.Adapter.Migration) do
    @behaviour Ecto.Adapter.Migration

    # :mnesia.create_table/2 inside a transaction aborts with
    # nested_transaction.
    @doc false
    @impl Ecto.Adapter.Migration
    def supports_ddl_transaction?, do: false

    @doc false
    @impl Ecto.Adapter.Migration
    defdelegate execute_ddl(meta, command, options), to: Mnesia.DDL

    # One migrator at a time over the nodes of the repository, which share
    # Mnesia's schema. :global.trans/3 retries until it has the lock.
    @doc false
    @impl Ecto.Adapter.Migration
    def lock_for_migrations(%{nodes: nodes}, options, function) do
      resource = {__MODULE__, :migrations, Keyword.fetch!(options, :migration_source)}
      :global.trans({resource, self()}, function, nodes)
    end
  end

  ###
  ### Priv
  ###
  defp do_insert_all(adapter_meta, schema_meta, _header, records, on_conflict, returning, _opts) do
    source = Source.new(schema_meta)
    on_conflict = on_conflict!(source, on_conflict)

    case write_tx(adapter_meta, fn -> Enum.flat_map(records, &upsert(source, &1, on_conflict)) end) do
      {time, {:atomic, written}} ->
        # Without :returning, Ecto takes nil, as an SQL adapter gives it, and
        # makes a struct of each row otherwise.
        result =
          if returning != [] do
            Enum.map(written, fn record ->
              record
              |> Record.select(returning, source)
              |> Enum.map(&elem(&1, 1))
            end)
          end

        Logger.debug(
          "QUERY OK source=#{inspect(schema_meta.source)} type=insert_all db=#{time}µs"
        )

        {length(written), result}

      # A violation is not a changeset error here: there is no changeset. It
      # raises, {:invalid, constraints}, and none of the records is written.
      {_time, {:aborted, reason}} ->
        abort!(reason)
    end
  end

  defp mnesia_call(
         _adapter_meta,
         %Mnesia.Query{
           type: :all,
           sources: sources,
           query: query,
           sort: sort,
           answers: answers
         },
         params
       ) do
    case tc_tx(fn ->
           query.(params)
           |> sort.()
           |> answers.(params)
           |> Enum.map(&Tuple.to_list(&1))
         end) do
      {time, {:atomic, result}} ->
        Logger.debug("QUERY OK sources=#{tables(sources)} type=all db=#{time}µs")

        {:ok, {length(result), result}}

      {_time, {:aborted, reason}} ->
        abort!(reason)
    end
  end

  defp mnesia_call(
         adapter_meta,
         %Mnesia.Query{
           type: :update_all,
           sources: [%Source{} = source | _] = sources,
           query: query,
           answers: answers,
           new_record: new_record
         },
         params
       ) do
    case write_tx(adapter_meta, fn ->
           query.(params)
           |> answers.(params)
           |> then(fn answers ->
             references = Constraint.references_to(source.table)

             Enum.map(answers, fn tuple ->
               record = new_record.(tuple, params)
               :ok = write!(source, record)

               :ok =
                 Constraint.referenced(
                   references,
                   source.table,
                   Record.new(tuple, source),
                   record
                 )

               Record.to_schema(record, source)
             end)
           end)
         end) do
      {time, {:atomic, result}} ->
        Logger.debug("QUERY OK sources=#{tables(sources)} type=update_all db=#{time}µs")

        {:ok, {length(result), result}}

      {_time, {:aborted, reason}} ->
        abort!(reason)
    end
  end

  defp mnesia_call(
         adapter_meta,
         %Mnesia.Query{
           original: original,
           type: :delete_all,
           sources: [%Source{} = source | _] = sources,
           query: query,
           answers: answers
         },
         params
       ) do
    case write_tx(adapter_meta, fn ->
           # The foreign keys to the table act on the record deleted, which is
           # read for them: the answer holds what the query selects.
           references = Constraint.references_to(source.table)

           query.(params)
           |> answers.(params)
           |> Enum.map(fn tuple ->
             # Works only if query selects id at first, see: https://gitlab.com/patatoid/ecto3_mnesia/-/issues/15
             id = elem(tuple, 0)

             # One that an action of an earlier delete deleted is gone.
             with [_ | _] <- references,
                  [record] <- :mnesia.read(source.table, id, :write) do
               :ok = :mnesia.delete(source.table, id, :write)
               Constraint.referenced(references, source.table, record, :deleted)
             else
               _ -> :mnesia.delete(source.table, id, :write)
             end

             Tuple.to_list(tuple)
           end)
         end) do
      {time, {:atomic, records}} ->
        Logger.debug("QUERY OK sources=#{tables(sources)} type=delete_all db=#{time}µs")

        result =
          case original.select do
            nil -> nil
            %Ecto.Query.SelectExpr{} -> records
          end

        {:ok, {length(records), result}}

      {_time, {:aborted, reason}} ->
        abort!(reason)
    end
  end

  # What on_conflict and conflict_target say, read before the transaction
  # (docs/schema-changes.md §3): an action (:raise, :nothing or {:replace,
  # columns}), and which conflict it acts on: :any for :nothing without a
  # target, :key, or the name of one unique index. Any other conflict is a
  # constraint error.
  defp on_conflict!(_source, {:raise, [], []}), do: {:raise, :any}

  defp on_conflict!(source, {:nothing, [], target}),
    do: {:nothing, if(target == [], do: :any, else: conflict_target!(source, target))}

  # :replace_all, {:replace_all_except, _} and {:replace, _} are the columns
  # to replace. Without a target, the conflict is on the key, as SQL wants a
  # target there.
  defp on_conflict!(source, {columns, [], target}) when is_list(columns),
    do: {{:replace, columns}, if(target == [], do: :key, else: conflict_target!(source, target))}

  defp on_conflict!(_source, {%Ecto.Query{}, _params, _target}) do
    raise ArgumentError,
          "on_conflict as a query or a keyword list, such as [inc: [count: 1]], " <>
            "is not supported by Ecto.Adapters.Mnesia: give :raise, :nothing, " <>
            ":replace_all, {:replace, fields} or {:replace_all_except, fields}"
  end

  defp conflict_target!(_source, {:unsafe_fragment, fragment}) do
    raise ArgumentError,
          "conflict_target {:unsafe_fragment, #{inspect(fragment)}} is SQL, " <>
            "which Ecto.Adapters.Mnesia cannot run: give columns"
  end

  # The columns of the primary key, or of one unique index, in any order. A
  # unique index that holds the whole key conflicts when the key does.
  defp conflict_target!(%Source{table: table, primary_key: primary_key}, columns) do
    target = Enum.sort(columns)
    sorted_key = Enum.sort(primary_key)

    case Enum.find(unique_indexes(table), fn {_name, index} -> Enum.sort(index) == target end) do
      _ when target == sorted_key ->
        :key

      nil ->
        raise ArgumentError,
              "conflict_target #{inspect(columns)} names neither the primary key " <>
                "#{inspect(primary_key)} nor a unique index of table #{table}"

      {name, index} ->
        if primary_key -- index == [], do: :key, else: Atom.to_string(name)
    end
  end

  defp unique_indexes(table) do
    case Property.fetch(table) do
      {:ok, %{indexes: indexes}} ->
        for {name, %{unique: true, columns: columns}} <- indexes, do: {name, columns}

      :error ->
        []
    end
  end

  # The record is written unless it conflicts: with the record of the same
  # key, or with a record that a unique index finds (Unique.conflicts/2).
  # Returns what was written.
  defp upsert(source, params, {:raise, :any}) do
    record = new_record(params, source)

    case key_conflict(source, record) do
      [] ->
        :ok = write!(source, record)
        [record]

      [_existing] ->
        :mnesia.abort({:invalid, key_constraints(source)})
    end
  end

  defp upsert(source, params, {action, target}) do
    record = new_record(params, source)

    conflicts =
      Enum.map(key_conflict(source, record), &{:key, &1}) ++ Unique.conflicts(source, record)

    {targeted, others} =
      Enum.split_with(conflicts, fn {on, _existing} -> target in [:any, on] end)

    # A record that conflicts on the target is the one acted on: that it
    # conflicts on another index too is no error, as in SQL.
    acted_on = for {_on, existing} <- targeted, do: elem(existing, 1)
    errors = for {on, existing} <- others, elem(existing, 1) not in acted_on, uniq: true, do: on

    case {errors, targeted, action} do
      {[_ | _], _targeted, _action} ->
        :mnesia.abort({:invalid, Enum.flat_map(errors, &constraints(source, &1))})

      {[], [], _action} ->
        :ok = write!(source, record)
        [record]

      {[], _targeted, :nothing} ->
        []

      # The record found is updated, by its own key.
      {[], [{_on, existing} | _], {:replace, columns}} ->
        updated = Record.update(existing, params, source, columns -- key_columns(source))
        :ok = write!(source, updated, existing)
        [updated]
    end
  end

  defp new_record(params, source), do: params |> Record.gen_id(source) |> Record.new(source)

  defp key_conflict(source, record), do: :mnesia.read(source.table, elem(record, 1), :write)

  defp constraints(source, :key), do: key_constraints(source)
  defp constraints(_source, name), do: [{:unique, name}]

  # As ecto_sql names an index of each column of the key, which
  # unique_constraint/3 takes by default.
  defp key_constraints(%Source{table: table, primary_key: primary_key}),
    do: for(column <- primary_key, do: {:unique, "#{table}_#{column}_index"})

  defp key_columns(%Source{primary_key: primary_key}), do: [:__key__ | primary_key]

  # The key of Mnesia is the first element after the record name, whatever
  # the primary key: :__key__ when it is composite.
  defp delete_one(source, filters) do
    case Mnesia.Query.MatchSpec.read_filtered(source, filters) do
      [] ->
        nil

      [record] ->
        :ok = :mnesia.delete(source.table, elem(record, 1), :write)
        :ok = Constraint.referenced(source.table, record, :deleted)
        record
    end
  end

  defp update_one(source, filters, params) do
    case Mnesia.Query.MatchSpec.read_filtered(source, filters) do
      [] -> nil
      [record] -> do_update(record, params, source)
    end
  end

  defp do_update(record, updates, source) do
    updated = Record.update(record, updates, source)
    :ok = write!(source, updated, record)
    updated
  end

  # Every write of a record goes through here, in its transaction: the
  # foreign keys of its table and its unique indexes are checked, and a
  # violation aborts with all of them, which Ecto reads as constraint errors.
  # Written over `old`, the foreign keys to the table act on what changed.
  defp write!(source, record, old \\ nil) do
    params = Record.select_all(record, source)

    case Constraint.check(source, params) ++ Unique.check(source, record) do
      [] ->
        :ok = :mnesia.write(source.table, record, :write)
        if old, do: Constraint.referenced(source.table, old, record), else: :ok

      violated ->
        :mnesia.abort({:invalid, violated})
    end
  end

  defp tc_tx(fun), do: :timer.tc(:mnesia, :transaction, [fun])

  # Every write, timed with the wait for the disc that :durable_writes adds.
  defp write_tx(adapter_meta, fun),
    do: :timer.tc(fn -> fun |> :mnesia.transaction() |> durable(adapter_meta) end)

  # Mnesia appends a commit to its log asynchronously, and the log reaches
  # the disc up to 2 seconds later: a VM that halts meanwhile loses it
  # (#40). :mnesia.sync_transaction/1 does not wait for the disc;
  # :mnesia.sync_log/0 does. Only the outermost transaction waits, once it
  # has committed: inside a transaction, Mnesia may run the function again,
  # and nothing is committed yet.
  defp durable({:atomic, _} = result, %{durable_writes: true}) do
    if not :mnesia.is_transaction() do
      case :mnesia.sync_log() do
        :ok -> :ok
        {:error, reason} -> raise Mnesia.Error, reason: {:sync_log, reason}
      end
    end

    result
  end

  defp durable(result, _adapter_meta), do: result

  # The tables of a query, for its log: a whole %Source{} is hundreds of
  # characters, which made the log of a read mostly noise.
  defp tables(sources), do: Enum.map_join(sources, ",", & &1.table)

  # Raises what made :mnesia.transaction/1 abort. Its callers first match the
  # aborts they answer themselves: {:invalid, constraints}, and a rollback.
  #
  # Mnesia returns an exception raised inside the transaction as
  # {exception, stacktrace}, an Erlang error as {reason, stacktrace} and a
  # throw as {:throw, value}: each is raised again as it was. Anything else
  # ({:no_exists, table}, an exit, :mnesia.abort/1) is
  # Ecto.Adapters.Mnesia.Error.
  defp abort!({exception, stacktrace}) when is_exception(exception) and is_list(stacktrace),
    do: reraise(exception, stacktrace)

  defp abort!({:throw, value}), do: throw(value)

  defp abort!({reason, [{module, _fun, _arity, location} | _] = stacktrace})
       when is_atom(module) and is_list(location),
       do: :erlang.raise(:error, reason, stacktrace)

  defp abort!(reason), do: raise(Mnesia.Error, reason: reason)
end
