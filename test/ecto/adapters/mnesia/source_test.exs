defmodule Ecto.Adapters.Mnesia.SourceTest do
  use Ecto.Adapters.Mnesia.RepoCase, async: false

  alias Ecto.Adapters.Mnesia.Migrations
  alias Ecto.Adapters.Mnesia.Source

  defmodule SimpleSchema do
    use Ecto.Schema

    schema "test" do
      field(:field, :string)

      timestamps()
    end
  end

  defmodule CompKeySchema do
    use Ecto.Schema

    @primary_key false
    schema "test" do
      field(:key1, :id, primary_key: true)
      field(:key2, :id, primary_key: true)
      field(:field, :string)

      timestamps()
    end
  end

  defmodule KeysSourceSchema do
    use Ecto.Schema

    @primary_key false
    schema "test" do
      field(:key1, :id, primary_key: true, source: :source_key1)
      field(:key2, :id, primary_key: true)
      field(:field, :string, source: :source_field)

      timestamps()
    end
  end

  # The tables as 0.3 made them from these schemas: their layout is read
  # from Mnesia, their primary key from the schema.
  setup_all do
    :ok =
      Migrations.create_as_0_3!(:layout_simple, SimpleSchema, [
        :id,
        :field,
        :inserted_at,
        :updated_at
      ])

    :ok =
      Migrations.create_as_0_3!(:layout_comp_key, CompKeySchema, [
        :__key__,
        :key1,
        :key2,
        :field,
        :inserted_at,
        :updated_at
      ])

    :ok =
      Migrations.create_as_0_3!(:layout_keys_source, KeysSourceSchema, [
        :__key__,
        :source_key1,
        :key2,
        :source_field,
        :inserted_at,
        :updated_at
      ])
  end

  describe ".new" do
    test "SimpleSchema" do
      ret = Source.new(%{schema: SimpleSchema, source: "layout_simple"})

      assert %Source{
               table: :layout_simple,
               attributes: [:id, :field, :inserted_at, :updated_at],
               default: {SimpleSchema, nil, nil, nil, nil},
               extra_key: nil
             } = ret
    end

    test "CompKeySchema" do
      ret = Source.new(%{schema: CompKeySchema, source: "layout_comp_key"})

      assert %Source{
               table: :layout_comp_key,
               attributes: [:__key__, :key1, :key2, :field, :inserted_at, :updated_at],
               default: {CompKeySchema, {nil, nil}, nil, nil, nil, nil, nil},
               extra_key: %{key1: 0, key2: 1}
             } = ret
    end

    test "KeysSourceSchema" do
      ret = Source.new(%{schema: KeysSourceSchema, source: "layout_keys_source"})

      assert %Source{
               table: :layout_keys_source,
               attributes: [
                 :__key__,
                 :source_key1,
                 :key2,
                 :source_field,
                 :inserted_at,
                 :updated_at
               ],
               default: {KeysSourceSchema, {nil, nil}, nil, nil, nil, nil, nil},
               extra_key: %{source_key1: 0, key2: 1}
             } = ret
    end
  end

  describe ".uniques" do
    setup do
      simple = Source.new(%{schema: SimpleSchema, source: "layout_simple"})
      comp_key = Source.new(%{schema: CompKeySchema, source: "layout_comp_key"})

      [simple: simple, comp_key: comp_key]
    end

    test "SimpleSchema - no params", %{simple: simple} do
      ret = Source.uniques(simple, [])
      assert [] = ret
    end

    test "SimpleSchema - key param", %{simple: simple} do
      ret = Source.uniques(simple, id: 1, field: "field 1")
      assert [id: 1] = ret
    end

    test "CompKeySchema - one key param", %{comp_key: comp_key} do
      ret = Source.uniques(comp_key, key2: 1, field: "field 1")
      assert [key2: 1] = ret
    end
  end
end
