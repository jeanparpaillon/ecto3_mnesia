defmodule Ecto.Adapters.MnesiaErrorIntegrationTest do
  use Ecto.Adapters.Mnesia.RepoCase, async: false

  import Ecto.Query

  alias Ecto.Adapters.Mnesia

  defmodule TestSchema do
    use Ecto.Schema

    schema "#{Ecto.Adapters.MnesiaErrorIntegrationTest.Table}" do
      field(:field, :string)
    end

    def changeset(params) do
      %__MODULE__{}
      |> Ecto.Changeset.cast(Map.new(params), [:id, :field])
      |> Ecto.Changeset.unique_constraint(:id)
    end
  end

  # No table is ever created for it.
  defmodule MissingSchema do
    use Ecto.Schema

    schema "#{Ecto.Adapters.MnesiaErrorIntegrationTest.Missing}" do
      field(:field, :string)
    end
  end

  @table Ecto.Adapters.MnesiaErrorIntegrationTest.Table
  @missing Ecto.Adapters.MnesiaErrorIntegrationTest.Missing

  setup_all do
    :ok = Mnesia.Migration.drop_table(Repo, TestSchema)
    :ok = Mnesia.Migration.sync_create_table(Repo, TestSchema, ram_copies: [node()])
    :ok
  end

  setup do
    {:atomic, :ok} = :mnesia.clear_table(@table)
    :ok
  end

  describe "a table that does not exist" do
    test "Repo.all raises" do
      error = assert_raise Mnesia.Error, fn -> Repo.all(MissingSchema) end
      # Mnesia names the table: alone from :mnesia.select/3, with what it
      # was reading of it through QLC.
      assert {:no_exists, table} = error.reason
      assert table == @missing or match?({@missing, _}, table)
    end

    test "Repo.update_all raises" do
      assert_raise Mnesia.Error, fn ->
        Repo.update_all(MissingSchema, set: [field: "x"])
      end
    end

    test "Repo.delete_all raises" do
      assert_raise Mnesia.Error, fn ->
        Repo.delete_all(from(s in MissingSchema, where: s.field == "x"))
      end
    end

    test "Repo.insert raises" do
      assert_raise Mnesia.Error, fn -> Repo.insert(%MissingSchema{id: 1, field: "x"}) end
    end

    test "Repo.update raises" do
      changeset = Ecto.Changeset.change(%MissingSchema{id: 1, field: "x"}, field: "y")
      assert_raise Mnesia.Error, fn -> Repo.update(changeset) end
    end

    test "Repo.delete raises" do
      assert_raise Mnesia.Error, fn -> Repo.delete(%MissingSchema{id: 1}) end
    end
  end

  describe "inside Repo.transaction/2" do
    test "an abort raises in the caller, and the transaction writes nothing" do
      assert_raise Mnesia.Error, fn ->
        Repo.transaction(fn ->
          {:ok, _} = Repo.insert(TestSchema.changeset(id: 1, field: "written"))
          Repo.all(MissingSchema)
        end)
      end

      assert Repo.all(TestSchema) == []
    end

    test "an exception raises in the caller as it was" do
      assert_raise RuntimeError, "boom", fn ->
        Repo.transaction(fn ->
          {:ok, _} = Repo.insert(TestSchema.changeset(id: 1, field: "written"))
          raise "boom"
        end)
      end

      assert Repo.all(TestSchema) == []
    end

    test "an abort of Mnesia raises Ecto.Adapters.Mnesia.Error" do
      error =
        assert_raise Mnesia.Error, fn ->
          Repo.transaction(fn -> :mnesia.abort(:mine) end)
        end

      assert error.reason == :mine
    end

    test "a rollback is still {:error, value}, whatever the value" do
      assert Repo.transaction(fn -> Repo.rollback({:no_exists, :table}) end) ==
               {:error, {:no_exists, :table}}
    end
  end

  describe "what is not a failure" do
    test "an update of a record removed meanwhile is stale" do
      {:ok, record} = Repo.insert(TestSchema.changeset(id: 1, field: "first"))
      {:ok, _} = Repo.delete(record)

      assert_raise Ecto.StaleEntryError, fn ->
        record |> Ecto.Changeset.change(field: "second") |> Repo.update()
      end

      # The record is not written back.
      assert Repo.all(TestSchema) == []
    end

    test "a delete of a record removed meanwhile is stale" do
      {:ok, record} = Repo.insert(TestSchema.changeset(id: 1, field: "first"))
      {:ok, _} = Repo.delete(record)

      assert_raise Ecto.StaleEntryError, fn -> Repo.delete(record) end
    end

    test "a constraint is a changeset error" do
      {:ok, _} = Repo.insert(TestSchema.changeset(id: 1, field: "first"))

      assert {:error, %Ecto.Changeset{errors: [id: {"has already been taken", _}]}} =
               Repo.insert(TestSchema.changeset(id: 1, field: "second"))
    end

    test "a constraint inside a transaction is a changeset error, and the transaction goes on" do
      assert {:ok, {:error, %Ecto.Changeset{}}} =
               Repo.transaction(fn ->
                 {:ok, _} = Repo.insert(TestSchema.changeset(id: 1, field: "first"))
                 Repo.insert(TestSchema.changeset(id: 1, field: "second"))
               end)

      assert [%TestSchema{id: 1, field: "first"}] = Repo.all(TestSchema)
    end
  end
end
