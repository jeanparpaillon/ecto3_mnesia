defmodule Upgrade.MixProject do
  use Mix.Project

  def project do
    [
      app: :upgrade,
      version: "0.1.0",
      elixir: "~> 1.15",
      start_permanent: Mix.env() == :prod,
      deps: deps()
    ]
  end

  def application do
    [extra_applications: [:logger], mod: {Upgrade.Application, []}]
  end

  # The application of ../before on 1.0. The adapter of this repository, by
  # default; CI sets ADAPTER_PATH to the package of it that Hex would serve.
  # An application depends on Hex: {:ecto3_mnesia, "~> 1.0"}.
  defp deps do
    [
      {:ecto3_mnesia, path: System.get_env("ADAPTER_PATH", "../../..")},
      {:ecto, "~> 3.15"},
      {:ecto_sql, "~> 3.15"}
    ]
  end
end
