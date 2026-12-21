defmodule Ecto.Adapters.Mnesia.DocsTest do
  # The pages a user reads say what the code does (docs/documentation.md §3).
  # Their Elixir is quoted from the examples, which CI runs: examples/blog
  # compiles, migrates, tests and rolls back, and examples/upgrade moves from
  # 0.3 to 1.0. A block that is not there has not run. Their links
  # to this repository on GitHub name files that exist. ExDoc checks the
  # relative links (`mix docs --warnings-as-errors`), not these.
  use ExUnit.Case, async: true

  @root Path.expand("..", __DIR__)
  @blog Path.join(@root, "examples/blog")
  # The application on 0.3, then on 1.0.
  @upgrade Path.join(@root, "examples/upgrade/{before,after}")

  # A block that cannot be in the example says why on the line before it.
  @exempt ~r/^<!-- not in the examples: (?<reason>.*\S.*) -->$/
  @github ~r{https://github\.com/jeanparpaillon/ecto3_mnesia/(?:blob|tree)/master/(?<path>[^\s)#"'>`]+)}

  test "every Elixir block of a page is quoted from the examples" do
    sources = example_sources()

    failures =
      for page <- pages(),
          {line, block} <- elixir_blocks(page),
          failure = not_quoted(block, sources),
          do: "#{relative(page)}:#{line}: #{failure}"

    assert failures == [], Enum.join(failures, "\n")
  end

  test "every link to this repository on GitHub names a file that exists" do
    files = pages() ++ Path.wildcard(Path.join(@root, "lib/**/*.ex"))

    failures =
      for file <- files,
          {text, n} <- file |> File.read!() |> String.split("\n") |> Enum.with_index(1),
          [_, path] <- Regex.scan(@github, text),
          not File.exists?(Path.join(@root, path)),
          do: "#{relative(file)}:#{n}: #{path} does not exist"

    assert failures == [], Enum.join(failures, "\n")
  end

  test "an exempt block gives its reason" do
    failures =
      for page <- pages(),
          {text, n} <- page |> File.read!() |> String.split("\n") |> Enum.with_index(1),
          String.starts_with?(String.trim(text), "<!-- not in the examples"),
          not Regex.match?(@exempt, String.trim(text)),
          do: "#{relative(page)}:#{n}: write the reason after the colon"

    assert failures == [], Enum.join(failures, "\n")
  end

  # mix usage_rules.sync copies the whole file into the instructions of a
  # project, which an agent reads at each start: a summary of the guides,
  # never a copy of them (docs/documentation.md §3).
  @usage_rules_lines 110

  test "the rules for a coding agent stay short" do
    lines =
      Path.join(@root, "usage-rules.md")
      |> File.read!()
      |> String.trim_trailing()
      |> String.split("\n")

    assert length(lines) <= @usage_rules_lines,
           "usage-rules.md has #{length(lines)} lines, at most #{@usage_rules_lines}: link the guides"
  end

  # The pages on HexDocs, and the rules for a coding agent.
  defp pages do
    [Path.join(@root, "README.md"), Path.join(@root, "usage-rules.md")]
    |> Kernel.++(Path.wildcard(Path.join(@root, "guides/*.md")))
  end

  defp example_sources do
    for example <- [@blog, @upgrade],
        file <-
          Path.wildcard(Path.join(example, "mix.exs")) ++
            Path.wildcard(Path.join(example, "{config,lib,priv,scripts,test}/**/*.{ex,exs}")),
        do: {relative(file), normalize(File.read!(file))}
  end

  # The ```elixir blocks of a page, each with the line of its fence, but those
  # whose fence follows an exemption.
  defp elixir_blocks(page) do
    page
    |> File.read!()
    |> String.split("\n")
    |> Enum.with_index(1)
    |> Enum.reduce({nil, [], nil, []}, fn {text, n}, state ->
      block_line(String.trim(text), text, n, state)
    end)
    |> elem(1)
    |> Enum.reverse()
  end

  # {line of the open fence or nil, blocks, the line before it, its lines}
  defp block_line("```elixir", _text, n, {nil, acc, previous, _}), do: {n, acc, previous, []}

  defp block_line("```" <> _, _text, _n, {start, acc, previous, lines}) when start != nil do
    acc =
      if Regex.match?(@exempt, String.trim(previous || "")),
        do: acc,
        else: [{start, Enum.reverse(lines)} | acc]

    {nil, acc, nil, []}
  end

  defp block_line(_trimmed, text, _n, {start, acc, previous, lines}) when start != nil,
    do: {start, acc, previous, [text | lines]}

  defp block_line(trimmed, _text, _n, {nil, acc, _previous, _}), do: {nil, acc, trimmed, []}

  # nil when the lines of the block follow one another in a file of the
  # example, indentation aside; else what was not found, after the longest
  # run of the block that was.
  defp not_quoted([], _sources), do: nil

  defp not_quoted(block, sources) do
    lines = normalize(block)

    {found, file} =
      sources
      |> Enum.map(fn {file, source} -> {longest_prefix(lines, source), file} end)
      |> Enum.max_by(&elem(&1, 0))

    if found == length(lines) do
      nil
    else
      where = if found == 0, do: "in no file", else: "after #{found} lines found in #{file}"
      "#{inspect(Enum.at(lines, found))} is not in the examples, #{where}"
    end
  end

  defp longest_prefix(lines, source) do
    source
    |> Enum.with_index()
    |> Enum.filter(fn {line, _} -> line == hd(lines) end)
    |> Enum.map(fn {_, i} -> common(lines, Enum.drop(source, i)) end)
    |> Enum.max(fn -> 0 end)
  end

  defp common([a | as], [a | bs]), do: 1 + common(as, bs)
  defp common(_, _), do: 0

  defp normalize(text) when is_binary(text), do: text |> String.split("\n") |> normalize()
  defp normalize(lines), do: Enum.map(lines, &String.trim/1)

  defp relative(path), do: Path.relative_to(path, @root)
end
