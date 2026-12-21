defmodule Ecto.Adapters.Mnesia.AlterTest do
  @moduledoc """
  `alter table` and `rename` of a column, on a table holding records, up and
  down (docs/schema-changes.md §4.4).
  """
  use Ecto.Adapters.Mnesia.RepoCase, async: false

  import Ecto.Changeset
  import Ecto.Query

  alias Ecto.Adapters.Mnesia.Constraint.Reference
  alias Ecto.Adapters.Mnesia.Migrations
  alias Ecto.Adapters.Mnesia.TestRepo, as: Repo

  @posts :alter_posts
  @authors :alter_authors

  defmodule Author do
    use Ecto.Schema

    schema "alter_authors" do
      field(:name, :string)
    end
  end

  defmodule Post do
    use Ecto.Schema

    schema "alter_posts" do
      field(:title, :string)
      field(:body, :string)
      field(:views, :integer)
      field(:author_id, :id)
      field(:editor_id, :id)
    end
  end

  # The same table once title is headline.
  defmodule Renamed do
    use Ecto.Schema

    schema "alter_posts" do
      field(:headline, :string)
      field(:body, :string)
      field(:views, :integer)
      field(:author_id, :id)
      field(:editor_id, :id)
    end
  end

  defmodule CreateAuthors do
    use Ecto.Migration

    def change do
      create table(:alter_authors) do
        add(:name, :string)
      end
    end
  end

  defmodule CreatePosts do
    use Ecto.Migration

    def change do
      create table(:alter_posts) do
        add(:title, :string)
        add(:body, :string)
        add(:views, :integer)
        add(:author_id, references(:alter_authors))
        add(:editor_id, :integer)
      end

      create(index(:alter_posts, [:title]))
      create(index(:alter_posts, [:body]))
      create(index(:alter_posts, [:views]))
    end
  end

  defmodule AddColumns do
    use Ecto.Migration

    def change do
      alter table(:alter_posts) do
        add(:rating, :integer, default: 0)
        add(:summary, :string)
      end
    end
  end

  defmodule RemoveBody do
    use Ecto.Migration

    def change do
      alter table(:alter_posts) do
        remove(:body, :string)
      end
    end
  end

  defmodule ReferenceEditor do
    use Ecto.Migration

    def change do
      alter table(:alter_posts) do
        modify(:editor_id, references(:alter_authors), from: :integer)
      end
    end
  end

  defmodule ReferenceEditorUnvalidated do
    use Ecto.Migration

    def change do
      alter table(:alter_posts) do
        modify(:editor_id, references(:alter_authors, validate: false), from: :integer)
      end
    end
  end

  defmodule DefaultViews do
    use Ecto.Migration

    def change do
      alter table(:alter_posts) do
        modify(:views, :integer, default: 10, from: :integer)
      end
    end
  end

  defmodule RenameTitle do
    use Ecto.Migration
    def change, do: rename(table(:alter_posts), :title, to: :headline)
  end

  defmodule RenameAuthorId do
    use Ecto.Migration
    def change, do: rename(table(:alter_authors), :id, to: :key)
  end

  @setup [CreateAuthors, CreatePosts]

  setup do
    :ok = Migrations.up!(@setup, [@posts, @authors])
    {:ok, _} = Repo.insert(%Author{id: 1, name: "one"})

    for {title, body, views, author_id, editor_id} <- [
          {"a", "x", 1, 1, 1},
          {"b", "y", 2, 1, nil},
          {"c", "z", 3, nil, 7}
        ] do
      %Post{}
      |> change(title: title, body: body, views: views, author_id: author_id)
      |> change(editor_id: editor_id)
      |> Repo.insert!()
    end

    :ok
  end

  describe "add" do
    test "writes its default, or nil, into every record, and back down" do
      assert up(AddColumns) == [3]

      assert :mnesia.table_info(@posts, :attributes) ==
               [:id, :title, :body, :views, :author_id, :editor_id, :rating, :summary]

      assert read(select: [:title, :rating, :summary]) ==
               [["a", 0, nil], ["b", 0, nil], ["c", 0, nil]]

      assert property().defaults == %{rating: 0}

      assert down(AddColumns) == [3]
      assert :mnesia.table_info(@posts, :attributes) == attributes()
      assert property().defaults == %{}
      assert read(select: [:title, :views]) == [["a", 1], ["b", 2], ["c", 3]]
    end

    test "keeps the table property and the indexes through the transform" do
      before = property()
      assert up(AddColumns) == [3]

      assert %{before | defaults: %{rating: 0}} == property()
      assert indexed() == [:title, :body, :views]
      assert by_index(2, :views) == ["b"]
    end

    test "with a reference to a missing record in its default raises, and adds nothing" do
      assert_raise ArgumentError, ~r/no record of alter_authors has \[9\]/, fn ->
        alter(4, quote(do: add(:reviewer_id, references(:alter_authors), default: 9)))
      end

      assert :mnesia.table_info(@posts, :attributes) == attributes()
      assert foreign_keys() == ["alter_posts_author_id_fkey"]
    end

    test "with a reference registers its foreign key" do
      alter(4, quote(do: add(:reviewer_id, references(:alter_authors))))

      assert foreign_keys() == ["alter_posts_author_id_fkey", "alter_posts_reviewer_id_fkey"]
    end

    test "if not exists does nothing to a column that exists" do
      alter(4, quote(do: add_if_not_exists(:views, :integer, default: 5)))
      assert read(select: [:views]) == [[1], [2], [3]]
    end
  end

  describe "remove" do
    test "drops its column, its indexes, and keeps the others working, and back down" do
      cached = from(p in "alter_posts", where: p.views == ^2, select: p.title)
      assert Repo.all(cached) == ["b"]

      assert up(RemoveBody) == [3]

      assert :mnesia.table_info(@posts, :attributes) ==
               [:id, :title, :views, :author_id, :editor_id]

      assert Map.keys(property().indexes) == [:alter_posts_title_index, :alter_posts_views_index]
      # views moved a position down: its index follows it.
      assert indexed() == [:title, :views]
      assert by_index(3, :views) == ["c"]
      # The query cached before the alter reads the new layout.
      assert Repo.all(cached) == ["b"]
      assert read(select: [:title, :views]) == [["a", 1], ["b", 2], ["c", 3]]

      # Added back by the rollback, last, as in SQL, and without its index.
      assert down(RemoveBody) == [3]

      assert :mnesia.table_info(@posts, :attributes) ==
               [:id, :title, :views, :author_id, :editor_id, :body]

      assert indexed() == [:title, :views]

      assert read(select: [:title, :body, :views]) == [
               ["a", nil, 1],
               ["b", nil, 2],
               ["c", nil, 3]
             ]
    end

    test "drops the foreign key from its column" do
      alter(4, quote(do: remove(:author_id)))
      assert foreign_keys() == []
    end

    test "of a column another table references raises" do
      alter(
        4,
        quote(do: add(:author_name, references(:alter_authors, column: :name, type: :string)))
      )

      assert_raise ArgumentError, ~r/alter_posts_author_name_fkey reference it/, fn ->
        alter(5, @authors, quote(do: remove(:name)))
      end

      assert :mnesia.table_info(@authors, :attributes) == [:id, :name]
    end

    test "if exists does nothing to a column that does not exist" do
      alter(4, quote(do: remove_if_exists(:other, :string)))
      assert :mnesia.table_info(@posts, :attributes) == attributes()
    end
  end

  describe "modify" do
    test "with a reference checks the records, registers it, and back down" do
      assert_raise ArgumentError, ~r/no record of alter_authors has \[7\]/, fn ->
        up(ReferenceEditor)
      end

      refute "alter_posts_editor_id_fkey" in foreign_keys()

      Repo.update_all(from(p in Post, where: p.editor_id == 7), set: [editor_id: 1])
      assert up(ReferenceEditor) == [3]
      assert "alter_posts_editor_id_fkey" in foreign_keys()

      assert {:error, changeset} =
               %Post{}
               |> change(editor_id: 9)
               |> foreign_key_constraint(:editor_id)
               |> Repo.insert()

      assert changeset.errors[:editor_id]

      assert down(ReferenceEditor) == [3]
      refute "alter_posts_editor_id_fkey" in foreign_keys()
      assert {:ok, _} = Repo.insert(%Post{editor_id: 9})
    end

    test "with a reference that is not validated keeps the records" do
      assert up(ReferenceEditorUnvalidated) == [3]
      assert "alter_posts_editor_id_fkey" in foreign_keys()
      assert read(select: [:editor_id]) == [[1], [7], [nil]]
    end

    test "of the default records it, and rewrites no record" do
      assert up(DefaultViews) == [3]
      assert property().defaults == %{views: 10}
      assert read(select: [:views]) == [[1], [2], [3]]
    end
  end

  describe "rename of a column" do
    test "is read through a schema, with its index, and back down" do
      assert up(RenameTitle) == [3]

      assert :mnesia.table_info(@posts, :attributes) ==
               [:id, :headline, :body, :views, :author_id, :editor_id]

      assert property().indexes.alter_posts_title_index.columns == [:headline]
      assert indexed() == [:headline, :body, :views]
      assert Repo.all(from(p in Renamed, where: p.headline == "b", select: p.views)) == [2]

      assert down(RenameTitle) == [3]
      assert Repo.all(from(p in Post, where: p.title == "b", select: p.views)) == [2]
    end

    test "of the key keeps it the key, and the foreign keys to it follow" do
      assert up(RenameAuthorId) == [3]

      assert :mnesia.table_info(@authors, :attributes) == [:key, :name]
      assert property(@authors).primary_key == [:key]

      assert [%Reference{to_column: :key}] =
               for(
                 {_, _, reference} <- :mnesia.dirty_read(:mnesia_constraints, @posts),
                 do: reference
               )

      assert {:ok, _} = Repo.insert(%Post{author_id: 1})

      assert {:error, _} =
               %Post{}
               |> change(author_id: 9)
               |> foreign_key_constraint(:author_id)
               |> Repo.insert()
    end
  end

  describe "raises, and changes nothing" do
    test "for the primary key" do
      for body <- [
            quote(do: add(:other_id, :integer, primary_key: true)),
            quote(do: remove(:id)),
            quote(do: modify(:views, :integer, primary_key: true)),
            quote(do: modify(:id, :integer, primary_key: false))
          ] do
        assert_raise ArgumentError, ~r/primary key of a table never changes/, fn ->
          alter(4, body)
        end
      end

      assert :mnesia.table_info(@posts, :attributes) == attributes()
    end

    test "for a mistake in a later subcommand" do
      assert_raise ArgumentError, ~r/alter_posts.other does not exist/, fn ->
        alter(
          4,
          quote do
            add(:rating, :integer)
            remove(:other)
          end
        )
      end

      assert :mnesia.table_info(@posts, :attributes) == attributes()
      assert versions() == [1, 2]
    end

    test "for a column that exists, or a default in SQL" do
      assert_raise ArgumentError, ~r/alter_posts.views already exists/, fn ->
        alter(4, quote(do: add(:views, :integer)))
      end

      assert_raise ArgumentError, ~r/fragment.*SQL expression/, fn ->
        alter(4, quote(do: add(:created, :integer, default: fragment("now()"))))
      end

      assert :mnesia.table_info(@posts, :attributes) == attributes()
    end

    test "for the rename of a table" do
      assert_raise ArgumentError, ~r/Mnesia has no rename/, fn ->
        migrate(4, quote(do: rename(table(:alter_posts), to: table(:alter_articles))))
      end
    end
  end

  defp attributes, do: [:id, :title, :body, :views, :author_id, :editor_id]

  defp up(migration), do: Ecto.Migrator.run(Repo, [{3, migration}], :up, all: true, log: false)

  defp down(migration),
    do: Ecto.Migrator.run(Repo, [{3, migration}], :down, all: true, log: false)

  # A migration of one alter, given the quoted body of the alter.
  defp alter(version, table \\ @posts, body),
    do: migrate(version, quote(do: alter(table(unquote(table)), do: unquote(body))))

  defp migrate(version, body) do
    name = Module.concat(__MODULE__, "Migration#{System.unique_integer([:positive])}")

    Module.create(
      name,
      quote do
        use Ecto.Migration
        def change, do: unquote(body)
      end,
      Macro.Env.location(__ENV__)
    )

    Ecto.Migrator.run(Repo, [{version, name}], :up, all: true, log: false)
  end

  defp versions,
    do: Repo.all(from(m in "schema_migrations", select: m.version, order_by: m.version))

  # The records as Mnesia holds them, by attribute.
  defp read(select: fields) do
    attributes = :mnesia.table_info(@posts, :attributes)
    positions = Enum.map(fields, fn field -> Enum.find_index(attributes, &(&1 == field)) + 1 end)

    @posts
    |> :mnesia.dirty_match_object(:mnesia.table_info(@posts, :wild_pattern))
    |> Enum.map(fn record -> Enum.map(positions, &elem(record, &1)) end)
    |> Enum.sort()
  end

  defp by_index(value, column) do
    title = Enum.find_index(:mnesia.table_info(@posts, :attributes), &(&1 in [:title, :headline]))

    {:atomic, records} = :mnesia.transaction(fn -> :mnesia.index_read(@posts, value, column) end)
    records |> Enum.map(&elem(&1, title + 1)) |> Enum.sort()
  end

  # In the order of the attributes, whatever the order Mnesia added them in.
  defp indexed do
    attributes = :mnesia.table_info(@posts, :attributes)
    positions = :mnesia.table_info(@posts, :index)
    for {attribute, i} <- Enum.with_index(attributes, 2), i in positions, do: attribute
  end

  defp property(table \\ @posts) do
    {:ecto3_mnesia, property} =
      List.keyfind(:mnesia.table_info(table, :user_properties), :ecto3_mnesia, 0)

    property
  end

  defp foreign_keys do
    for {_, _, reference} <- :mnesia.dirty_read(:mnesia_constraints, @posts),
        do: reference.name
  end
end
