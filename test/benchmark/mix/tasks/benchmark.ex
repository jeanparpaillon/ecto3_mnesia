defmodule Mix.Tasks.Benchmark do
  @shortdoc "Measures each kind of query through Ecto against plain Mnesia"
  @moduledoc """
  Measures each kind of query of the target table of `docs/performance.md`
  §4 through Ecto and by hand, and prints the factor of each: Ecto's
  average over the reference's.

      mix benchmark [KIND...] [--rows N] [--batch N] [--time S] [--warmup S]
                    [--memory-time S] [--load TAG_OR_PATH]... [--no-save]

  Every kind runs without a `KIND`. One sample is `--batch` queries (100) on
  a table of `--rows` rows (1000); the times printed per query divide by it.

  Each run is saved in `benchmarks/runs/<tag>.benchee`, its tag the commit
  (`git describe --always --dirty`). `--load` adds a saved run, by its tag or
  its path, to the comparison and to the factors. The HTML report is written
  to `benchmarks/html/`, and not opened.
  """

  use Mix.Task

  alias Ecto.Adapters.Mnesia.Benchmark

  @base_dir Path.expand("../../../../benchmarks", __DIR__)
  @runs_dir Path.join(@base_dir, "runs")

  @switches [
    rows: :integer,
    batch: :integer,
    time: :float,
    warmup: :float,
    memory_time: :float,
    load: :keep,
    save: :boolean
  ]

  @impl Mix.Task
  def run(args) do
    {options, names} = OptionParser.parse!(args, strict: @switches)

    kinds = Benchmark.fetch_kinds!(names)
    rows = Keyword.get(options, :rows, Benchmark.default_rows())
    batch_size = Keyword.get(options, :batch, Benchmark.default_batch())
    batch = Benchmark.batch(rows, batch_size)

    Mix.shell().info("Setting up a table of #{rows} rows")
    Benchmark.setup!(@base_dir, rows)

    try do
      suite = run_paired(jobs(kinds, batch), benchee_options(options))
      print_factors(suite, kinds, batch_size)
    after
      Benchmark.cleanup()
    end
  end

  # "ecto.<kind>" beside "<reference>.<kind>", the names Benchee keeps in a
  # saved run, and which print_factors/3 pairs.
  defp jobs(kinds, batch) do
    Enum.flat_map(kinds, fn kind ->
      [
        {"ecto.#{kind.name}", Benchmark.job(kind, kind.ecto, batch)},
        {"#{kind.reference}.#{kind.name}", Benchmark.job(kind, kind.mnesia, batch)}
      ]
    end)
  end

  # Benchee.run/2, with the jobs run in the order given: a kind through Ecto
  # then its reference. From a map, every job through Ecto ran first and the
  # references after them, minutes later and in another state of the VM: a
  # query of 10 rows read ×1.8 alone and up to ×2.5 among the others.
  defp run_paired(jobs, options) do
    suite = options |> Benchee.init() |> Benchee.system()

    jobs
    |> Enum.reduce(suite, fn {name, job}, suite -> Benchee.benchmark(suite, name, job) end)
    |> Benchee.collect()
    |> Benchee.statistics()
    |> Benchee.load()
    |> Benchee.relative_statistics()
    |> Benchee.Formatter.output()
  end

  defp benchee_options(options) do
    loads =
      options
      |> Keyword.get_values(:load)
      |> Enum.map(fn load ->
        if File.exists?(load), do: load, else: Path.join(@runs_dir, "#{load}.benchee")
      end)

    save =
      if Keyword.get(options, :save, true) do
        tag = tag()
        Mix.shell().info("This run is saved as #{tag}")
        [path: Path.join(@runs_dir, "#{tag}.benchee"), tag: tag]
      else
        false
      end

    [
      time: Keyword.get(options, :time, 3),
      warmup: Keyword.get(options, :warmup, 1),
      memory_time: Keyword.get(options, :memory_time, 0),
      save: save,
      load: if(loads == [], do: false, else: loads),
      formatters: [
        {Benchee.Formatters.HTML,
         file: Path.join([@base_dir, "html", "index.html"]), auto_open: false},
        Benchee.Formatters.Console
      ]
    ]
  end

  defp tag do
    case System.cmd("git", ["describe", "--always", "--dirty"], stderr_to_stdout: true) do
      {tag, 0} -> String.trim(tag)
      _ -> "run-#{System.os_time(:second)}"
    end
  end

  # After Benchee's own output: per kind, the time of one query on each side
  # and Ecto's factor, then the factor of each run loaded.
  defp print_factors(suite, kinds, batch_size) do
    averages =
      Map.new(suite.scenarios, fn scenario ->
        {{scenario.tag, scenario.job_name}, scenario.run_time_data.statistics.average}
      end)

    loaded = suite.scenarios |> Enum.map(& &1.tag) |> Enum.reject(&is_nil/1) |> Enum.uniq()

    header = ["kind", "reference", "µs", "ecto µs", "factor" | Enum.map(loaded, &"factor #{&1}")]

    lines =
      Enum.map(kinds, fn kind ->
        reference = averages[{nil, "#{kind.reference}.#{kind.name}"}]
        ecto = averages[{nil, "ecto.#{kind.name}"}]

        [
          kind.name,
          kind.reference,
          per_query(reference, batch_size),
          per_query(ecto, batch_size),
          factor(averages, nil, kind)
          | Enum.map(loaded, &factor(averages, &1, kind))
        ]
      end)

    Mix.shell().info([
      "\nFactor of Ecto over the reference, per kind\n\n",
      Benchmark.table([header | lines])
    ])
  end

  defp per_query(nil, _batch_size), do: "-"

  defp per_query(average, batch_size),
    do: :erlang.float_to_binary(average / batch_size / 1000, decimals: 1)

  defp factor(averages, tag, kind) do
    with reference when is_number(reference) <- averages[{tag, "#{kind.reference}.#{kind.name}"}],
         ecto when is_number(ecto) <- averages[{tag, "ecto.#{kind.name}"}] do
      "×" <> :erlang.float_to_binary(ecto / reference, decimals: 1)
    else
      _ -> "-"
    end
  end
end
