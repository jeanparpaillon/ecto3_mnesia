defmodule Ecto.Adapters.MnesiaAssociationsIntegrationTest do
  use Ecto.Adapters.Mnesia.RepoCase, async: false

  alias Ecto.Adapters.Mnesia.Migrations

  @has_many_table_name :assoc_has_many
  @belongs_to_table_name :assoc_belongs_to
  @many_to_many_a_table_name :assoc_many_a
  @many_to_many_b_table_name :assoc_many_b
  @join_table_name :assoc_join

  defmodule BelongsToSchema do
    use Ecto.Schema

    schema "assoc_belongs_to" do
      field(:field, :string)

      belongs_to(:has_many, Ecto.Adapters.MnesiaAssociationsIntegrationTest.HasManySchema)
    end
  end

  defmodule HasManySchema do
    use Ecto.Schema

    schema "assoc_has_many" do
      field(:field, :string)

      has_many(:belongs_tos, Ecto.Adapters.MnesiaAssociationsIntegrationTest.BelongsToSchema,
        foreign_key: :has_many_id
      )
    end
  end

  defmodule ManyToManySchemaA do
    use Ecto.Schema

    schema "assoc_many_a" do
      field(:field, :string)

      many_to_many(
        :many_to_many_bs,
        Ecto.Adapters.MnesiaAssociationsIntegrationTest.ManyToManySchemaB,
        join_through: "assoc_join",
        join_keys: [{:a_id, :id}, {:b_id, :id}]
      )
    end
  end

  defmodule ManyToManySchemaB do
    use Ecto.Schema

    schema "assoc_many_b" do
      field(:field, :string)

      many_to_many(
        :many_to_many_as,
        Ecto.Adapters.MnesiaAssociationsIntegrationTest.ManyToManySchemaA,
        join_through: "assoc_join"
      )
    end
  end

  defmodule CreateTables do
    use Ecto.Migration

    def change do
      create table(:assoc_has_many, options: [ram_copies: [node()]]) do
        add(:field, :string)
      end

      create table(:assoc_belongs_to, options: [ram_copies: [node()]]) do
        add(:field, :string)
        add(:has_many_id, references(:assoc_has_many))
      end

      create table(:assoc_many_a, options: [ram_copies: [node()]]) do
        add(:field, :string)
      end

      create table(:assoc_many_b, options: [ram_copies: [node()]]) do
        add(:field, :string)
      end
    end
  end

  setup_all do
    Migrations.up!([CreateTables], [
      :assoc_has_many,
      :assoc_belongs_to,
      :assoc_many_a,
      :assoc_many_b
    ])
  end

  test "preload has_many association" do
    :mnesia.transaction(fn ->
      :mnesia.write(@has_many_table_name, {@has_many_table_name, 1, "has many"}, :write)
      :mnesia.write(@has_many_table_name, {@has_many_table_name, 2, "has many"}, :write)
      :mnesia.write(@belongs_to_table_name, {@belongs_to_table_name, 1, "belongs to", 1}, :write)
      :mnesia.write(@belongs_to_table_name, {@belongs_to_table_name, 2, "belongs to", 1}, :write)
    end)

    case Repo.get(HasManySchema, 1) |> Repo.preload(:belongs_tos) do
      %HasManySchema{belongs_tos: belongs_tos} ->
        assert belongs_tos == [Repo.get(BelongsToSchema, 1), Repo.get(BelongsToSchema, 2)]

      _ ->
        assert false
    end
  end

  test "preload belongs_to association" do
    :mnesia.transaction(fn ->
      :mnesia.write(@has_many_table_name, {@has_many_table_name, 1, "has many"}, :write)
      :mnesia.write(@has_many_table_name, {@has_many_table_name, 2, "has many"}, :write)
      :mnesia.write(@belongs_to_table_name, {@belongs_to_table_name, 1, "belongs to", 1}, :write)
      :mnesia.write(@belongs_to_table_name, {@belongs_to_table_name, 2, "belongs to", 1}, :write)
    end)

    case Repo.get(BelongsToSchema, 1) |> Repo.preload(:has_many) do
      %BelongsToSchema{has_many: has_many} ->
        assert has_many == Repo.get(HasManySchema, 1)

      _ ->
        assert false
    end
  end

  @tag :skip
  # NOTE this adapter do not support many to many relationships
  test "preload many_to_many association" do
    :mnesia.transaction(fn ->
      :mnesia.write(
        @many_to_many_a_table_name,
        {@many_to_many_a_table_name, 1, "many to many A"},
        :write
      )

      :mnesia.write(
        @many_to_many_a_table_name,
        {@many_to_many_a_table_name, 2, "many to many A"},
        :write
      )

      :mnesia.write(
        @many_to_many_b_table_name,
        {@many_to_many_b_table_name, 1, "many to many B"},
        :write
      )

      :mnesia.write(
        @many_to_many_b_table_name,
        {@many_to_many_b_table_name, 2, "many to many B"},
        :write
      )

      :mnesia.write(@join_table_name, {@join_table_name, 1, 1}, :write)
      :mnesia.write(@join_table_name, {@join_table_name, 1, 2}, :write)
      :mnesia.write(@join_table_name, {@join_table_name, 2, 1}, :write)
    end)

    case Repo.get(ManyToManySchemaA, 1) |> Repo.preload(:many_to_many_bs) do
      %ManyToManySchemaA{many_to_many_bs: many_to_many_bs} ->
        assert many_to_many_bs == [
                 Repo.get(ManyToManySchemaB, 1),
                 Repo.get(ManyToManySchemaB, 2)
               ]

      e ->
        assert false == e
    end
  end
end
