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
  [Migrations](README.md#migrations). [Getting started](getting-started.md)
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

  What an SQL adapter does, and this one does not:

    * No SQL. `fragment/1` is not supported in a query, and a string given to
      `execute/1` in a migration raises.
    * Aggregates, `Repo.aggregate/3` or `count/1` in a `select`, raise
      `Ecto.QueryError`.
    * A `left_join` returns the rows of an inner join. Joins deeper than one
      level and `many_to_many` associations are not supported.
    * `Repo.insert_all/3` with `:placeholders` raises an `ArgumentError`.
    * `Repo.delete_all/2` of a query with a `select` deletes by the first
      value selected, which must be the primary key.
    * Migrations do not run in a transaction: each command runs on its own.
    * Writes to a table with a unique index are serialised: the adapter checks
      the index, and its check locks the whole table.
    * There is no sandbox for tests: `Ecto.Adapters.SQL.Sandbox` is SQL's.
    * Mnesia runs a transaction again when it meets a lock conflict: a side
      effect inside `Repo.transaction/2` may happen more than once.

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

  import Ecto.Query

  @rollback {__MODULE__, :rollback}

  alias Ecto.Adapters.Mnesia
  alias Ecto.Adapters.Mnesia.Config
  alias Ecto.Adapters.Mnesia.Connection
  alias Ecto.Adapters.Mnesia.Constraint
  alias Ecto.Adapters.Mnesia.Constraint.Unique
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

    case tc_tx(fn -> upsert(source, params, on_conflict, adapter_meta) end) do
      {time, {:atomic, [record]}} ->
        result = Record.select(record, returning, source)
        Logger.debug("QUERY OK source=#{inspect(schema_meta.source)} type=insert db=#{time}µs")
        {:ok, result}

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
  def update(_adapter_meta, schema_meta, params, filters, returning, _opts) do
    source = Source.new(schema_meta)

    # The record is read and written in one transaction: in two, a record
    # deleted in between was written back.
    case tc_tx(fn -> update_one(source, filters, params) end) do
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
  def delete(_adapter_meta, schema_meta, filters, returning, _opts) do
    source = Source.new(schema_meta)

    # The record is read and deleted in one transaction, so that nothing
    # writes between the two, and `returning` is answered from what was read.
    case tc_tx(fn -> delete_one(source, filters) end) do
      {time, {:atomic, nil}} ->
        Logger.debug(
          "QUERY ERROR source=#{inspect(source.table)} type=delete db=#{time}µs \"No results\""
        )

        {:error, :stale}

      {time, {:atomic, record}} ->
        Logger.debug("QUERY OK source=#{inspect(source.table)} type=delete db=#{time}µs")

        {:ok, Record.select(record, returning, source)}

      {_time, {:aborted, reason}} ->
        abort!(reason)
    end
  end

  @doc false
  @impl Ecto.Adapter.Transaction
  def in_transaction?(_adapter_meta), do: :mnesia.is_transaction()

  @doc false
  @impl Ecto.Adapter.Transaction
  def transaction(_adapter_meta, _options, function) when is_function(function, 0) do
    case :mnesia.transaction(function) do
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

    case tc_tx(fn ->
           Enum.map(records, fn params ->
             upsert(source, params, on_conflict, adapter_meta)
           end)
         end) do
      {time, {:atomic, created_records}} ->
        result =
          Enum.map(created_records, fn [record] ->
            record
            |> Record.select(returning, source)
            |> Enum.map(&elem(&1, 1))
          end)

        Logger.debug(
          "QUERY OK source=#{inspect(schema_meta.source)} type=insert_all db=#{time}µs"
        )

        {length(result), result}

      {time, {:aborted, {:invalid, constraints}}} ->
        Logger.debug(
          "QUERY ERROR source=#{inspect(schema_meta.source)} type=insert_all db=#{time}µs #{inspect(constraints)}"
        )

        {0, nil}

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
         _adapter_meta,
         %Mnesia.Query{
           type: :update_all,
           sources: [%Source{} = source | _] = sources,
           query: query,
           answers: answers,
           new_record: new_record
         },
         params
       ) do
    case tc_tx(fn ->
           query.(params)
           |> answers.(params)
           |> Enum.map(&new_record.(&1, params))
           |> Enum.map(fn record ->
             :ok = write!(source, record)
             Record.to_schema(record, source)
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
         _adapter_meta,
         %Mnesia.Query{
           original: original,
           type: :delete_all,
           sources: [%Source{} = source | _] = sources,
           query: query,
           answers: answers
         },
         params
       ) do
    case tc_tx(fn ->
           query.(params)
           |> answers.(params)
           |> Enum.map(fn tuple ->
             # Works only if query selects id at first, see: https://gitlab.com/patatoid/ecto3_mnesia/-/issues/15
             id = elem(tuple, 0)
             :mnesia.delete(source.table, id, :write)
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

  defp upsert(source, params, {:raise, [], []}, adapter_meta) do
    case conflict?(params, source, adapter_meta) do
      nil ->
        do_insert(params, source)

      {_rec, constraints} ->
        :mnesia.abort({:invalid, constraints})
    end
  end

  defp upsert(source, params, {:nothing, [], []}, adapter_meta) do
    case conflict?(params, source, adapter_meta) do
      nil ->
        do_insert(params, source)

      {_rec, _constraints} ->
        [Record.new(params, source)]
    end
  end

  defp upsert(source, params, {fields, [], []}, adapter_meta) when is_list(fields) do
    all_fields = Source.fields(source)

    case all_fields -- fields do
      [] ->
        # ie replace_all
        do_insert(params, source)

      _ ->
        case conflict?(params, source, adapter_meta) do
          nil ->
            do_insert(params, source)

          {conflict, _constraints} ->
            updated = conflict |> Record.new(source) |> Record.update(params, source, fields)
            with :ok <- :mnesia.write(source.table, updated, :write), do: [updated]
        end
    end
  end

  defp do_insert(params, source) do
    record = params |> Record.gen_id(source) |> Record.new(source)
    :ok = write!(source, record)
    [record]
  end

  # The key of Mnesia is the first element after the record name, whatever
  # the primary key: :__key__ when it is composite.
  defp delete_one(source, filters) do
    case Mnesia.Query.MatchSpec.read_filtered(source, filters) do
      [] ->
        nil

      [record] ->
        :ok = :mnesia.delete(source.table, elem(record, 1), :write)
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
    :ok = write!(source, updated)
    updated
  end

  # Every write of a record goes through here, in its transaction: the
  # foreign keys of its table and its unique indexes are checked, and a
  # violation aborts with all of them, which Ecto reads as constraint errors.
  defp write!(source, record) do
    params = Record.select_all(record, source)

    case Constraint.check(source, params) ++ Unique.check(source, record) do
      [] -> :mnesia.write(source.table, record, :write)
      violated -> :mnesia.abort({:invalid, violated})
    end
  end

  defp conflict?(params, source, %{repo: repo}) do
    source
    |> Source.uniques(params)
    |> case do
      [] ->
        nil

      uniques ->
        # The table of the source, not the schema's: ecto_sql writes
        # schema_migrations through Ecto.put_meta(source: ...).
        {Atom.to_string(source.table), source.schema}
        |> from()
        |> where(^uniques)
        |> repo.one()
        |> case do
          nil ->
            nil

          conflict ->
            constraints =
              uniques
              |> Enum.reduce([], fn {key, value}, acc ->
                case Map.get(conflict, key) do
                  ^value -> [{:unique, "#{source.table}_#{key}_index"} | acc]
                  _ -> acc
                end
              end)

            {conflict, constraints}
        end
    end
  end

  defp tc_tx(fun), do: :timer.tc(:mnesia, :transaction, [fun])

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
