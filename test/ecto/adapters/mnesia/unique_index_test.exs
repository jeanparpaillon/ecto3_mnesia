defmodule Ecto.Adapters.Mnesia.UniqueIndexTest do
  @moduledoc """
  `create unique_index` in a migration: the records already in the table are
  checked when it is created, and every write after it (docs/schema-changes.md
  §4.2).
  """
  use Ecto.Adapters.Mnesia.RepoCase, async: false

  import Ecto.Changeset
  import Ecto.Query

  alias Ecto.Adapters.Mnesia.Migrations
  alias Ecto.Adapters.Mnesia.TestRepo, as: Repo

  @table :unique_users
  @v1 :unique_version_1

  defmodule User do
    use Ecto.Schema

    schema "unique_users" do
      field(:email, :string)
      field(:name, :string)
      field(:org, :string)
      field(:team, :string)
      field(:bio, :string)
      field(:handle, :string)
    end
  end

  defmodule CreateUsers do
    use Ecto.Migration

    def change do
      create table(:unique_users) do
        add(:email, :string)
        add(:name, :string)
        add(:org, :string)
        add(:team, :string)
        add(:bio, :string)
        add(:handle, :string)
      end
    end
  end

  defmodule UniqueEmail do
    use Ecto.Migration
    def change, do: create(unique_index(:unique_users, [:email]))
  end

  defmodule UniqueOrgTeam do
    use Ecto.Migration
    def change, do: create(unique_index(:unique_users, [:org, :team]))
  end

  defmodule UniqueHandle do
    use Ecto.Migration
    def change, do: create(unique_index(:unique_users, [:handle], nulls_distinct: false))
  end

  defmodule UniqueBio do
    use Ecto.Migration
    def change, do: create(unique_index(:unique_users, [:bio]))
  end

  defmodule UniqueIdOrg do
    use Ecto.Migration
    def change, do: create(unique_index(:unique_users, [:org, :id]))
  end

  defmodule RenameEmail do
    use Ecto.Migration
    def change, do: rename(index(:unique_users, [:email]), to: "users_email")
  end

  defmodule DropEmail do
    use Ecto.Migration
    def change, do: drop(index(:unique_users, [:email]))
  end

  defmodule PartialBio do
    use Ecto.Migration
    def change, do: create(unique_index(:unique_users, [:bio], where: "bio IS NOT NULL"))
  end

  defmodule UniqueCode do
    use Ecto.Migration
    def change, do: create(unique_index(:unique_version_1, [:code]))
  end

  defmodule Coded do
    use Ecto.Schema

    schema "unique_version_1" do
      field(:code, :string)
      field(:label, :string)
    end
  end

  @migrations [CreateUsers, UniqueEmail, UniqueOrgTeam]

  setup do
    :ok = Migrations.up!(@migrations, [@table, @v1])
  end

  describe "insert" do
    test "of a duplicate is a changeset error with unique_constraint/3" do
      assert {:ok, _} = insert(email: "a@b")

      assert {:error, changeset} =
               %User{} |> change(email: "a@b") |> unique_constraint(:email) |> Repo.insert()

      assert {"has already been taken", [constraint: :unique, constraint_name: name]} =
               changeset.errors[:email]

      assert name == "unique_users_email_index"
      assert count() == 1
    end

    test "of a duplicate raises Ecto.ConstraintError without unique_constraint/3" do
      assert {:ok, _} = insert(email: "a@b")

      assert_raise Ecto.ConstraintError, ~r/unique_users_email_index/, fn ->
        %User{} |> change(email: "a@b") |> Repo.insert()
      end
    end

    test "with nil passes, unless nulls_distinct: false" do
      assert migrate([{4, UniqueHandle}]) == [4]

      assert {:ok, _} = insert(email: nil, handle: "a")
      assert {:ok, _} = insert(email: nil, handle: "b")

      assert {:ok, _} = insert(handle: nil)
      assert {:error, changeset} = insert(handle: nil)

      assert {_, [constraint: :unique, constraint_name: "unique_users_handle_index"]} =
               changeset.errors[:handle]
    end

    test "on a composite index refuses only the same combination" do
      assert {:ok, _} = insert(org: "o", team: "t")
      assert {:ok, _} = insert(org: "o", team: "u")
      assert {:ok, _} = insert(org: "p", team: "t")
      # nil in one column of it: not checked.
      assert {:ok, _} = insert(org: "o", team: nil)
      assert {:ok, _} = insert(org: "o", team: nil)

      assert {:error, changeset} = insert(org: "o", team: "t")

      assert {_, [constraint: :unique, constraint_name: "unique_users_org_team_index"]} =
               changeset.errors[:org]
    end
  end

  describe "update" do
    test "to a duplicate is refused" do
      assert {:ok, _} = insert(email: "a@b", name: "a")
      assert {:ok, user} = insert(email: "c@d", name: "c")

      assert {:error, changeset} =
               user |> change(email: "a@b") |> unique_constraint(:email) |> Repo.update()

      assert changeset.errors[:email]
      assert Repo.get!(User, user.id).email == "c@d"
    end

    test "keeping its own values passes" do
      assert {:ok, user} = insert(email: "a@b", name: "a", org: "o", team: "t")
      assert {:ok, _} = user |> change(bio: "b") |> Repo.update()
      assert Repo.get!(User, user.id).bio == "b"
    end

    test "update_all to a duplicate raises, and writes nothing" do
      assert {:ok, _} = insert(email: "a@b", name: "a")
      assert {:ok, _} = insert(email: "c@d", name: "c")

      error =
        assert_raise Ecto.Adapters.Mnesia.Error, fn ->
          Repo.update_all(User, set: [email: "e@f"])
        end

      assert error.reason == {:invalid, [unique: "unique_users_email_index"]}
      assert Repo.all(from(u in User, select: u.email, order_by: u.email)) == ["a@b", "c@d"]

      # Each to a value of its own: no conflict.
      assert {1, _} = Repo.update_all(from(u in User, where: u.name == "a"), set: [email: "x"])
    end
  end

  describe "create unique_index" do
    test "on duplicates raises with them, and leaves no index" do
      assert {:ok, _} = insert(bio: "same")
      assert {:ok, _} = insert(bio: "same")

      assert_raise ArgumentError, ~r/unique_users_bio_index.*bio: "same"/, fn ->
        migrate([{5, UniqueBio}])
      end

      refute Map.has_key?(indexes(), :unique_users_bio_index)
      refute :bio in indexed()
      assert {:ok, _} = insert(bio: "same")
    end

    test "with nil in a column passes, unless nulls_distinct: false" do
      assert {:ok, _} = insert(bio: nil)
      assert {:ok, _} = insert(bio: nil)

      assert migrate([{4, UniqueBio}]) == [4]

      assert %{unique: true, nulls_distinct: true, columns: [:bio]} =
               indexes().unique_users_bio_index

      assert_raise ArgumentError, ~r/unique_users_handle_index.*handle: nil/, fn ->
        migrate([{5, UniqueHandle}])
      end

      refute Map.has_key?(indexes(), :unique_users_handle_index)
    end

    test "that holds the primary key is recorded, and never checked" do
      assert migrate([{5, UniqueIdOrg}]) == [5]
      assert %{unique: true} = indexes().unique_users_org_id_index

      assert {:ok, _} = insert(org: "o")
      assert {:ok, _} = insert(org: "o")
    end

    test "with where: raises, a partial index being SQL" do
      assert_raise ArgumentError, ~r/where:.*partial/, fn -> migrate([{5, PartialBio}]) end
      refute Map.has_key?(indexes(), :unique_users_bio_index)
    end

    test "renamed, is checked under its new name" do
      assert migrate([{5, RenameEmail}]) == [5]
      assert {:ok, _} = insert(email: "a@b")

      assert {:error, changeset} =
               %User{}
               |> change(email: "a@b")
               |> unique_constraint(:email, name: :users_email)
               |> Repo.insert()

      assert {_, [constraint: :unique, constraint_name: "users_email"]} = changeset.errors[:email]

      # Rolled back, under its former name.
      assert Ecto.Migrator.run(Repo, [{5, RenameEmail}], :down, all: true, log: false) == [5]
      assert Map.has_key?(indexes(), :unique_users_email_index)
    end

    test "dropped, is no longer checked" do
      assert migrate([{5, DropEmail}]) == [5]
      refute :email in indexed()
      assert {:ok, _} = insert(email: "a@b")
      assert {:ok, _} = insert(email: "a@b")
    end
  end

  # A table made on master between 2.3 and 4.2, with a property of version
  # 1: an index of it is its columns, and is not unique.
  describe "a table of version 1" do
    setup do
      {:atomic, :ok} =
        :mnesia.create_table(@v1,
          attributes: [:id, :code, :label],
          record_name: @v1,
          ram_copies: [node()],
          type: :ordered_set,
          user_properties: [
            {:ecto3_mnesia,
             %{version: 1, primary_key: [:id], indexes: %{unique_version_1_label_index: [:label]}}}
          ]
        )

      {:atomic, :ok} = :mnesia.add_table_index(@v1, :label)
      :ok
    end

    test "is read, and its indexes are not unique" do
      assert {:ok, _} = Repo.insert(%Coded{id: 1, code: "a", label: "l"})
      assert {:ok, _} = Repo.insert(%Coded{id: 2, code: "a", label: "l"})

      assert Repo.all(from(c in Coded, where: c.label == "l", select: c.id)) |> Enum.sort() == [
               1,
               2
             ]
    end

    test "takes a unique index, and is written as version 2" do
      assert migrate([{5, UniqueCode}]) == [5]

      assert {:ecto3_mnesia, %{version: 2, defaults: %{}, indexes: indexes}} =
               List.keyfind(:mnesia.table_info(@v1, :user_properties), :ecto3_mnesia, 0)

      assert indexes == %{
               unique_version_1_label_index: %{
                 columns: [:label],
                 unique: false,
                 nulls_distinct: true
               },
               unique_version_1_code_index: %{
                 columns: [:code],
                 unique: true,
                 nulls_distinct: true
               }
             }

      assert {:ok, _} = Repo.insert(%Coded{id: 1, code: "a"})

      assert_raise Ecto.ConstraintError, ~r/unique_version_1_code_index/, fn ->
        Repo.insert(%Coded{id: 2, code: "a"})
      end
    end
  end

  # Each process inserts in a transaction that waits for a message between
  # its insert, which checked the index, and its commit. The second is
  # younger: it meets the lock of the first, is restarted, and runs its
  # function again, which is how the test knows, without a delay, that it
  # reached its check before the first committed. A check that did not lock
  # the table would let it insert and wait instead.
  test "two processes inserting the same value: one is written, the other refused" do
    test = self()
    first = start_inserting(test, :first)
    assert_receive {:attempt, :first, 1}
    assert_receive {:inserted, :first, {:ok, _}}

    _second = start_inserting(test, :second)
    assert_receive {:attempt, :second, 1}

    receive do
      {:attempt, :second, 2} ->
        :ok

      {:inserted, :second, result} ->
        flunk("inserted before the first committed: #{inspect(result)}")
    end

    send(first, :commit)
    assert_receive {:committed, :first, {:ok, {:ok, _}}}

    assert_receive {:inserted, :second, {:error, changeset}}

    assert {_, [constraint: :unique, constraint_name: "unique_users_email_index"]} =
             changeset.errors[:email]

    send_commit(:second)
    assert_receive {:committed, :second, {:ok, {:error, _}}}
    assert count() == 1
  end

  defp start_inserting(test, name) do
    attempts = :counters.new(1, [])

    pid =
      spawn_link(fn ->
        result =
          Repo.transaction(fn ->
            :counters.add(attempts, 1, 1)
            send(test, {:attempt, name, :counters.get(attempts, 1)})

            inserted =
              %User{} |> change(email: "same") |> unique_constraint(:email) |> Repo.insert()

            send(test, {:inserted, name, inserted})

            receive do
              :commit -> inserted
            end
          end)

        send(test, {:committed, name, result})
      end)

    Process.put(name, pid)
    pid
  end

  defp send_commit(name), do: send(Process.get(name), :commit)

  # With the constraints of every unique index of the tests: a violation is a
  # changeset error.
  defp insert(fields) do
    %User{}
    |> change(fields)
    |> unique_constraint(:email)
    |> unique_constraint([:org, :team])
    |> unique_constraint(:handle)
    |> Repo.insert()
  end

  defp count, do: length(Repo.all(User))

  defp migrate(migrations), do: Ecto.Migrator.run(Repo, migrations, :up, all: true, log: false)

  defp indexes do
    {:ecto3_mnesia, %{indexes: indexes}} =
      List.keyfind(:mnesia.table_info(@table, :user_properties), :ecto3_mnesia, 0)

    indexes
  end

  defp indexed do
    for position <- :mnesia.table_info(@table, :index),
        do: Enum.at(:mnesia.table_info(@table, :attributes), position - 2)
  end
end
