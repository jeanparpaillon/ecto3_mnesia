defmodule Ecto.Adapters.Mnesia.ReferencesTest do
  @moduledoc """
  What `on_delete` and `on_update` of a foreign key do to the records that
  reference a deleted or changed one, `drop … mode: :cascade` and
  `drop constraint` (docs/schema-changes.md §4.5).

  Each test makes its tables through `Ecto.Migrator.run/4`: authors, the
  posts that reference them, and the comments that reference the posts. A
  post references its author by the key (`author_id`, not indexed) and by
  the name (`author_name`); a comment references its post by `post_id`,
  indexed.
  """
  use Ecto.Adapters.Mnesia.RepoCase, async: false

  import Ecto.Changeset
  import Ecto.Query

  alias Ecto.Adapters.Mnesia.Constraint.Reference
  alias Ecto.Adapters.Mnesia.Migrations
  alias Ecto.Adapters.Mnesia.TestRepo, as: Repo

  @authors :ref_authors
  @posts :ref_posts
  @comments :ref_comments
  @nodes :ref_nodes
  @profiles :ref_profiles

  # :default_all and {:default, columns} came with ecto_sql 3.15.
  @default_actions? Version.match?(to_string(Application.spec(:ecto_sql, :vsn)), ">= 3.15.0")

  defmodule Author do
    use Ecto.Schema

    schema "ref_authors" do
      field(:name, :string)
      has_many(:posts, Ecto.Adapters.Mnesia.ReferencesTest.Post)
    end
  end

  defmodule Post do
    use Ecto.Schema

    schema "ref_posts" do
      field(:title, :string)
      field(:author_id, :id)
      field(:author_name, :string)
    end
  end

  defmodule Comment do
    use Ecto.Schema

    schema "ref_comments" do
      field(:post_id, :id)
    end
  end

  defmodule Node do
    use Ecto.Schema

    schema "ref_nodes" do
      field(:parent_id, :id)
    end
  end

  defmodule Profile do
    use Ecto.Schema

    @primary_key {:author_id, :id, autogenerate: false}
    schema "ref_profiles" do
      field(:bio, :string)
    end
  end

  setup do
    Migrations.clean!([@comments, @posts, @profiles, @nodes, @authors])
    :ok
  end

  describe "on_delete" do
    test ":nothing, the default, refuses the delete of a referenced record" do
      tables!(author_id: [])
      seed!()

      assert {:error, changeset} =
               Author |> Repo.get!(1) |> change() |> no_assoc_constraint(:posts) |> Repo.delete()

      assert changeset.errors[:posts]

      assert_raise Ecto.ConstraintError, ~r/ref_posts_author_id_fkey/, fn ->
        Repo.delete(%Author{id: 1})
      end

      assert {:ok, _} = Repo.delete(%Author{id: 3})
      assert authors() == [1, 2]
      assert posts() == [{1, 1}, {2, 1}, {3, 2}]
    end

    test ":restrict refuses it too" do
      tables!(author_id: [on_delete: :restrict])
      seed!()

      assert_raise Ecto.ConstraintError, fn -> Repo.delete(%Author{id: 1}) end
      assert authors() == [1, 2, 3]
    end

    test ":delete_all deletes the records that reference it, and theirs" do
      tables!(author_id: [on_delete: :delete_all], post_id: [on_delete: :delete_all])
      seed!()

      assert {:ok, _} = Repo.delete(%Author{id: 1})
      assert authors() == [2, 3]
      assert posts() == [{3, 2}]
      assert comments() == [{3, 3}]
    end

    test ":nilify_all writes nil in the column" do
      tables!(author_id: [on_delete: :nilify_all])
      seed!()

      assert {:ok, _} = Repo.delete(%Author{id: 1})
      assert posts() == [{1, nil}, {2, nil}, {3, 2}]
    end

    test "{:nilify, columns} writes nil in those columns" do
      tables!(author_id: [on_delete: {:nilify, [:author_id, :title]}])
      seed!()

      assert {:ok, _} = Repo.delete(%Author{id: 1})
      assert posts() == [{1, nil}, {2, nil}, {3, 2}]
      assert Repo.all(from(p in Post, select: p.title, order_by: p.id)) == [nil, nil, "c"]
    end

    if @default_actions? do
      test ":default_all writes the default of the column" do
        tables!(author_id: [on_delete: :default_all], default: 2)
        seed!()

        assert {:ok, _} = Repo.delete(%Author{id: 1})
        assert posts() == [{1, 2}, {2, 2}, {3, 2}]
      end

      test "{:default, columns} writes the default of those columns" do
        tables!(author_id: [on_delete: {:default, [:author_id]}], default: 2)
        seed!()

        assert {:ok, _} = Repo.delete(%Author{id: 1})
        assert posts() == [{1, 2}, {2, 2}, {3, 2}]
      end

      test "a default that references nothing refuses the delete" do
        tables!(author_id: [on_delete: :default_all], default: 1)
        seed!()

        assert_raise Ecto.ConstraintError, fn -> Repo.delete(%Author{id: 1}) end
        assert posts() == [{1, 1}, {2, 1}, {3, 2}]
      end
    else
      @tag skip: "ecto_sql 3.15 has :default_all and {:default, columns}"
      test ":default_all and {:default, columns} write the default of the column"
    end

    test "of a record that nothing references deletes it alone" do
      tables!(author_id: [])
      seed!()

      assert {:ok, _} = Repo.delete(%Author{id: 3})
      assert posts() == [{1, 1}, {2, 1}, {3, 2}]
    end

    test "acts on a foreign key that is the key of its table" do
      tables!(author_id: [])
      seed!()
      migrate!(profiles(on_delete: :delete_all))
      Repo.insert!(%Profile{author_id: 3, bio: "x"})

      assert {:ok, _} = Repo.delete(%Author{id: 3})
      assert Repo.all(Profile) == []
    end

    test "of a cycle of :delete_all ends" do
      migrate!(nodes())

      for {id, parent} <- [{1, nil}, {2, 1}, {3, 2}, {4, nil}] do
        Repo.insert!(%Node{id: id, parent_id: parent})
      end

      Repo.update_all(from(n in Node, where: n.id == 1), set: [parent_id: 3])

      assert {:ok, _} = Repo.delete(%Node{id: 2})
      assert Repo.all(from(n in Node, select: n.id)) == [4]
    end

    test "a refused action undoes the whole delete" do
      tables!(author_id: [on_delete: :delete_all], post_id: [])
      seed!()

      assert_raise Ecto.ConstraintError, ~r/ref_comments_post_id_fkey/, fn ->
        Repo.delete(%Author{id: 1})
      end

      assert authors() == [1, 2, 3]
      assert posts() == [{1, 1}, {2, 1}, {3, 2}]
    end

    test "delete_all acts on each record, and a refusal undoes all of them" do
      tables!(author_id: [on_delete: :delete_all], post_id: [])
      seed!()

      assert_raise Ecto.Adapters.Mnesia.Error, ~r/ref_comments_post_id_fkey/, fn ->
        Repo.delete_all(Author)
      end

      assert authors() == [1, 2, 3]

      Repo.delete_all(Comment)
      assert {3, nil} = Repo.delete_all(Author)
      assert posts() == []
    end

    test "delete_all of records an action deletes too" do
      migrate!(nodes())

      for {id, parent} <- [{1, nil}, {2, 1}, {3, 2}],
          do: Repo.insert!(%Node{id: id, parent_id: parent})

      assert {3, nil} = Repo.delete_all(Node)
      assert Repo.all(Node) == []
    end

    test "a foreign key stored before 4.5 refuses the delete" do
      tables!(author_id: [on_delete: :delete_all])
      seed!()

      [{:mnesia_constraints, @posts, reference}] =
        :mnesia.dirty_match_object({:mnesia_constraints, @posts, %{column: :author_id}})

      old = reference |> Map.drop([:on_delete, :on_update]) |> Map.put(:version, 1)

      {:atomic, :ok} =
        :mnesia.transaction(fn ->
          :mnesia.delete_object({:mnesia_constraints, @posts, reference})
          :mnesia.write({:mnesia_constraints, @posts, old})
        end)

      assert_raise Ecto.ConstraintError, fn -> Repo.delete(%Author{id: 1}) end
    end
  end

  describe "on_update" do
    test ":nothing, the default, refuses the change of a referenced value" do
      tables!(author_name: [])
      seed!()

      assert {:error, changeset} =
               Author
               |> Repo.get!(1)
               |> change(name: "uno")
               |> foreign_key_constraint(:name, name: :ref_posts_author_name_fkey)
               |> Repo.update()

      assert changeset.errors[:name]
      assert names() == ["one", "three", "two"]

      assert {:ok, _} = Author |> Repo.get!(3) |> change(name: "tres") |> Repo.update()
    end

    test ":restrict refuses it too, from update_all" do
      tables!(author_name: [on_update: :restrict])
      seed!()

      assert_raise Ecto.Adapters.Mnesia.Error, ~r/ref_posts_author_name_fkey/, fn ->
        Repo.update_all(Author, set: [name: "same"])
      end

      assert names() == ["one", "three", "two"]
    end

    test ":update_all writes the new value" do
      tables!(author_name: [on_update: :update_all])
      seed!()

      assert {:ok, _} = Author |> Repo.get!(1) |> change(name: "uno") |> Repo.update()
      assert post_names() == ["two", "uno", "uno"]

      Repo.update_all(from(a in Author, where: a.id == 2), set: [name: "dos"])
      assert post_names() == ["dos", "uno", "uno"]
    end

    test ":nilify_all writes nil" do
      tables!(author_name: [on_update: :nilify_all])
      seed!()

      assert {:ok, _} = Author |> Repo.get!(1) |> change(name: "uno") |> Repo.update()
      assert post_names() == [nil, nil, "two"]
    end

    test "a change of another column does nothing" do
      tables!(author_id: [])
      seed!()

      assert {:ok, _} = Author |> Repo.get!(1) |> change(name: "uno") |> Repo.update()
      assert {3, _} = Repo.update_all(Author, set: [name: nil])
    end

    test "an upsert that replaces the value acts too" do
      tables!(author_name: [on_update: :update_all])
      seed!()

      Repo.insert!(%Author{id: 1, name: "uno"},
        on_conflict: {:replace, [:name]},
        conflict_target: :id
      )

      assert post_names() == ["two", "uno", "uno"]
    end
  end

  describe "drop" do
    test "of a referenced table raises, and changes nothing" do
      tables!(author_id: [])

      assert_raise ArgumentError, ~r/ref_posts_author_id_fkey reference it/, fn ->
        migrate!(quote(do: drop(table(:ref_authors))))
      end

      assert @authors in :mnesia.system_info(:tables)
    end

    test "with mode: :cascade drops the foreign keys to it" do
      tables!(author_id: [])
      seed!()

      migrate!(quote(do: drop(table(:ref_authors), mode: :cascade)))

      refute @authors in :mnesia.system_info(:tables)
      assert foreign_keys(@posts) == []
      assert foreign_keys(@comments) == ["ref_comments_post_id_fkey"]
      assert {:ok, _} = Repo.insert(%Post{id: 9, author_id: 9})
    end

    test "of a constraint drops the foreign key, and another takes its place" do
      tables!(author_id: [], post_id: [on_delete: :delete_all])
      seed!()

      migrate!(
        quote do
          drop(constraint(:ref_posts, :ref_posts_author_id_fkey))

          alter table(:ref_posts) do
            modify(:author_id, references(:ref_authors, on_delete: :delete_all), from: :id)
          end
        end
      )

      assert [%Reference{on_delete: :delete_all, version: 2}] =
               for({_, _, r} <- :mnesia.dirty_read(:mnesia_constraints, @posts), do: r)

      assert {:ok, _} = Repo.delete(%Author{id: 1})
      assert posts() == [{3, 2}]
    end

    test "of a constraint that does not exist raises, unless if exists" do
      tables!(author_id: [])

      assert_raise ArgumentError,
                   ~r/no foreign key ref_posts_other_fkey on table ref_posts/,
                   fn ->
                     migrate!(quote(do: drop(constraint(:ref_posts, :ref_posts_other_fkey))))
                   end

      migrate!(quote(do: drop_if_exists(constraint(:ref_posts, :ref_posts_other_fkey))))
      assert foreign_keys(@posts) == ["ref_posts_author_id_fkey"]
    end
  end

  # The tables, each foreign key given the options of its column; post_id
  # is always a foreign key, and `default:` is the default of author_id.
  defp tables!(options) do
    author_id = Keyword.get(options, :author_id)
    author_name = Keyword.get(options, :author_name)
    post_id = Keyword.get(options, :post_id, [])
    default = Keyword.get(options, :default)

    migrate!(
      quote do
        create table(:ref_authors) do
          add(:name, :string)
        end

        create(unique_index(:ref_authors, [:name]))

        create table(:ref_posts) do
          add(:title, :string)

          add(
            :author_id,
            unquote(
              if author_id,
                do: quote(do: references(:ref_authors, unquote(author_id))),
                else: :id
            ),
            default: unquote(default)
          )

          add(
            :author_name,
            unquote(
              if author_name,
                do:
                  quote(
                    do:
                      references(
                        :ref_authors,
                        unquote([column: :name, type: :string] ++ author_name)
                      )
                  ),
                else: :string
            )
          )
        end

        create table(:ref_comments) do
          add(:post_id, references(:ref_posts, unquote(post_id)))
        end

        create(index(:ref_comments, [:post_id]))
      end
    )
  end

  defp profiles(options) do
    quote do
      create table(:ref_profiles, primary_key: false) do
        add(:author_id, references(:ref_authors, unquote(options)), primary_key: true)
        add(:bio, :string)
      end
    end
  end

  defp nodes do
    quote do
      create table(:ref_nodes) do
        add(:parent_id, references(:ref_nodes, on_delete: :delete_all))
      end
    end
  end

  # Authors 1 and 2 have posts, 3 has none; posts 1 and 3 have comments.
  defp seed! do
    for {id, name} <- [{1, "one"}, {2, "two"}, {3, "three"}],
        do: Repo.insert!(%Author{id: id, name: name})

    for {id, title, author_id, author_name} <- [
          {1, "a", 1, "one"},
          {2, "b", 1, "one"},
          {3, "c", 2, "two"}
        ],
        do:
          Repo.insert!(%Post{
            id: id,
            title: title,
            author_id: author_id,
            author_name: author_name
          })

    for {id, post_id} <- [{1, 1}, {3, 3}], do: Repo.insert!(%Comment{id: id, post_id: post_id})
    :ok
  end

  # A migration of the quoted body, run up as the next version.
  defp migrate!(body) do
    name = Module.concat(__MODULE__, "Migration#{System.unique_integer([:positive])}")

    Module.create(
      name,
      quote do
        use Ecto.Migration
        def change, do: unquote(body)
      end,
      Macro.Env.location(__ENV__)
    )

    version = System.unique_integer([:positive, :monotonic])
    [^version] = Ecto.Migrator.run(Repo, [{version, name}], :up, all: true, log: false)
  end

  defp authors, do: Repo.all(from(a in Author, select: a.id, order_by: a.id))
  defp names, do: Repo.all(from(a in Author, select: a.name)) |> Enum.sort()
  defp posts, do: Repo.all(from(p in Post, select: {p.id, p.author_id}, order_by: p.id))
  defp post_names, do: Repo.all(from(p in Post, select: p.author_name)) |> Enum.sort()
  defp comments, do: Repo.all(from(c in Comment, select: {c.id, c.post_id}, order_by: c.id))

  defp foreign_keys(table),
    do: for({_, _, r} <- :mnesia.dirty_read(:mnesia_constraints, table), do: r.name)
end
