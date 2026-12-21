defmodule Ecto.Adapters.Mnesia.UnsupportedDDLTest do
  @moduledoc """
  What Mnesia has no use for is passed over as the repository's
  `:unsupported_ddl` says; and a repository started after migrations waits
  for their tables. Each test starts the repository with its own options.
  """
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Ecto.Adapters.Mnesia
  alias Ecto.Adapters.Mnesia.TestRepo, as: Repo

  @table :unsupported_ddl_options
  @loaded :unsupported_ddl_loaded
  @storage %{path: "./mnesia.test"}

  # Every option of docs/migrations.md §5.3 that a migration can give,
  # nulls_distinct excepted: only a unique index takes it, and keeps it.
  defmodule EveryOption do
    use Ecto.Migration

    # concurrently: true wants both, or ecto_sql warns.
    @disable_ddl_transaction true
    @disable_migration_lock true

    def change do
      create table(:unsupported_ddl_options,
               prefix: "p",
               comment: "c",
               engine: :innodb,
               modifiers: "m",
               options: "WITH (fillfactor = 70)"
             ) do
        add(:a, :string,
          default: "x",
          null: false,
          size: 10,
          comment: "c",
          after: :id,
          collation: "C",
          generated: "ALWAYS AS (1) STORED",
          start_value: 1,
          increment: 1,
          fields: "day"
        )

        add(:b, :decimal, precision: 10, scale: 2)

        add(
          :c,
          references(:unsupported_ddl_options,
            on_delete: :delete_all,
            on_update: :update_all,
            validate: false,
            match: :full,
            with: [b: :b],
            prefix: "p"
          )
        )
      end

      create(
        index(:unsupported_ddl_options, [:a],
          concurrently: true,
          using: :btree,
          include: [:b],
          only: true,
          where: "a IS NOT NULL",
          comment: "c",
          options: "o",
          prefix: "p"
        )
      )
    end
  end

  defmodule Loaded do
    use Ecto.Migration

    def change do
      create table(:unsupported_ddl_loaded) do
        add(:value, :string)
      end
    end
  end

  @passed_over [
    # ecto_sql 3.11's %Table{} has no :modifiers: table/2 drops it.
    {"table unsupported_ddl_options",
     Enum.filter(
       [:prefix, :comment, :engine, :modifiers, :options],
       &Map.has_key?(%Ecto.Migration.Table{}, &1)
     )},
    # Its default: "x" is no option passed over: the table property keeps it.
    {"column unsupported_ddl_options.a",
     [
       :null,
       :size,
       :comment,
       :after,
       :collation,
       :generated,
       :start_value,
       :increment,
       :fields
     ]},
    {"column unsupported_ddl_options.b", [:precision, :scale]},
    {"column unsupported_ddl_options.c, references unsupported_ddl_options",
     [:validate, :match, :with, :prefix]},
    {"index unsupported_ddl_options_a_index",
     [:concurrently, :using, :include, :only, :where, :comment, :options, :prefix]}
  ]

  # What 1.0 will act on (#12): warned about whatever :unsupported_ddl says.
  @not_yet [
    "column unsupported_ddl_options.c, references unsupported_ddl_options: " <>
      "on_delete: :delete_all passed over, not supported yet",
    "column unsupported_ddl_options.c, references unsupported_ddl_options: " <>
      "on_update: :update_all passed over, not supported yet"
  ]

  setup_all do
    capture_log(fn ->
      case Mnesia.storage_up(@storage) do
        :ok -> :ok
        {:error, :already_up} -> :ok
      end
    end)

    on_exit(fn -> Mnesia.storage_down(@storage) end)
  end

  setup do
    for table <- [:schema_migrations, @table, @loaded], do: :mnesia.delete_table(table)
    :ok
  end

  test ":warn, the default, logs one warning per option passed over" do
    start_supervised!(Repo)

    log = capture_log(fn -> assert migrate(EveryOption, :info) == [1] end)

    for {subject, options} <- @passed_over, option <- options do
      message = "#{subject}: #{inspect(option)} passed over"
      assert count(log, message) == 1, "#{message} in #{log}"
    end

    expected = @passed_over |> Enum.map(fn {_, options} -> length(options) end) |> Enum.sum()
    assert count(log, "Mnesia has no use for it") == expected
    for message <- @not_yet, do: assert(count(log, message) == 1, "#{message} in #{log}")
    assert @table in :mnesia.system_info(:tables)

    assert {:ecto3_mnesia, %{defaults: %{a: "x"}}} =
             List.keyfind(:mnesia.table_info(@table, :user_properties), :ecto3_mnesia, 0)
  end

  test ":ignore logs none, but what 1.0 will do" do
    start_supervised!({Repo, unsupported_ddl: :ignore})

    log = capture_log(fn -> assert migrate(EveryOption, :info) == [1] end)

    assert count(log, "Mnesia has no use for it") == 0
    for message <- @not_yet, do: assert(count(log, message) == 1, "#{message} in #{log}")
    assert @table in :mnesia.system_info(:tables)
  end

  test ":raise raises before the command runs" do
    start_supervised!({Repo, unsupported_ddl: :raise})

    assert_raise ArgumentError, ~r/:prefix passed over.*:unsupported_ddl is :raise/, fn ->
      migrate(EveryOption)
    end

    refute @table in :mnesia.system_info(:tables)
  end

  test "another value raises" do
    start_supervised!({Repo, unsupported_ddl: :warning})

    # The first command is schema_migrations': ecto_sql logs its failure.
    capture_log(fn ->
      assert_raise ArgumentError, ~r/:unsupported_ddl is :warn, :ignore or :raise/, fn ->
        migrate(Loaded)
      end
    end)
  end

  # A table on disc is loaded after Mnesia starts: rows enough that it is not
  # loaded yet when the repository would start without waiting.
  test "a repository started after Mnesia waits for the tables of migrations" do
    start_supervised!(Repo)
    migrate(Loaded)

    {:atomic, _} =
      :mnesia.transaction(fn ->
        for id <- 1..50_000, do: :mnesia.write({@loaded, id, String.duplicate("v", 100)})
      end)

    :ok = stop_supervised(Repo)
    capture_log(fn -> :ok = Application.stop(:mnesia) end)
    :ok = Application.start(:mnesia)

    start_supervised!(Repo)

    assert :mnesia.wait_for_tables([@loaded], 0) == :ok
  end

  # The Runner prints what execute_ddl/3 returns only when the migration logs.
  defp migrate(migration, log \\ false),
    do: Ecto.Migrator.run(Repo, [{1, migration}], :up, all: true, log: log)

  defp count(log, text), do: log |> String.split(text) |> length() |> Kernel.-(1)
end
