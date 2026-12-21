defmodule Ecto.Adapters.Mnesia.ConstraintTest do
  use Ecto.Adapters.Mnesia.RepoCase, async: false

  alias Ecto.Adapters.Mnesia.Migrations

  defmodule ParentSchema do
    use Ecto.Schema

    import Ecto.Changeset

    schema "constraint_parents" do
      field(:field, :string)
    end

    def changeset(s \\ %__MODULE__{}, params) do
      cast(s, params, [:id, :field])
    end
  end

  defmodule ChildSchema do
    use Ecto.Schema

    import Ecto.Changeset

    schema "constraint_children" do
      field(:field, :string)
      belongs_to(:parent, Ecto.Adapters.Mnesia.ConstraintTest.ParentSchema)
    end

    def changeset(s \\ %__MODULE__{}, params) do
      s
      |> cast(params, [:id, :field, :parent_id])
      |> cast_assoc(:parent)
      |> foreign_key_constraint(:parent_id)
    end
  end

  defmodule CreateTables do
    use Ecto.Migration

    def change do
      create table(:constraint_parents) do
        add(:field, :string)
      end

      create table(:constraint_children) do
        add(:field, :string)
        add(:parent_id, references(:constraint_parents))
      end
    end
  end

  setup_all do
    Migrations.up!([CreateTables], [:constraint_parents, :constraint_children])
  end

  test "insert - valid foreign key" do
    parent = Repo.insert!(%ParentSchema{field: "one"})

    ret =
      %{field: "two", parent_id: parent.id}
      |> ChildSchema.changeset()

    assert ret.valid?
    assert {:ok, _} = Repo.insert(ret)
  end

  test "insert - invalid foreign key" do
    ret =
      %{field: "three", parent_id: -1}
      |> ChildSchema.changeset()

    assert ret.valid?
    assert {:error, _} = Repo.insert(ret)
  end

  test "insert - no foreign key" do
    ret = ChildSchema.changeset(%{field: "three"})

    assert ret.valid?
    assert {:ok, _} = Repo.insert(ret)
  end

  test "update - invalid foreign key" do
    parent = Repo.insert!(%ParentSchema{field: "one"})

    child =
      %{field: "two", parent_id: parent.id}
      |> ChildSchema.changeset()
      |> Repo.insert!()

    ret = ChildSchema.changeset(child, %{parent_id: -1})
    assert ret.valid?

    ret = Repo.update(ret)
    assert {:error, _} = ret
  end
end
