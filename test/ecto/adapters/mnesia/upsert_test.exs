defmodule Ecto.Adapters.Mnesia.UpsertTest do
  use Ecto.Adapters.Mnesia.RepoCase, async: false

  require Record

  # A record of a table made by a migration is named after the table.
  Record.defrecord(:rec, :upsert_rows, [:id, :field1, :field2, :field3, :inserted_at, :updated_at])

  alias Ecto.Adapters.Mnesia.Migrations
  alias Ecto.Adapters.Mnesia.Type

  @table_name :upsert_rows

  defmodule TestSchema do
    use Ecto.Schema

    schema "upsert_rows" do
      field(:field1, :string)
      field(:field2, :string)
      field(:field3, :string)

      timestamps()
    end

    def changeset(%TestSchema{} = struct, params) do
      struct
      |> Ecto.Changeset.cast(params, [:field1, :field2, :field3])
    end
  end

  defmodule CreateTable do
    use Ecto.Migration

    def change do
      create table(:upsert_rows, options: [ram_copies: [node()]]) do
        add(:field1, :string)
        add(:field2, :string)
        add(:field3, :string)

        timestamps()
      end
    end
  end

  setup_all do
    Migrations.up!([CreateTable], [@table_name])
  end

  test "on_conflict: :raise" do
    {:ok, %{id: id, updated_at: updated_at} = model} = insert()
    {:ok, updated_at_ts} = Type.dump_naive_datetime(updated_at, :second)

    assert_raise Ecto.ConstraintError, fn ->
      Repo.insert(%{model | field1: "newfield1"}, on_conflict: :raise)
    end

    assert [rec(id: ^id, field1: "field1", updated_at: ^updated_at_ts)] =
             :mnesia.dirty_read(@table_name, id)
  end

  test "on_conflict: :nothing" do
    {:ok, %{id: id, updated_at: updated_at} = model} = insert()
    {:ok, updated_at_ts} = Type.dump_naive_datetime(updated_at, :second)

    assert {:ok, %TestSchema{field1: "newfield1"}} =
             Repo.insert(%{model | field1: "newfield1"}, on_conflict: :nothing)

    assert [rec(id: ^id, field1: "field1", updated_at: ^updated_at_ts)] =
             :mnesia.dirty_read(@table_name, id)
  end

  test "on_conflict: :replace_all" do
    {:ok, %{id: id, updated_at: updated_at} = model} = insert()
    {:ok, updated_at_ts} = Type.dump_naive_datetime(updated_at, :second)

    model = %{
      model
      | field1: "newfield1",
        field2: "newfield2",
        field3: "newfield3",
        inserted_at: nil,
        updated_at: nil
    }

    assert {:ok,
            %TestSchema{id: ^id, field1: "newfield1", field2: "newfield2", field3: "newfield3"}} =
             Repo.insert(model, on_conflict: :replace_all)

    assert [
             rec(
               id: ^id,
               field1: "newfield1",
               field2: "newfield2",
               field3: "newfield3",
               updated_at: new_updated_at_ts
             )
           ] = :mnesia.dirty_read(@table_name, id)

    refute updated_at_ts == new_updated_at_ts
  end

  test "on_conflict: {:replace_all_except, ...}" do
    {:ok, %{id: id} = model} = insert()

    model = %{
      model
      | field1: "newfield1",
        field2: "newfield2",
        field3: "newfield3",
        updated_at: nil
    }

    assert {:ok, %TestSchema{id: ^id}} =
             Repo.insert(model, on_conflict: {:replace_all_except, [:field2, :inserted_at]})

    assert [
             rec(
               id: ^id,
               field1: "newfield1",
               field2: "field2",
               field3: "newfield3"
             )
           ] = :mnesia.dirty_read(@table_name, id)
  end

  test "on_conflict: {:replace, ...}" do
    {:ok, %{id: id} = model} = insert()

    model = %{
      model
      | field1: "newfield1",
        field2: "newfield2",
        field3: "newfield3",
        updated_at: nil
    }

    assert {:ok, %TestSchema{id: ^id}} =
             Repo.insert(model, on_conflict: {:replace, [:field2]})

    assert [
             rec(
               id: ^id,
               field1: "field1",
               field2: "newfield2",
               field3: "field3"
             )
           ] = :mnesia.dirty_read(@table_name, id)
  end

  defp insert do
    timestamp =
      NaiveDateTime.utc_now() |> NaiveDateTime.add(-1000) |> NaiveDateTime.truncate(:second)

    %TestSchema{
      field1: "field1",
      field2: "field2",
      field3: "field3",
      inserted_at: timestamp,
      updated_at: timestamp
    }
    |> Repo.insert()
  end
end
