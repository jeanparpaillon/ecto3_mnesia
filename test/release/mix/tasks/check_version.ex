defmodule Mix.Tasks.CheckVersion do
  @shortdoc "Checks that mix.exs, the CHANGELOG and a tag name the same version"
  @moduledoc """
  Checks that `@version` of `mix.exs`, the title of the top entry of
  `CHANGELOG.md` and, when one is given, a tag less its `v` are the same
  version, before a tag publishes it (`docs/releasing.md` §3.4).

      mix check_version [TAG]

  It fails naming the one that differs, and on a top entry whose title is
  not a version, `[tbd]`: a tag is never pushed on an entry without its
  version.
  """

  use Mix.Task

  @changelog Path.expand("../../../../CHANGELOG.md", __DIR__)

  @impl Mix.Task
  def run(args) do
    tag =
      case args do
        [] -> nil
        [tag] -> tag
        _ -> Mix.raise("usage: mix check_version [TAG]")
      end

    case check(Mix.Project.config()[:version], File.read!(@changelog), tag) do
      {:ok, message} -> Mix.shell().info(message)
      {:error, message} -> Mix.raise(message)
    end
  end

  @doc """
  Compares `version`, that of `mix.exs`, with the top entry of `changelog`,
  the text of `CHANGELOG.md`, and with `tag` unless it is `nil`.
  """
  @spec check(String.t(), String.t(), String.t() | nil) ::
          {:ok, String.t()} | {:error, String.t()}
  def check(version, changelog, tag) do
    with {:ok, entry} <- top_entry(changelog, version),
         {:ok, tagged} <- untag(tag) do
      [{"mix.exs", version}, {"the top entry of CHANGELOG.md", entry}]
      |> Kernel.++(if tag, do: [{"the tag #{tag}", tagged}], else: [])
      |> compare()
    end
  end

  # The first title of an entry, `## [1.0.0]` or `## [1.0.0] - <date>`, as
  # Keep a Changelog writes it.
  defp top_entry(changelog, version) do
    case Regex.run(~r/^## \[([^\]]*)\]/m, changelog) do
      nil ->
        {:error, "CHANGELOG.md has no entry `## [<version>]`"}

      [_, title] ->
        case Version.parse(title) do
          {:ok, _} ->
            {:ok, title}

          :error ->
            {:error,
             "the top entry of CHANGELOG.md is [#{title}], which is not a version: " <>
               "give it the title of the version, [#{version}]"}
        end
    end
  end

  defp untag(nil), do: {:ok, nil}
  defp untag("v" <> version), do: {:ok, version}
  defp untag(tag), do: {:error, "a tag is v<version>, not #{tag}"}

  defp compare([{_, version} | _] = named) do
    case Enum.group_by(named, &elem(&1, 1), &elem(&1, 0)) do
      groups when map_size(groups) == 1 ->
        {:ok, "#{version}: #{names(Enum.map(named, &elem(&1, 0)))} agree"}

      groups ->
        {:error, differ(Enum.sort_by(groups, fn {_, names} -> length(names) end), named)}
    end
  end

  # One against the others, when the others agree; else what each says.
  defp differ([{odd, [name]}, {agreed, [_, _ | _] = others}], _named),
    do: "#{name} says #{odd}, where #{names(others)} say #{agreed}"

  defp differ(_groups, named),
    do: Enum.map_join(named, ", ", fn {name, version} -> "#{name} says #{version}" end)

  defp names(names) do
    {init, [last]} = Enum.split(names, -1)
    Enum.join(init, ", ") <> " and " <> last
  end
end
