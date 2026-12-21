defmodule Ecto.Adapters.Mnesia.WritePathTest do
  @moduledoc """
  `Repo.update/2` and `Repo.delete/2` read their record by key, and every
  query on one table is a match specification: none of them transforms or
  interprets QLC when it runs (docs/performance.md §3, "Writes").
  """
  use Ecto.Adapters.Mnesia.RepoCase, async: false

  import Ecto.Query, only: [from: 2]

  @table :write_path_rows

  defmodule Row do
    use Ecto.Schema

    schema "write_path_rows" do
      field(:indexed, :integer)
      field(:name, :string)
      field(:version, :integer, default: 1)
    end

    def changeset(row, name) do
      row
      |> Ecto.Changeset.change(name: name)
      |> Ecto.Changeset.optimistic_lock(:version)
    end
  end

  setup do
    {:atomic, :ok} =
      :mnesia.create_table(@table,
        attributes: [:id, :indexed, :name, :version],
        index: [:indexed],
        type: :ordered_set
      )

    on_exit(fn -> :mnesia.delete_table(@table) end)

    for i <- 1..12, do: :ok = :mnesia.dirty_write({@table, i, rem(i, 3), "row #{i}", 1})

    :ok
  end

  describe "an optimistic lock is a filter beside the key" do
    test "an update of the version read succeeds, of an older one is stale" do
      row = Repo.get!(Row, 1)

      assert {:ok, %Row{version: 2}} = row |> Row.changeset("first") |> Repo.update()
      assert %Row{name: "first", version: 2} = Repo.get!(Row, 1)

      assert_raise Ecto.StaleEntryError, fn -> row |> Row.changeset("second") |> Repo.update() end
      assert %Row{name: "first", version: 2} = Repo.get!(Row, 1)
    end

    test "a delete of the version read succeeds, of an older one is stale" do
      row = Repo.get!(Row, 2)
      {:ok, _} = row |> Row.changeset("changed") |> Repo.update()

      assert_raise Ecto.StaleEntryError, fn ->
        row
        |> Ecto.Changeset.change()
        |> Ecto.Changeset.optimistic_lock(:version)
        |> Repo.delete()
      end

      assert %Row{} = Repo.get(Row, 2)

      assert {:ok, _} = Row |> Repo.get!(2) |> Repo.delete()
      assert Repo.get(Row, 2) == nil
    end

    test "a record deleted meanwhile is stale, and not written back" do
      row = Repo.get!(Row, 3)
      :ok = :mnesia.dirty_delete(@table, 3)

      assert_raise Ecto.StaleEntryError, fn -> row |> Row.changeset("x") |> Repo.update() end
      assert_raise Ecto.StaleEntryError, fn -> Repo.delete(row) end
      assert Repo.get(Row, 3) == nil
    end
  end

  describe "nothing is transformed or interpreted at execution" do
    test "Repo.update and Repo.delete" do
      row = Repo.get!(Row, 4)

      assert qlc_calls(fn -> {:ok, _} = row |> Row.changeset("x") |> Repo.update() end) == []
      assert qlc_calls(fn -> {:ok, _} = Row |> Repo.get!(4) |> Repo.delete() end) == []
    end

    test "update_all and delete_all on an indexed field" do
      assert qlc_calls(fn ->
               {4, _} = Repo.update_all(from(r in Row, where: r.indexed == ^1), set: [name: "y"])
             end) == []

      assert qlc_calls(fn -> {4, _} = Repo.delete_all(from(r in Row, where: r.indexed == ^2)) end) ==
               []
    end
  end

  # The calls of the test process to the QLC parse transform and to erl_eval
  # while `fun` runs: Mnesia runs a transaction in its caller. A process does
  # not receive its own trace messages, so another collects them; every one
  # is delivered before it answers.
  defp qlc_calls(fun) do
    modules = [:qlc_pt, :erl_eval]
    Enum.each(modules, &Code.ensure_loaded!/1)
    collector = spawn_link(fn -> collect([]) end)
    Enum.each(modules, &:erlang.trace_pattern({&1, :_, :_}, true, [:local]))
    :erlang.trace(self(), true, [:call, {:tracer, collector}])

    try do
      fun.()
    after
      :erlang.trace(self(), false, [:call])
      Enum.each(modules, &:erlang.trace_pattern({&1, :_, :_}, false, [:local]))
    end

    ref = :erlang.trace_delivered(self())

    receive do
      {:trace_delivered, _pid, ^ref} -> :ok
    end

    send(collector, {:calls, self()})

    receive do
      {:calls, calls} -> calls
    end
  end

  defp collect(calls) do
    receive do
      {:trace, _pid, :call, {module, function, args}} ->
        collect([{module, function, length(args)} | calls])

      {:calls, from} ->
        send(from, {:calls, Enum.reverse(calls)})
    end
  end
end
