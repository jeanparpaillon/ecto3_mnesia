defmodule Mix.Tasks.CheckVersionTest do
  # `mix check_version`, which a release runs before it publishes
  # (docs/releasing.md §3.4): each case says which of mix.exs, the CHANGELOG
  # and the tag differs.
  use ExUnit.Case, async: true

  import Mix.Tasks.CheckVersion, only: [check: 3]

  @changelog """
  # Changelog

  ## [1.0.0] - 2026-12-30

  * A change

  ## [0.3.0]

  * An older one
  """

  test "mix.exs, the CHANGELOG and the tag agree" do
    assert {:ok, message} = check("1.0.0", @changelog, "v1.0.0")
    assert message == "1.0.0: mix.exs, the top entry of CHANGELOG.md and the tag v1.0.0 agree"
  end

  test "without a tag, mix.exs and the CHANGELOG agree" do
    assert {:ok, "1.0.0: mix.exs and the top entry of CHANGELOG.md agree"} =
             check("1.0.0", @changelog, nil)
  end

  test "a candidate is a version" do
    changelog = String.replace(@changelog, "[1.0.0]", "[1.0.0-rc.1]")
    assert {:ok, _} = check("1.0.0-rc.1", changelog, "v1.0.0-rc.1")
  end

  test "mix.exs that differs is named" do
    assert check("0.2.2", @changelog, "v1.0.0") ==
             {:error,
              "mix.exs says 0.2.2, where the top entry of CHANGELOG.md and the tag v1.0.0 say 1.0.0"}
  end

  test "a CHANGELOG that differs is named" do
    changelog = String.replace(@changelog, "[1.0.0]", "[1.0.1]")

    assert check("1.0.0", changelog, "v1.0.0") ==
             {:error,
              "the top entry of CHANGELOG.md says 1.0.1, where mix.exs and the tag v1.0.0 say 1.0.0"}
  end

  test "a tag that differs is named" do
    assert check("1.0.0", @changelog, "v1.0.1") ==
             {:error,
              "the tag v1.0.1 says 1.0.1, where mix.exs and the top entry of CHANGELOG.md say 1.0.0"}
  end

  test "without a tag, both are given when they differ" do
    assert check("0.2.2", @changelog, nil) ==
             {:error, "mix.exs says 0.2.2, the top entry of CHANGELOG.md says 1.0.0"}
  end

  test "[tbd] is not a version" do
    changelog = String.replace(@changelog, "[1.0.0] - 2026-12-30", "[tbd]")

    assert check("1.0.0", changelog, "v1.0.0") ==
             {:error,
              "the top entry of CHANGELOG.md is [tbd], which is not a version: " <>
                "give it the title of the version, [1.0.0]"}
  end

  test "a tag without its v is refused" do
    assert check("1.0.0", @changelog, "1.0.0") == {:error, "a tag is v<version>, not 1.0.0"}
  end

  test "a CHANGELOG without an entry is refused" do
    assert check("1.0.0", "# Changelog\n", nil) ==
             {:error, "CHANGELOG.md has no entry `## [<version>]`"}
  end
end
