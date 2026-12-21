defmodule Ecto.Adapters.MnesiaBinaryAssociationsIntegrationTest do
  use Ecto.Adapters.Mnesia.RepoCase, async: false

  alias Ecto.Adapters.Mnesia.Migrations

  @has_many_table_name :binary_assoc_has_many
  @belongs_to_table_name :binary_assoc_belongs_to
  @many_to_many_a_table_name :binary_assoc_many_a
  @many_to_many_b_table_name :binary_assoc_many_b
  @join_table_name :binary_assoc_join

  defmodule BelongsToSchema do
    use Ecto.Schema

    @primary_key {:id, :binary_id, autogenerate: true}
    @foreign_key_type :binary_id
    schema "binary_assoc_belongs_to" do
      field(:field, :string)

      belongs_to(:has_many, Ecto.Adapters.MnesiaBinaryAssociationsIntegrationTest.HasManySchema)
    end
  end

  defmodule HasManySchema do
    use Ecto.Schema

    @primary_key {:id, :binary_id, autogenerate: true}
    @foreign_key_type :binary_id
    schema "binary_assoc_has_many" do
      field(:field, :string)

      has_many(
        :belongs_tos,
        Ecto.Adapters.MnesiaBinaryAssociationsIntegrationTest.BelongsToSchema,
        foreign_key: :has_many_id
      )
    end
  end

  defmodule ManyToManySchemaA do
    use Ecto.Schema

    @primary_key {:id, :binary_id, autogenerate: true}
    @foreign_key_type :binary_id
    schema "binary_assoc_many_a" do
      field(:field, :string)

      many_to_many(
        :many_to_many_bs,
        Ecto.Adapters.MnesiaBinaryAssociationsIntegrationTest.ManyToManySchemaB,
        join_through: "binary_assoc_join",
        join_keys: [{:a_id, :id}, {:b_id, :id}]
      )
    end
  end

  defmodule ManyToManySchemaB do
    use Ecto.Schema

    @primary_key {:id, :binary_id, autogenerate: true}
    @foreign_key_type :binary_id
    schema "binary_assoc_many_b" do
      field(:field, :string)

      many_to_many(
        :many_to_many_as,
        Ecto.Adapters.MnesiaBinaryAssociationsIntegrationTest.ManyToManySchemaA,
        join_through: "binary_assoc_join"
      )
    end
  end

  defmodule CreateTables do
    use Ecto.Migration

    def change do
      create table(:binary_assoc_has_many, primary_key: false, options: [ram_copies: [node()]]) do
        add(:id, :binary_id, primary_key: true)
        add(:field, :string)
      end

      create table(:binary_assoc_belongs_to, primary_key: false, options: [ram_copies: [node()]]) do
        add(:id, :binary_id, primary_key: true)
        add(:field, :string)
        add(:has_many_id, references(:binary_assoc_has_many, type: :binary_id))
      end

      create table(:binary_assoc_many_a, primary_key: false, options: [ram_copies: [node()]]) do
        add(:id, :binary_id, primary_key: true)
        add(:field, :string)
      end

      create table(:binary_assoc_many_b, primary_key: false, options: [ram_copies: [node()]]) do
        add(:id, :binary_id, primary_key: true)
        add(:field, :string)
      end
    end
  end

  setup_all do
    Migrations.up!([CreateTables], [
      :binary_assoc_has_many,
      :binary_assoc_belongs_to,
      :binary_assoc_many_a,
      :binary_assoc_many_b
    ])
  end

  test "preload has_many association" do
    a = Ecto.UUID.generate()
    b = Ecto.UUID.generate()

    :mnesia.transaction(fn ->
      :mnesia.write(@has_many_table_name, {@has_many_table_name, a, "has many"}, :write)
      :mnesia.write(@has_many_table_name, {@has_many_table_name, b, "has many"}, :write)
      :mnesia.write(@belongs_to_table_name, {@belongs_to_table_name, a, "belongs to", a}, :write)
      :mnesia.write(@belongs_to_table_name, {@belongs_to_table_name, b, "belongs to", a}, :write)
    end)

    assert %HasManySchema{belongs_tos: belongs_tos} =
             Repo.get(HasManySchema, a) |> Repo.preload(:belongs_tos)

    [Repo.get(BelongsToSchema, a), Repo.get(BelongsToSchema, b)]
    |> Enum.map(fn belongs_to ->
      assert Enum.member?(belongs_tos, belongs_to)
    end)

    assert length(belongs_tos) == 2
    :mnesia.clear_table(@has_many_table_name)
    :mnesia.clear_table(@belongs_to_table_name)
  end

  test "preload belongs_to association" do
    a = Ecto.UUID.generate()
    b = Ecto.UUID.generate()

    :mnesia.transaction(fn ->
      :mnesia.write(@has_many_table_name, {@has_many_table_name, a, "has many"}, :write)
      :mnesia.write(@has_many_table_name, {@has_many_table_name, b, "has many"}, :write)
      :mnesia.write(@belongs_to_table_name, {@belongs_to_table_name, a, "belongs to", a}, :write)
      :mnesia.write(@belongs_to_table_name, {@belongs_to_table_name, b, "belongs to", a}, :write)
    end)

    case Repo.get(BelongsToSchema, a) |> Repo.preload(:has_many) do
      %BelongsToSchema{has_many: has_many} ->
        assert has_many == Repo.get(HasManySchema, a)

      _ ->
        assert false
    end

    :mnesia.clear_table(@has_many_table_name)
    :mnesia.clear_table(@belongs_to_table_name)
  end

  @tag :skip
  # NOTE this adapter do not support many to many relationships
  test "preload many_to_many association" do
    a = Ecto.UUID.generate()
    b = Ecto.UUID.generate()

    :mnesia.transaction(fn ->
      :mnesia.write(
        @many_to_many_a_table_name,
        {@many_to_many_a_table_name, a, "many to many A"},
        :write
      )

      :mnesia.write(
        @many_to_many_a_table_name,
        {@many_to_many_a_table_name, b, "many to many A"},
        :write
      )

      :mnesia.write(
        @many_to_many_b_table_name,
        {@many_to_many_b_table_name, a, "many to many B"},
        :write
      )

      :mnesia.write(
        @many_to_many_b_table_name,
        {@many_to_many_b_table_name, b, "many to many B"},
        :write
      )

      :mnesia.write(@join_table_name, {@join_table_name, a, a}, :write)
      :mnesia.write(@join_table_name, {@join_table_name, a, b}, :write)
      :mnesia.write(@join_table_name, {@join_table_name, b, a}, :write)
    end)

    case Repo.get(ManyToManySchemaA, a) |> Repo.preload(:many_to_many_bs) do
      %ManyToManySchemaA{many_to_many_bs: many_to_many_bs} ->
        assert many_to_many_bs == [
                 Repo.get(ManyToManySchemaB, a),
                 Repo.get(ManyToManySchemaB, 2)
               ]

      e ->
        assert false == e
    end
  end
end
