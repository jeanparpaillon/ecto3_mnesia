defmodule Ecto.Adapters.Mnesia.ForeignKeyConversionTest do
  @moduledoc """
  A foreign key that 0.3 stored is a `%Constraint.ForeignKey{}`, of a module
  this application no longer has. The repository converts it to the
  `%Reference{}` a migration registers when it starts.
  """
  use Ecto.Adapters.Mnesia.RepoCase, async: false

  alias Ecto.Adapters.Mnesia.Constraint.Reference
  alias Ecto.Adapters.Mnesia.Migrations
  alias Ecto.Adapters.Mnesia.Source

  defmodule Parent do
    use Ecto.Schema

    schema "fk_parents" do
      field(:name, :string)
    end
  end

  defmodule Child do
    use Ecto.Schema

    import Ecto.Changeset

    schema "fk_children" do
      field(:parent_id, :integer)
    end

    def changeset(params) do
      %__MODULE__{}
      |> cast(params, [:parent_id])
      |> foreign_key_constraint(:parent_id)
    end
  end

  # The tables as 0.3 would have them: the foreign key is not a migration's.
  defmodule CreateTables do
    use Ecto.Migration

    def change do
      create table(:fk_parents) do
        add(:name, :string)
      end

      create table(:fk_children) do
        add(:parent_id, :integer)
      end
    end
  end

  setup do
    Migrations.up!([CreateTables], [:fk_parents, :fk_children])
  end

  test "a foreign key of 0.3 is a reference once the repository has started" do
    # As Constraint.ForeignKey of 0.3 was written: the %Source{} of both
    # ends, and the pair of columns.
    stored = %{
      __struct__: Ecto.Adapters.Mnesia.Constraint.ForeignKey,
      name: "fk_children_parent_id_fkey",
      from: Source.new(%{source: "fk_children", schema: Child}),
      to: Source.new(%{source: "fk_parents", schema: Parent}),
      fields: [parent_id: :id],
      errors: []
    }

    :ok = :mnesia.dirty_write({:mnesia_constraints, :fk_children, stored})

    restart_repo!()
    # A second start finds nothing to convert, and changes nothing.
    restart_repo!()

    assert [
             %Reference{
               name: "fk_children_parent_id_fkey",
               table: :fk_children,
               column: :parent_id,
               to_table: :fk_parents,
               to_column: :id
             }
           ] = foreign_keys(:fk_children)

    parent = Repo.insert!(%Parent{name: "parent"})
    assert {:ok, _} = Repo.insert(Child.changeset(%{parent_id: parent.id}))

    assert {:error, changeset} = Repo.insert(Child.changeset(%{parent_id: parent.id + 1}))
    assert {_message, [constraint: :foreign, constraint_name: _]} = changeset.errors[:parent_id]
  end

  defp restart_repo! do
    :ok = Repo.stop()
    {:ok, _} = Repo.start_link()
    :ok
  end

  defp foreign_keys(table),
    do:
      for(
        {:mnesia_constraints, _, foreign_key} <- :mnesia.dirty_read(:mnesia_constraints, table),
        do: foreign_key
      )
end
