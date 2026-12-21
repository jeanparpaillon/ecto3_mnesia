defmodule Ecto.Adapters.Mnesia.DDLTest do
  @moduledoc """
  The commands of a migration that create and drop tables and indexes,
  through `Ecto.Migrator.run/4`, up then down: what ecto_sql sends is what is
  tested. What is checked is what Mnesia reports.
  """
  use Ecto.Adapters.Mnesia.RepoCase, async: false

  import Ecto.Query, only: [from: 2]

  @tables [:ddl_posts, :ddl_pairs, :ddl_codes, :ddl_ram, :ddl_cache, :ddl_other, :ddl_comments]

  alias Ecto.Adapters.Mnesia.Constraint.Reference

  defmodule Post do
    use Ecto.Schema

    schema "ddl_posts" do
      field(:title, :string)
      field(:body, :string)
    end
  end

  defmodule Comment do
    use Ecto.Schema

    import Ecto.Changeset

    schema "ddl_comments" do
      field(:body, :string)
      field(:post_id, :integer)
      field(:post_title, :string)
      field(:parent_id, :integer)
    end

    def changeset(comment \\ %__MODULE__{}, params) do
      comment
      |> cast(params, [:body, :post_id, :post_title, :parent_id])
      |> foreign_key_constraint(:post_id)
      |> foreign_key_constraint(:post_title, name: :comments_by_title)
      |> foreign_key_constraint(:parent_id)
    end
  end

  defmodule CreateComments do
    use Ecto.Migration

    def change do
      create table(:ddl_comments) do
        add(:body, :string)
        add(:post_id, references(:ddl_posts))

        add(
          :post_title,
          references(:ddl_posts, column: :title, type: :string, name: :comments_by_title)
        )

        add(:parent_id, references(:ddl_comments))
      end
    end
  end

  defmodule CreatePosts do
    use Ecto.Migration

    def change do
      create table(:ddl_posts) do
        add(:title, :string)
        add(:body, :string)
      end
    end
  end

  defmodule CreatePairs do
    use Ecto.Migration

    def change do
      create table(:ddl_pairs, primary_key: false) do
        add(:value, :string)
        add(:b, :integer, primary_key: true)
        add(:a, :integer, primary_key: true)
      end
    end
  end

  # The key is not the first column: Mnesia keys a record by its first
  # attribute.
  defmodule CreateCodes do
    use Ecto.Migration

    def change do
      create table(:ddl_codes, primary_key: false) do
        add(:name, :string)
        add(:code, :string, primary_key: true)
      end
    end
  end

  defmodule CreateRam do
    use Ecto.Migration

    def change do
      create table(:ddl_ram, options: [ram_copies: [node()], type: :set, load_order: 3]) do
        add(:value, :string)
      end
    end
  end

  defmodule CreatePostsIfNotExists do
    use Ecto.Migration

    def change do
      create_if_not_exists table(:ddl_posts) do
        add(:other, :string)
      end
    end
  end

  defmodule DropOther do
    use Ecto.Migration

    def up, do: drop(table(:ddl_other))
    def down, do: :ok
  end

  defmodule DropOtherIfExists do
    use Ecto.Migration

    def up, do: drop_if_exists(table(:ddl_other))
    def down, do: :ok
  end

  defmodule IndexTitle do
    use Ecto.Migration

    def change, do: create(index(:ddl_posts, [:title]))
  end

  defmodule IndexTitleBody do
    use Ecto.Migration

    def change, do: create(index(:ddl_posts, [:title, :body], name: "posts_both"))
  end

  defmodule DropIndexTitle do
    use Ecto.Migration

    def up, do: drop(index(:ddl_posts, [:title]))
    def down, do: :ok
  end

  defmodule IndexId do
    use Ecto.Migration

    def change, do: create(index(:ddl_posts, [:id]))
  end

  defmodule DropIndexTitleIfExists do
    use Ecto.Migration

    def up, do: drop_if_exists(index(:ddl_posts, [:title]))
    def down, do: :ok
  end

  defmodule IndexIfNotExists do
    use Ecto.Migration

    def up, do: create_if_not_exists(index(:ddl_posts, [:title]))
    def down, do: drop_if_exists(index(:ddl_posts, [:title]))
  end

  defmodule CacheTitleFirst do
    use Ecto.Migration

    def change do
      create table(:ddl_cache) do
        add(:title, :string)
        add(:body, :string)
      end
    end
  end

  defmodule CacheBodyFirst do
    use Ecto.Migration

    def change do
      create table(:ddl_cache) do
        add(:body, :string)
        add(:title, :string)
      end
    end
  end

  setup do
    clean = fn ->
      for table <- [:schema_migrations | @tables] do
        :mnesia.delete_table(table)
        :mnesia.dirty_delete(:mnesia_constraints, table)
      end
    end

    clean.()
    on_exit(clean)
  end

  describe "create table" do
    test "is a table on the repository's nodes, keyed by its primary key" do
      assert up([{1, CreatePosts}]) == [1]

      assert :mnesia.table_info(:ddl_posts, :attributes) == [:id, :title, :body]
      assert :mnesia.table_info(:ddl_posts, :record_name) == :ddl_posts
      assert :mnesia.table_info(:ddl_posts, :type) == :ordered_set
      assert :mnesia.table_info(:ddl_posts, :disc_copies) == [node()]

      assert metadata(:ddl_posts) ==
               %{version: 2, primary_key: [:id], indexes: %{}, defaults: %{}}

      assert down([{1, CreatePosts}]) == [1]
      refute :ddl_posts in :mnesia.system_info(:tables)
    end

    test "with a composite key, __key__ first and the order of the key kept" do
      up([{1, CreatePairs}])

      assert :mnesia.table_info(:ddl_pairs, :attributes) == [:__key__, :value, :b, :a]
      assert metadata(:ddl_pairs).primary_key == [:b, :a]

      down([{1, CreatePairs}])
      refute :ddl_pairs in :mnesia.system_info(:tables)
    end

    test "puts a single key first" do
      up([{1, CreateCodes}])

      assert :mnesia.table_info(:ddl_codes, :attributes) == [:code, :name]
      assert metadata(:ddl_codes).primary_key == [:code]
    end

    test "takes Mnesia options" do
      up([{1, CreateRam}])

      assert :mnesia.table_info(:ddl_ram, :ram_copies) == [node()]
      assert :mnesia.table_info(:ddl_ram, :disc_copies) == []
      assert :mnesia.table_info(:ddl_ram, :type) == :set
      assert :mnesia.table_info(:ddl_ram, :load_order) == 3
    end

    test "if not exists, leaves a table as it is" do
      up([{1, CreatePosts}])
      up([{2, CreatePostsIfNotExists}])

      assert :mnesia.table_info(:ddl_posts, :attributes) == [:id, :title, :body]
    end

    test "of a table that exists raises" do
      up([{1, CreatePosts}])

      assert_raise Ecto.Adapters.Mnesia.Error, ~r/already_exists/, fn ->
        up([{2, CreatePosts}])
      end

      assert versions() == [1]
    end

    test "without a primary key, or with only one, a :bag or an unknown option raises" do
      for {message, body} <- [
            {~r/has no primary key/, quote(do: add(:value, :string))},
            {~r/no column but its primary key/, nil}
          ] do
        assert_raise ArgumentError, message, fn ->
          up([{1, table_migration(:ddl_other, [primary_key: body == nil], body)}])
        end
      end

      for {options, message} <- [
            {[type: :bag], ~r/cannot be a :bag/},
            {[record_name: :other], ~r/is not a Mnesia option/},
            {[:disc_copies], ~r/a keyword list of Mnesia options/}
          ] do
        assert_raise ArgumentError, message, fn ->
          up([
            {1, table_migration(:ddl_other, [options: options], quote(do: add(:value, :string)))}
          ])
        end
      end

      refute :ddl_other in :mnesia.system_info(:tables)
      assert versions() == []
    end
  end

  describe "drop table" do
    test "drops it, its counters of ids and its constraints, not another's" do
      {:atomic, :ok} = :mnesia.create_table(:ddl_other, attributes: [:id, :value])

      for table <- [:ddl_other, :ddl_posts] do
        :ok = :mnesia.dirty_write({:mnesia_id_seq, {table, :id}, 3})
        :ok = :mnesia.dirty_write({:mnesia_constraints, table, :a_constraint})
      end

      up([{1, DropOther}])

      refute :ddl_other in :mnesia.system_info(:tables)
      assert :mnesia.dirty_read(:mnesia_id_seq, {:ddl_other, :id}) == []
      assert :mnesia.dirty_read(:mnesia_constraints, :ddl_other) == []
      assert [_] = :mnesia.dirty_read(:mnesia_id_seq, {:ddl_posts, :id})
      assert [_] = :mnesia.dirty_read(:mnesia_constraints, :ddl_posts)

      :mnesia.dirty_delete(:mnesia_id_seq, {:ddl_posts, :id})
      :mnesia.dirty_delete(:mnesia_constraints, :ddl_posts)
    end

    test "of a table that does not exist raises, unless if exists" do
      assert_raise Ecto.Adapters.Mnesia.Error, ~r/no_exists/, fn -> up([{1, DropOther}]) end
      assert up([{1, DropOtherIfExists}]) == [1]
    end
  end

  describe "index" do
    test "is a Mnesia index per column, and the Ecto index in the table property" do
      up([{1, CreatePosts}, {2, IndexTitleBody}])

      assert indexed(:ddl_posts) == [:title, :body]

      assert metadata(:ddl_posts).indexes == %{
               posts_both: %{columns: [:title, :body], unique: false, nulls_distinct: true}
             }

      down([{1, CreatePosts}, {2, IndexTitleBody}], 1)

      assert indexed(:ddl_posts) == []
      assert index_columns(:ddl_posts) == %{}
    end

    test "dropped, keeps a column that another index uses" do
      up([{1, CreatePosts}, {2, IndexTitle}, {3, IndexTitleBody}])
      assert indexed(:ddl_posts) == [:title, :body]

      up([{4, DropIndexTitle}])

      assert indexed(:ddl_posts) == [:title, :body]
      assert index_columns(:ddl_posts) == %{posts_both: [:title, :body]}

      down([{3, IndexTitleBody}], 1)

      assert indexed(:ddl_posts) == []
      assert index_columns(:ddl_posts) == %{}
    end

    test "on the key is recorded, and is Mnesia's own" do
      up([{1, CreatePosts}, {2, IndexId}])

      assert indexed(:ddl_posts) == []
      assert index_columns(:ddl_posts) == %{ddl_posts_id_index: [:id]}
    end

    test "if not exists, and dropped if exists" do
      up([{1, CreatePosts}, {2, IndexTitle}, {3, IndexIfNotExists}])
      assert index_columns(:ddl_posts) == %{ddl_posts_title_index: [:title]}

      down([{3, IndexIfNotExists}], 1)
      assert indexed(:ddl_posts) == []
      assert index_columns(:ddl_posts) == %{}

      assert up([{4, DropIndexTitleIfExists}]) == [4]
    end

    test "that exists, or does not, raises" do
      up([{1, CreatePosts}, {2, IndexTitle}])

      assert_raise ArgumentError, ~r/already exists/, fn -> up([{3, IndexTitle}]) end

      assert up([{3, DropIndexTitle}]) == [3]
      assert_raise ArgumentError, ~r/there is no index/, fn -> up([{4, DropIndexTitle}]) end
    end
  end

  test "a query run before a table is dropped and created again reads the new layout" do
    query = fn -> Repo.all(from(c in "ddl_cache", select: c.title)) end

    up([{1, CacheTitleFirst}])
    :ok = :mnesia.dirty_write({:ddl_cache, 1, "title", "body"})
    assert query.() == ["title"]

    down([{1, CacheTitleFirst}])
    up([{1, CacheBodyFirst}])
    :ok = :mnesia.dirty_write({:ddl_cache, 1, "body", "title"})

    assert query.() == ["title"]
  end

  describe "references" do
    test "registers a foreign key by names, once the table exists" do
      up([{1, CreatePosts}, {2, CreateComments}])

      assert foreign_keys(:ddl_comments) == [
               %Reference{
                 name: "ddl_comments_post_id_fkey",
                 table: :ddl_comments,
                 column: :post_id,
                 to_table: :ddl_posts,
                 to_column: :id
               },
               %Reference{
                 name: "comments_by_title",
                 table: :ddl_comments,
                 column: :post_title,
                 to_table: :ddl_posts,
                 to_column: :title
               },
               %Reference{
                 name: "ddl_comments_parent_id_fkey",
                 table: :ddl_comments,
                 column: :parent_id,
                 to_table: :ddl_comments,
                 to_column: :id
               }
             ]
    end

    test "is checked on insert and on update" do
      up([{1, CreatePosts}, {2, CreateComments}])
      post = Repo.insert!(%Post{title: "first"})

      assert {:error, changeset} = Repo.insert(Comment.changeset(%{post_id: post.id + 1}))
      assert {"does not exist", details} = changeset.errors[:post_id]
      assert details[:constraint_name] == "ddl_comments_post_id_fkey"

      assert {:ok, comment} = Repo.insert(Comment.changeset(%{post_id: post.id}))

      assert {:error, changeset} =
               comment |> Comment.changeset(%{post_id: post.id + 1}) |> Repo.update()

      assert {"does not exist", _} = changeset.errors[:post_id]
      assert {:ok, _} = comment |> Comment.changeset(%{body: "edited"}) |> Repo.update()

      # A column that is not the key, a reference of the table to itself, and
      # none.
      assert {:error, changeset} = Repo.insert(Comment.changeset(%{post_title: "second"}))
      assert {"does not exist", _} = changeset.errors[:post_title]
      assert {:ok, _} = Repo.insert(Comment.changeset(%{post_title: "first"}))
      assert {:ok, _} = Repo.insert(Comment.changeset(%{parent_id: comment.id}))
      assert {:error, _} = Repo.insert(Comment.changeset(%{parent_id: comment.id + 100}))
      assert {:ok, _} = Repo.insert(Comment.changeset(%{body: "alone"}))
    end

    test "rolled back, leaves no foreign key" do
      up([{1, CreatePosts}, {2, CreateComments}])
      down([{1, CreatePosts}, {2, CreateComments}], 1)

      refute :ddl_comments in :mnesia.system_info(:tables)
      assert foreign_keys(:ddl_comments) == []
    end

    test "to a table or a column that does not exist raises, and creates nothing" do
      assert_raise Ecto.Adapters.Mnesia.Error, ~r/no_exists/, fn ->
        up([{2, CreateComments}])
      end

      up([{1, CreatePosts}])

      assert_raise ArgumentError, ~r/references ddl_posts.missing/, fn ->
        up([
          {2,
           table_migration(
             :ddl_other,
             [],
             quote(do: add(:x, references(:ddl_posts, column: :missing)))
           )}
        ])
      end

      refute :ddl_comments in :mnesia.system_info(:tables)
      refute :ddl_other in :mnesia.system_info(:tables)
    end
  end

  describe "what 1.0 will do, and SQL, raise" do
    test "naming the command" do
      for {body, message} <- [
            {quote(do: alter(table(:ddl_posts), do: add(:other, :string))),
             ~r/:alter.*issues\/12/},
            {quote(do: create(constraint(:ddl_posts, :positive, check: "id > 0"))),
             ~r/Constraint.*issues\/12/},
            {quote(do: drop(table(:ddl_posts), mode: :cascade)), ~r/:cascade.*issues\/12/},
            {quote(do: execute("CREATE TABLE x (id int)")), ~r/SQL cannot run on Mnesia/}
          ] do
        assert_raise ArgumentError, message, fn -> up([{1, up_migration(body)}]) end
      end

      assert versions() == []
    end
  end

  defp up(migrations), do: Ecto.Migrator.run(Repo, migrations, :up, all: true, log: false)

  defp down(migrations, step \\ nil) do
    options = if step, do: [step: step], else: [all: true]
    Ecto.Migrator.run(Repo, migrations, :down, [log: false] ++ options)
  end

  defp versions, do: Repo.all(from(m in "schema_migrations", select: m.version))

  defp foreign_keys(table),
    do:
      for(
        {:mnesia_constraints, _, foreign_key} <- :mnesia.dirty_read(:mnesia_constraints, table),
        do: foreign_key
      )

  defp index_columns(table),
    do: Map.new(metadata(table).indexes, fn {name, index} -> {name, index.columns} end)

  defp metadata(table) do
    {:ecto3_mnesia, metadata} =
      List.keyfind(:mnesia.table_info(table, :user_properties), :ecto3_mnesia, 0)

    metadata
  end

  # The attributes Mnesia indexes, in the order of the table.
  defp indexed(table) do
    attributes = :mnesia.table_info(table, :attributes)
    positions = :mnesia.table_info(table, :index)
    for {attribute, i} <- Enum.with_index(attributes, 2), i in positions, do: attribute
  end

  # A migration module, made in the test: the command is what is tested.
  defp up_migration(body) do
    name = Module.concat(__MODULE__, "Migration#{System.unique_integer([:positive])}")

    Module.create(
      name,
      quote do
        use Ecto.Migration
        def up, do: unquote(body)
        def down, do: :ok
      end,
      Macro.Env.location(__ENV__)
    )

    name
  end

  defp table_migration(table, options, body) do
    up_migration(
      quote do
        create table(unquote(table), unquote(options)) do
          unquote(body)
        end
      end
    )
  end
end
