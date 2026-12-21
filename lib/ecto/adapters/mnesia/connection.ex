defmodule Ecto.Adapters.Mnesia.Connection do
  @moduledoc false
  use GenServer

  alias Ecto.Adapters.Mnesia.Config
  alias Ecto.Adapters.Mnesia.Storage

  @id_seq_table_name :mnesia_id_seq
  @checkout_tid Module.concat([__MODULE__, "Checkout"])

  defmodule State do
    @moduledoc false
    defstruct storage_ref: nil,
              storage_up: false,
              config: nil,
              checkout: nil,
              tables: []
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

  def add_waited_schemas(schemas),
    do: GenServer.cast(__MODULE__, {:wait_for, schemas})

  def checkout(%{timeout: timeout}),
    do: GenServer.call(__MODULE__, :checkout, timeout)

  @impl GenServer
  def init(config) do
    config = Config.ensure_mnesia_config(config)
    checkout = :ets.new(@checkout_tid, [:bag])

    # So that terminate/2 runs when the repository is stopped.
    Process.flag(:trap_exit, true)

    # Every table, not only the adapter's own: a table on disc is loaded
    # after Mnesia starts, and a query, which checks nothing out, would read
    # it before then and abort with no_exists. The repository starts once
    # they are all loaded, or fails to.
    tables = :mnesia.system_info(:tables) -- [:schema]

    case :mnesia.wait_for_tables(tables, config.timeout) do
      :ok ->
        {:ok, %State{config: config, checkout: checkout, storage_up: true}}

      {:timeout, not_loaded} ->
        {:stop, {:tables_not_loaded, not_loaded, config.timeout}}

      {:error, reason} ->
        {:stop, reason}
    end
  end

  @impl GenServer
  def handle_call(:checkout, _from, %State{storage_up: true} = s) do
    {:reply, :ok, s}
  end

  def handle_call(:checkout, from, %State{checkout: checkout} = s) do
    :ets.insert(checkout, {:checkout, from})
    {:noreply, s}
  end

  @impl GenServer
  def handle_cast({:wait_for, schemas}, %State{} = s) do
    tables =
      schemas
      |> Enum.reduce([], fn schema, acc ->
        case schema.__schema__(:source) do
          nil -> acc
          source -> [source | acc]
        end
      end)

    s = wait_for_storage(%{s | tables: s.tables ++ tables})
    {:noreply, s}
  end

  @impl GenServer
  def handle_info({:storage_up, ref}, %State{storage_ref: ref, checkout: checkout} = s) do
    checkout
    |> :ets.lookup(:checkout)
    |> Enum.each(fn {:checkout, from} ->
      GenServer.reply(from, :ok)
    end)

    :ets.delete_all_objects(checkout)

    {:noreply, %{s | storage_ref: nil, storage_up: true}}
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

  defp wait_for_storage(%State{storage_ref: nil} = s) do
    conn = self()
    ref = make_ref()

    spawn(fn -> wait_for_storage_task(s.tables, conn, ref) end)

    %{s | storage_ref: ref, storage_up: false}
  end

  defp wait_for_storage(%State{storage_ref: ref} = s) do
    Task.shutdown(ref)
    wait_for_storage(%{s | storage_ref: nil})
  end

  defp wait_for_storage_task(tables, conn, ref) do
    :ok = Storage.wait_for_tables(tables, :infinity)
    send(conn, {:storage_up, ref})
  end
end
