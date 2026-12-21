defmodule Blog.MixProject do
  use Mix.Project

  def project do
    [
      app: :blog,
      version: "0.1.0",
      elixir: "~> 1.15",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      aliases: aliases()
    ]
  end

  def application do
    [extra_applications: [:logger], mod: {Blog.Application, []}]
  end

  # The adapter of this repository, by default. CI sets ADAPTER_PATH to the
  # package that `mix hex.build --unpack` makes of it, so that the example
  # runs on what Hex would serve. An application of your own depends on Hex:
  # {:ecto3_mnesia, "~> 1.0"}.
  defp deps do
    [
      {:ecto3_mnesia, path: System.get_env("ADAPTER_PATH", "../..")},
      {:ecto, "~> 3.15"},
      # Migrations: an application that runs them depends on ecto_sql.
      {:ecto_sql, "~> 3.15"}
    ]
  end

  # The tests run on the directory of :test, created and migrated first.
  defp aliases do
    [test: ["ecto.create --quiet", "ecto.migrate --quiet", "test"]]
  end
end
