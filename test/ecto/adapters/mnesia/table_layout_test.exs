defmodule Ecto.Adapters.MnesiaTableLayoutTest do
  @moduledoc """
  The layout of a record is the table's, not the schema's: tables made by hand
  here, as a migration will, with their attributes in another order than the
  fields and the table's name as record name.
  """
  use Ecto.Adapters.Mnesia.RepoCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Ecto.Adapters.Mnesia

  @simple :table_layout_simple
  @composite :table_layout_composite
  @property :table_layout_property
  @versions :table_layout_versions

  defmodule Simple do
    use Ecto.Schema

    schema "table_layout_simple" do
      field(:field, :string)
      field(:count, :integer)
    end
  end

  # Its source is the table's, with a field the table lacks.
  defmodule Wider do
    use Ecto.Schema

    schema "table_layout_simple" do
      field(:field, :string)
      field(:missing, :string)
    end
  end

  defmodule Composite do
    use Ecto.Schema

    @primary_key false
    schema "table_layout_composite" do
      field(:a, :integer, primary_key: true)
      field(:b, :integer, primary_key: true)
      field(:value, :string)
    end
  end

  defmodule Property do
    use Ecto.Schema

    @primary_key false
    schema "table_layout_property" do
      field(:a, :integer, primary_key: true)
      field(:b, :integer, primary_key: true)
      field(:value, :string)
    end
  end

  # As ecto_sql's SchemaMigration: written through Ecto.put_meta(source: ...),
  # to a table of another name.
  defmodule Version do
    use Ecto.Schema

    @primary_key false
    schema "versions_of_another_name" do
      field(:version, :integer, primary_key: true)
      timestamps(updated_at: false)
    end
  end

  setup_all do
    tables = [
      {@simple, [:id, :count, :extra, :field], []},
      {@composite, [:__key__, :value, :b, :a], []},
      {@property, [:__key__, :value, :a, :b],
       [user_properties: [{:ecto3_mnesia, %{version: 1, primary_key: [:b, :a], indexes: %{}}}]]},
      {@versions, [:version, :inserted_at], []}
    ]

    for {table, attributes, opts} <- tables do
      _ = :mnesia.delete_table(table)

      {:atomic, :ok} =
        :mnesia.create_table(
          table,
          [attributes: attributes, ram_copies: [node()], type: :ordered_set] ++ opts
        )
    end

    :ok = :mnesia.wait_for_tables(Enum.map(tables, &elem(&1, 0)), 5_000)

    on_exit(fn -> for {table, _, _} <- tables, do: :mnesia.delete_table(table) end)
  end

  setup do
    for table <- [@simple, @composite, @property, @versions] do
      {:atomic, :ok} = :mnesia.clear_table(table)
    end

    :ok
  end

  describe "a table made by hand, through a schema" do
    test "is inserted into, read, updated and deleted" do
      {:ok, simple} = Repo.insert(%Simple{id: 1, field: "first", count: 1})

      # The table's record name and order; the attribute the schema lacks is nil.
      assert [{@simple, 1, 1, nil, "first"}] = :mnesia.dirty_read(@simple, 1)

      assert %Simple{field: "first", count: 1} = Repo.get(Simple, 1)
      assert [%Simple{id: 1}] = Repo.all(from(s in Simple, where: s.field == "first"))

      {:ok, _} = simple |> Ecto.Changeset.change(count: 2) |> Repo.update()
      assert [{@simple, 1, 2, nil, "first"}] = :mnesia.dirty_read(@simple, 1)

      {:ok, _} = Repo.delete(simple)
      assert Repo.all(Simple) == []
    end

    test "with a composite key" do
      {:ok, record} = Repo.insert(%Composite{a: 1, b: 2, value: "first"})

      # __key__ holds the keys in the order of the schema.
      assert [{@composite, {1, 2}, "first", 2, 1}] = :mnesia.dirty_read(@composite, {1, 2})

      assert %Composite{value: "first"} = Repo.get_by(Composite, a: 1, b: 2)

      {:ok, _} = record |> Ecto.Changeset.change(value: "second") |> Repo.update()
      assert [{@composite, {1, 2}, "second", 2, 1}] = :mnesia.dirty_read(@composite, {1, 2})

      {:ok, _} = Repo.delete(record)
      assert Repo.all(Composite) == []
    end

    test "takes its primary key from the table property, not from the schema" do
      {:ok, _} = Repo.insert(%Property{a: 1, b: 2, value: "first"})

      assert [{@property, {2, 1}, "first", 1, 2}] = :mnesia.dirty_read(@property, {2, 1})
      assert %Property{value: "first"} = Repo.get_by(Property, a: 1, b: 2)
    end

    test "a field that is not an attribute raises, naming field and table" do
      error = assert_raise ArgumentError, fn -> Repo.all(Wider) end
      assert error.message =~ "[:missing]"
      assert error.message =~ inspect(@simple)
    end

    test "a schema of another name writes with the table's record name" do
      {:ok, _} =
        %Version{version: 1}
        |> Ecto.put_meta(source: "#{@versions}")
        |> Repo.insert()

      assert [{@versions, 1, inserted_at}] = :mnesia.dirty_read(@versions, 1)
      # Stored as the adapter dumps a naive datetime.
      assert is_integer(inserted_at)

      # The conflict is looked for in the table of the source, not the schema's.
      assert_raise Ecto.ConstraintError, fn ->
        %Version{version: 1}
        |> Ecto.put_meta(source: "#{@versions}")
        |> Repo.insert()
      end
    end
  end

  describe "a query without a schema" do
    setup do
      for version <- [1, 2, 3] do
        :ok = :mnesia.dirty_write({@versions, version, nil})
      end

      :ok
    end

    test "selects an attribute" do
      assert [1, 2, 3] = Enum.sort(Repo.all(from(m in "#{@versions}", select: m.version)))
    end

    test "selects with type/2" do
      assert [1, 2, 3] =
               Enum.sort(Repo.all(from(m in "#{@versions}", select: type(m.version, :integer))))
    end

    test "filters with type/2" do
      version = 2

      assert [2] =
               Repo.all(
                 from(m in "#{@versions}",
                   where: m.version == type(^version, :integer),
                   select: m.version
                 )
               )
    end

    test "deletes, as ecto_sql does to roll a migration back" do
      version = 2

      assert {1, _} =
               Repo.delete_all(
                 from(m in "#{@versions}", where: m.version == type(^version, :integer))
               )

      assert [1, 3] = Enum.sort(Repo.all(from(m in "#{@versions}", select: m.version)))
    end

    test "of an attribute that does not exist raises, naming it" do
      error =
        assert_raise ArgumentError, fn ->
          Repo.all(from(m in "#{@versions}", select: m.missing))
        end

      assert error.message =~ ":missing"
    end

    test "on a table that does not exist raises, and the adapter stays up" do
      connection = Process.whereis(Mnesia.Connection)

      error =
        assert_raise Mnesia.Error, fn ->
          Repo.all(from(m in "table_layout_does_not_exist", select: m.version))
        end

      assert error.reason == {:no_exists, :table_layout_does_not_exist}
      assert Process.whereis(Mnesia.Connection) == connection
      assert Process.alive?(connection)
    end
  end
end
