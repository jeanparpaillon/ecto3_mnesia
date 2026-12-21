defmodule EctoMnesia.MixProject do
  use Mix.Project

  # The version published, written here rather than taken from git: a
  # package is built without its repository (docs/releasing.md §3.1).
  @version "1.0.0-rc.1"
  @source_url "https://github.com/jeanparpaillon/ecto3_mnesia"

  def project do
    [
      name: "Ecto3 Mnesia",
      app: :ecto3_mnesia,
      version: @version,
      elixir: "~> 1.15",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      dialyzer: dialyzer(),
      source_url: @source_url,
      description: description(),
      package: package(),
      docs: docs(),
      elixirc_paths: elixirc_paths(Mix.env()),
      erlc_paths: erlc_paths(Mix.env()),
      consolidate_protocols: Mix.env() != :test
    ]
  end

  def cli do
    [
      default_env: :dev,
      preferred_envs: [benchmark: :test, profile: :test]
    ]
  end

  def application do
    [
      extra_applications: [:logger, :mnesia] ++ dev_applications(Mix.env())
    ]
  end

  # `mix profile` (test/benchmark) calls :tprof, or :eprof before OTP 27,
  # both in :tools. Only in the environments that compile test/benchmark: a
  # dependent application builds this one in :prod and must not need :tools.
  defp dev_applications(env) when env in [:dev, :test], do: [:tools]
  defp dev_applications(_), do: []

  # test/benchmark holds `mix benchmark` and `mix profile`, test/release
  # `mix check_version`: they run in this repository and never ship with the
  # package.
  defp elixirc_paths(:test), do: ["lib", "test/support", "test/benchmark", "test/release"]
  defp elixirc_paths(:dev), do: ["lib", "test/benchmark", "test/release"]
  defp elixirc_paths(_), do: ["lib"]

  # The QLC reference of the benchmark's join: with the benchmark, never in
  # the package.
  defp erlc_paths(env) when env in [:dev, :test], do: ["test/benchmark"]
  defp erlc_paths(_), do: []

  # "~> 3.11" is the requirement published. Only CI's lowest job sets
  # ECTO_REQUIREMENT ("~> 3.11.0"), to resolve the lowest Ecto supported while
  # mix.lock holds the newest; see .github/workflows/ci.yml. ecto_sql follows
  # it: its minor versions are Ecto's, and ecto_sql 3.15 requires Ecto 3.15.
  defp ecto_requirement, do: System.get_env("ECTO_REQUIREMENT", "~> 3.11")

  defp deps do
    [
      {:ecto, ecto_requirement()},
      # Migrations: an application that runs them depends on ecto_sql itself.
      {:ecto_sql, ecto_requirement(), optional: true},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:ex_doc, "~> 0.40", only: [:dev], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev], runtime: false},
      # Benchmarks
      {:benchee, "~> 1.0", only: [:dev, :test], runtime: false},
      {:benchee_html, "~> 1.0", only: [:dev, :test], runtime: false},
      {:benchee_json, "~> 1.0", only: [:dev, :test], runtime: false}
    ]
  end

  defp package do
    %{
      name: "ecto3_mnesia",
      licenses: ["MIT"],
      # Hex's defaults, and the rules that `mix usage_rules.sync` copies
      # into a project's agent instructions, from the root of the package.
      files: ~w(lib mix.exs README.md LICENSE.md CHANGELOG.md usage-rules.md),
      links: %{"GitHub" => @source_url}
    }
  end

  defp description do
    "An Ecto adapter for Mnesia, the distributed database of Erlang/OTP: " <>
      "schemas, queries, preloads and transactions on its tables, and the " <>
      "migrations of ecto_sql."
  end

  defp docs do
    [
      main: "readme",
      # HexDocs links each page to the source of the tag it was published
      # from.
      source_ref: "v#{@version}",
      # In :dev, where the docs are built, test/benchmark and test/release
      # are compiled for the tasks of this repository: their modules never
      # ship, and get no page.
      filter_modules: fn _module, metadata ->
        path = to_string(metadata[:source_path])
        not String.contains?(path, ["/test/benchmark/", "/test/release/"])
      end,
      extras: [
        "README.md",
        "guides/getting-started.md",
        "guides/migrations.md",
        "guides/mnesia.md",
        "guides/upgrading.md",
        "guides/migrate_to_03.md"
      ],
      # The guides of docs/documentation.md §3, then the upgrades.
      groups_for_extras: [
        Guides: ["guides/getting-started.md", "guides/migrations.md", "guides/mnesia.md"],
        Upgrading: ["guides/upgrading.md", "guides/migrate_to_03.md"]
      ]
    ]
  end

  defp dialyzer do
    [
      # :benchee is runtime: false, so not in the PLT by itself; `mix benchmark`
      # (test/benchmark) calls it.
      plt_add_apps: [:mnesia, :mix, :benchee],
      plt_core_path: "priv/plts",
      plt_file: {:no_warn, "priv/plts/dialyzer.plt"},
      ignore_warnings: ".dialyzer_ignore.exs"
    ]
  end
end
