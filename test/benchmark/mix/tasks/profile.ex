defmodule Mix.Tasks.Profile do
  @shortdoc "Profiles one kind of query, and prints the time per module"
  @moduledoc """
  Profiles one kind of query of `mix benchmark` and prints the time spent in
  each module, as in `docs/performance.md` §3.

      mix profile KIND [--rows N] [--batch N] [--reference]

  It profiles `--batch` queries (100) on a table of `--rows` rows (1000),
  through Ecto, or by hand with `--reference`. The query runs once before,
  unprofiled, so that Ecto has prepared and cached it as an application's
  would have.

  `tprof` measures where OTP has it (27 and later), `eprof` before. Both
  multiply the times several fold: compare modules within one profile, and
  take factors from `mix benchmark` only.
  """

  use Mix.Task

  alias Ecto.Adapters.Mnesia.Benchmark

  # :tprof is OTP 27's: the lowest OTP supported compiles this file too.
  @compile {:no_warn_undefined, :tprof}

  @base_dir Path.expand("../../../../profile", __DIR__)

  @switches [rows: :integer, batch: :integer, reference: :boolean]

  @impl Mix.Task
  def run(args) do
    {options, names} = OptionParser.parse!(args, strict: @switches)

    kind =
      case names do
        [name] ->
          [kind] = Benchmark.fetch_kinds!([name])
          kind

        _ ->
          Mix.raise(
            "usage: mix profile KIND [--rows N] [--batch N] [--reference]; KIND one of: " <>
              Enum.map_join(Benchmark.kinds(), ", ", & &1.name)
          )
      end

    rows = Keyword.get(options, :rows, Benchmark.default_rows())
    batch_size = Keyword.get(options, :batch, Benchmark.default_batch())
    batch = Benchmark.batch(rows, batch_size)

    {side, fun} =
      if Keyword.get(options, :reference, false),
        do: {kind.reference, kind.mnesia},
        else: {"ecto", kind.ecto}

    Mix.shell().info("Setting up a table of #{rows} rows")
    Benchmark.setup!(@base_dir, rows)

    try do
      {run, hooks} = Benchmark.job(kind, fun, batch)
      after_each = Keyword.get(hooks, :after_each, & &1)

      after_each.(run.())
      {profiler, calls} = profile(run)
      after_each.(:ok)

      Mix.shell().info([
        "\n#{side}.#{kind.name}, #{batch_size} queries, profiled with #{profiler}\n\n",
        by_module(calls, batch_size)
      ])
    after
      Benchmark.cleanup()
      File.rm_rf!(@base_dir)
    end
  end

  # Mnesia's transaction manager and lock manager work for every query: they
  # are profiled with the caller and what it spawns.
  defp rootset, do: [:mnesia_tm, :mnesia_locker]

  # A list of {module, calls, microseconds}, one per function.
  defp profile(fun) do
    if Code.ensure_loaded?(:tprof), do: {:tprof, tprof(fun)}, else: {:eprof, eprof(fun)}
  end

  defp tprof(fun) do
    {_result, {:call_time, data}} =
      :tprof.profile(fun, %{type: :call_time, report: :return, rootset: rootset()})

    for {module, _function, _arity, processes} <- data,
        {_pid, calls, time} <- processes,
        do: {module, calls, time}
  end

  # eprof:dump_data/0 is not documented, and has the same shape from OTP 25
  # to 29: #bpd{n, us, p, mfa}, mfa a list of {MFA, {Calls, Microseconds}}.
  defp eprof(fun) do
    {:ok, _} = :eprof.start()

    try do
      {:ok, _} = :eprof.profile(Enum.map(rootset(), &Process.whereis/1), fun)
      {:bpd, _calls, _time, _processes, mfas} = :eprof.dump_data()
      for {{module, _function, _arity}, {calls, time}} <- mfas, do: {module, calls, time}
    after
      :eprof.stop()
    end
  end

  defp by_module(calls, batch_size) do
    modules =
      calls
      |> Enum.group_by(&elem(&1, 0), &Tuple.delete_at(&1, 0))
      |> Enum.map(fn {module, list} ->
        {inspect(module), list |> Enum.map(&elem(&1, 0)) |> Enum.sum(),
         list |> Enum.map(&elem(&1, 1)) |> Enum.sum()}
      end)
      |> Enum.sort_by(&elem(&1, 2), :desc)

    total = modules |> Enum.map(&elem(&1, 2)) |> Enum.sum() |> max(1)

    lines =
      Enum.map(modules ++ [{"total", nil, total}], fn {module, calls, time} ->
        [
          module,
          if(calls, do: Integer.to_string(calls), else: ""),
          Integer.to_string(time),
          :erlang.float_to_binary(time * 100 / total, decimals: 1),
          :erlang.float_to_binary(time / batch_size, decimals: 2)
        ]
      end)

    Benchmark.table([["module", "calls", "µs", "%", "µs per query"] | lines])
  end
end
