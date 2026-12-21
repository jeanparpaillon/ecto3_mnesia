defmodule Ecto.Adapters.Mnesia.OnConflictTest do
  @moduledoc """
  `on_conflict` and `conflict_target` on the primary key and on unique
  indexes, and `insert_all` on a violation (docs/schema-changes.md §3, §4.3).
  `upsert_test.exs` has the cases on the primary key alone.
  """
  use Ecto.Adapters.Mnesia.RepoCase, async: false

  import Ecto.Changeset
  import Ecto.Query

  alias Ecto.Adapters.Mnesia.Migrations
  alias Ecto.Adapters.Mnesia.TestRepo, as: Repo

  @table :on_conflict_users

  defmodule User do
    use Ecto.Schema

    schema "on_conflict_users" do
      field(:email, :string)
      field(:name, :string)
      field(:org, :string)
      field(:team, :string)
    end
  end

  defmodule CreateUsers do
    use Ecto.Migration

    def change do
      create table(:on_conflict_users) do
        add(:email, :string)
        add(:name, :string)
        add(:org, :string)
        add(:team, :string)
      end

      create(unique_index(:on_conflict_users, [:email]))
      create(unique_index(:on_conflict_users, [:org, :team]))
    end
  end

  setup do
    :ok = Migrations.up!([CreateUsers], [@table])
    {:ok, user} = Repo.insert(%User{email: "a@b", name: "first", org: "o", team: "t"})
    [user: user]
  end

  describe ":nothing" do
    test "without a target, skips a conflict on a unique index" do
      assert {:ok, user} = Repo.insert(%User{email: "a@b", name: "second"}, on_conflict: :nothing)
      # No row written, so none returned: the id is not one of the table.
      assert user.id == nil
      assert names() == ["first"]
    end

    test "without a target, skips a conflict on the key", %{user: user} do
      assert {:ok, _} = Repo.insert(%User{id: user.id, name: "second"}, on_conflict: :nothing)
      assert names() == ["first"]
    end

    test "with a target, skips a conflict on it" do
      assert {:ok, _} =
               Repo.insert(%User{email: "a@b", name: "second"},
                 on_conflict: :nothing,
                 conflict_target: [:email]
               )

      assert names() == ["first"]
    end

    test "with a target, refuses a conflict on another index" do
      assert {:error, changeset} =
               %User{email: "c@d", name: "second", org: "o", team: "t"}
               |> change()
               |> unique_constraint([:org, :team])
               |> Repo.insert(on_conflict: :nothing, conflict_target: [:email])

      assert {_, [constraint: :unique, constraint_name: "on_conflict_users_org_team_index"]} =
               changeset.errors[:org]

      assert names() == ["first"]
    end

    test "with a target of columns in any order" do
      assert {:ok, _} =
               Repo.insert(%User{email: "c@d", org: "o", team: "t"},
                 on_conflict: :nothing,
                 conflict_target: [:team, :org]
               )

      assert names() == ["first"]
    end

    test "with a target on the key, refuses a conflict on a unique index" do
      assert_raise Ecto.ConstraintError, ~r/on_conflict_users_email_index/, fn ->
        Repo.insert(%User{email: "a@b"}, on_conflict: :nothing, conflict_target: [:id])
      end
    end
  end

  describe "{:replace, fields}" do
    test "on a unique index updates the record found, by its key", %{user: user} do
      assert {:ok, upserted} =
               Repo.insert(%User{email: "a@b", name: "second", org: "p"},
                 on_conflict: {:replace, [:name]},
                 conflict_target: [:email]
               )

      assert upserted.id == user.id
      assert [%User{id: id, name: "second", org: "o"}] = Repo.all(User)
      assert id == user.id
    end

    test ":replace_all on a unique index keeps the key of the record found", %{user: user} do
      assert {:ok, _} =
               Repo.insert(%User{email: "a@b", name: "second", org: "p", team: "u"},
                 on_conflict: :replace_all,
                 conflict_target: [:email]
               )

      assert [%User{id: id, email: "a@b", name: "second", org: "p", team: "u"}] = Repo.all(User)
      assert id == user.id
    end

    test "without a target, is on the key: a unique index is an error" do
      assert_raise Ecto.ConstraintError, ~r/on_conflict_users_email_index/, fn ->
        Repo.insert(%User{email: "a@b", name: "second"}, on_conflict: {:replace, [:name]})
      end

      assert names() == ["first"]
    end

    test "that makes the record found violate another index is an error" do
      {:ok, _} = Repo.insert(%User{email: "c@d", name: "other", org: "p", team: "u"})

      assert_raise Ecto.ConstraintError, ~r/on_conflict_users_org_team_index/, fn ->
        Repo.insert(%User{email: "a@b", org: "p", team: "u"},
          on_conflict: {:replace, [:org, :team]},
          conflict_target: [:email]
        )
      end

      assert names() == ["first", "other"]
    end
  end

  describe "refused" do
    test "a target that names neither the key nor a unique index" do
      assert_raise ArgumentError, ~r/conflict_target \[:name\] names neither/, fn ->
        Repo.insert(%User{name: "x"}, on_conflict: :nothing, conflict_target: [:name])
      end
    end

    test "a target as an SQL fragment" do
      assert_raise ArgumentError, ~r/unsafe_fragment.*SQL/, fn ->
        Repo.insert(%User{email: "a@b"},
          on_conflict: :nothing,
          conflict_target: {:unsafe_fragment, "(email) WHERE email IS NOT NULL"}
        )
      end
    end

    test "on_conflict as a keyword list or a query" do
      assert_raise ArgumentError, ~r/query or a keyword list/, fn ->
        Repo.insert(%User{email: "a@b"},
          on_conflict: [set: [name: "x"]],
          conflict_target: [:email]
        )
      end

      assert_raise ArgumentError, ~r/query or a keyword list/, fn ->
        Repo.insert(%User{email: "a@b"},
          on_conflict: from(u in User, update: [set: [name: "x"]]),
          conflict_target: [:email]
        )
      end

      assert names() == ["first"]
    end
  end

  describe "insert_all" do
    test "with a duplicate raises, and writes none of the records" do
      error =
        assert_raise Ecto.Adapters.Mnesia.Error, fn ->
          Repo.insert_all(User, [[email: "c@d", name: "second"], [email: "a@b", name: "third"]])
        end

      assert error.reason == {:invalid, [unique: "on_conflict_users_email_index"]}
      assert names() == ["first"]
    end

    test "with :nothing writes the records that do not conflict, and counts them" do
      assert {1, nil} =
               Repo.insert_all(
                 User,
                 [[email: "c@d", name: "second"], [email: "a@b", name: "third"]],
                 on_conflict: :nothing
               )

      assert names() == ["first", "second"]
    end
  end

  defp names, do: Repo.all(from(u in User, select: u.name, order_by: u.name))
end
