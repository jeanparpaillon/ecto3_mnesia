defmodule Upgrade.Application do
  @moduledoc false
  use Application

  @impl Application
  def start(_type, _args) do
    Supervisor.start_link([Upgrade.Repo], strategy: :one_for_one, name: Upgrade.Supervisor)
  end
end
