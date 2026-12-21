defmodule Ecto.Adapters.Mnesia.Config do
  @moduledoc false
  require Logger

  @default %{timeout: 15_000, durable_writes: false}

  def new(config) when is_map(config) do
    @default
    |> Map.merge(config)
    |> set_path()
    |> set_nodes()
    |> check_durable_writes!()
  end

  def new(options) when is_list(options) do
    new(Map.new(options))
  end

  def ensure_mnesia_config(config) do
    mnesia_dir = to_string(:mnesia.system_info(:directory))

    # Mnesia gives its directory absolute; the configuration may be relative.
    # Compared as written, they always differed, and every start of the
    # repository restarted Mnesia, under whatever else used it.
    if Path.expand(config.path) != Path.expand(mnesia_dir) do
      Logger.info("Set mnesia storage directory")
      Application.stop(:mnesia)
      Application.put_env(:mnesia, :dir, ~c"#{config.path}", persistent: true)
      {:ok, _} = Application.ensure_all_started(:mnesia)
    end

    config
  end

  ###
  ### Priv
  ###
  defp set_path(%{path: _path} = config), do: config

  defp set_path(%{} = config) do
    default_dir =
      case config do
        %{otp_app: otp_app} -> Application.app_dir(otp_app, "priv/mnesia")
        _ -> ~c"./priv/mnesia"
      end

    Map.merge(config, %{path: to_string(Application.get_env(:mnesia, :dir, default_dir))})
  end

  defp set_nodes(%{nodes: nodes} = config) when is_list(nodes),
    do: config

  defp set_nodes(config), do: Map.put(config, :nodes, [node()])

  # Read at each write: a value that is not a boolean would make every
  # write fail, or none durable, far from the configuration that set it.
  defp check_durable_writes!(%{durable_writes: durable} = config) when is_boolean(durable),
    do: config

  defp check_durable_writes!(%{durable_writes: durable}) do
    raise ArgumentError,
          "the repository option :durable_writes is true or false, got: #{inspect(durable)}"
  end
end
