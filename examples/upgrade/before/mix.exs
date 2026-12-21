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

  # The application as it was on 0.3: Ecto 3.10 at most, and no ecto_sql.
  # `mix deps.get` reports advisories against this Ecto and its decimal,
  # which 1.0 leaves behind; this side only writes the records that ../after
  # reads.
  defp deps do
    [
      {:ecto3_mnesia, "0.3.0"},
      {:ecto, "~> 3.10.0"}
    ]
  end
end
