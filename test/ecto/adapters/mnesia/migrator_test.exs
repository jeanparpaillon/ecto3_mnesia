defmodule Ecto.Adapters.Mnesia.EctoMigratorTest do
  @moduledoc """
  `mix ecto.migrate` and `mix ecto.rollback`, through `Ecto.Migrator.run/4`:
  what ecto_sql sends is what is tested, not a call of `execute_ddl/3`.
  """
  use Ecto.Adapters.Mnesia.RepoCase, async: false

  import Ecto.Query, only: [from: 2]

  @table :schema_migrations
  @test_process :ecto_migrator_test

  defmodule Empty do
    use Ecto.Migration

    def change, do: :ok
  end

  # Waits inside the migration, so inside the lock, until the test says go.
  defmodule Blocking do
    use Ecto.Migration

    def up do
      send(:ecto_migrator_test, {:up, self()})

      receive do
        :go -> :ok
      end
    end

    def down, do: :ok
  end

  setup do
    _ = :mnesia.delete_table(@table)
    on_exit(fn -> :mnesia.delete_table(@table) end)
  end

  test "an empty migration is recorded, then removed by a rollback" do
    assert migrate([{1, Empty}], :up) == [1]

    # Made by the Migrator, as ecto_sql asks: on disc, keyed by version.
    assert :mnesia.table_info(@table, :attributes) == [:version, :inserted_at]
    assert :mnesia.table_info(@table, :disc_copies) == [node()]
    assert :mnesia.table_info(@table, :type) == :ordered_set
    assert versions() == [1]

    assert migrate([{1, Empty}], :down) == [1]
    assert versions() == []
  end

  test "schema_migrations is kept from one run to the next" do
    assert migrate([{1, Empty}], :up) == [1]
    assert migrate([{1, Empty}, {2, Empty}], :up) == [2]
    assert versions() == [1, 2]
  end

  test "a second migrator waits for the lock, then finds the version recorded" do
    Process.register(self(), @test_process)
    test = self()

    first = spawn_link(fn -> send(test, {:done, self(), migrate([{3, Blocking}], :up)}) end)
    assert_receive {:up, runner}, 5_000

    second = spawn_link(fn -> send(test, {:done, self(), migrate([{3, Blocking}], :up)}) end)
    wait_for_lock(second)

    send(runner, :go)

    assert_receive {:done, ^first, [3]}, 5_000
    assert_receive {:done, ^second, []}, 5_000
    # The migration ran once: the second migrator read the version first.
    refute_received {:up, _}
    assert versions() == [3]
  end

  test "an unsupported command raises" do
    defmodule Create do
      use Ecto.Migration

      def change, do: create(table(:ecto_migrator_test_posts))
    end

    assert_raise ArgumentError, ~r/is not supported/, fn -> migrate([{4, Create}], :up) end
    assert versions() == []
  end

  defp migrate(migrations, direction),
    do: Ecto.Migrator.run(Repo, migrations, direction, all: true, log: false)

  defp versions, do: Repo.all(from(m in "schema_migrations", select: m.version))

  # A positive condition, not a delay: the process is in :global.trans/4,
  # trying to take the lock that the first holds. A migrator that does not
  # wait runs the migration instead.
  defp wait_for_lock(pid) do
    {:current_stacktrace, stacktrace} = Process.info(pid, :current_stacktrace)

    if Enum.any?(stacktrace, &match?({:global, :trans, _, _}, &1)) do
      :ok
    else
      receive do
        {:up, _runner} ->
          flunk("the second migrator ran the migration while the first held the lock")
      after
        10 -> wait_for_lock(pid)
      end
    end
  end
end
