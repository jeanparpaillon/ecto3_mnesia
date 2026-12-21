defmodule Ecto.Adapters.Mnesia.Connection do
  @moduledoc false
  use GenServer

  alias Ecto.Adapters.Mnesia.Config
  alias Ecto.Adapters.Mnesia.Constraint.Reference

  @id_seq_table_name :mnesia_id_seq
  @constraints :mnesia_constraints

  # The struct of a foreign key of 0.3 and of the old API, which this
  # application no longer has: its rows are matched as maps.
  @foreign_key Ecto.Adapters.Mnesia.Constraint.ForeignKey

  defmodule State do
    @moduledoc false
    defstruct config: nil
  end

  def start_link(config) do
    __MODULE__
    |> GenServer.start_link(config, name: __MODULE__)
    |> case do
      {:ok, pid} -> {:ok, pid}
      {:error, {:already_started, pid}} -> {:ok, pid}
      {:error, reason} -> {:error, reason}
    end
  end

  @impl GenServer
  def init(config) do
    config = Config.ensure_mnesia_config(config)

    # So that terminate/2 runs when the repository is stopped.
    Process.flag(:trap_exit, true)

    # Every table, not only the adapter's own: a table on disc is loaded
    # after Mnesia starts, and a query would read it before then and abort
    # with no_exists. The repository starts once they are all loaded, or
    # fails to.
    tables = :mnesia.system_info(:tables) -- [:schema]

    case :mnesia.wait_for_tables(tables, config.timeout) do
      :ok ->
        :ok = convert_foreign_keys(tables)
        {:ok, %State{config: config}}

      {:timeout, not_loaded} ->
        {:stop, {:tables_not_loaded, not_loaded, config.timeout}}

      {:error, reason} ->
        {:stop, reason}
    end
  end

  # Mnesia writes a transaction to its log, and the log reaches the disc
  # when Mnesia stops, or later. A VM halted without stopping Mnesia, as Mix
  # does after `mix ecto.migrate`, which stops the repository first, lost
  # the versions recorded and the foreign keys registered.
  @impl GenServer
  def terminate(_reason, _state) do
    :mnesia.sync_log()
  catch
    # Mnesia stopped before the repository.
    :exit, _ -> :ok
  end

  def id_seq_table_name, do: @id_seq_table_name

  def id_seq(source), do: {@id_seq_table_name, source}

  # A foreign key that 0.3 or the old API stored is a %ForeignKey{}, which
  # holds the %Source{} of both ends, and the pair of columns in `fields`.
  # Its module is gone, and Constraint.Proto would fail on it at every write
  # to its table: it becomes the %Reference{} a migration would have
  # registered, in one transaction. A database without one is left alone,
  # so that a second start changes nothing.
  defp convert_foreign_keys(tables) do
    if @constraints in tables do
      {:atomic, :ok} = :mnesia.transaction(fn -> convert_foreign_keys() end)
    end

    :ok
  end

  defp convert_foreign_keys do
    @constraints
    |> :mnesia.match_object({@constraints, :_, %{__struct__: @foreign_key}}, :write)
    |> Enum.each(fn {@constraints, table, foreign_key} = row ->
      :ok = :mnesia.delete_object(row)

      for reference <- references(foreign_key),
          do: :ok = :mnesia.write({@constraints, table, reference})
    end)

    :ok
  end

  defp references(%{name: name, from: %{table: table}, to: %{table: to_table}, fields: fields}) do
    for {column, to_column} <- fields do
      %Reference{
        name: name,
        table: table,
        column: column,
        to_table: to_table,
        to_column: to_column
      }
    end
  end
end
