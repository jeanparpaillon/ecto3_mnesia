defmodule Ecto.Adapters.Mnesia.JoinTest do
  @moduledoc """
  An inner join is read source after source (`Query.MatchSpec`): each
  joined source by key, by index or from a map of the table, as its `on`
  allows, chosen when the query is prepared. 25 parents and 60 children,
  more than a page of the QLC path ever returned, on either side.
  """
  use Ecto.Adapters.Mnesia.RepoCase, async: false

  import Ecto.Query, only: [from: 2]
  import ExUnit.CaptureLog, only: [capture_log: 1]

  alias Ecto.Adapters.Mnesia

  @parents 25
  @children 60

  defmodule Parent do
    use Ecto.Schema

    schema "join_parents" do
      field(:group, :integer)
      field(:name, :string)
    end
  end

  # parent_id is indexed, parent_ref holds the same value and is not.
  defmodule Child do
    use Ecto.Schema

    schema "join_children" do
      field(:parent_id, :integer)
      field(:parent_ref, :integer)
      field(:rank, :integer)
    end
  end

  # Parent i is in group i rem 5. Child j belongs to parent j rem 30, so
  # parents 1 to 25 have two children each (three for none), and parents 0
  # and 26 to 29, which do not exist, have the others.
  setup do
    {:atomic, :ok} =
      :mnesia.create_table(:join_parents,
        attributes: [:id, :group, :name],
        type: :ordered_set
      )

    {:atomic, :ok} =
      :mnesia.create_table(:join_children,
        attributes: [:id, :parent_id, :parent_ref, :rank],
        index: [:parent_id],
        type: :ordered_set
      )

    on_exit(fn ->
      :mnesia.delete_table(:join_parents)
      :mnesia.delete_table(:join_children)
    end)

    for i <- 1..@parents, do: :ok = :mnesia.dirty_write({:join_parents, i, rem(i, 5), "p#{i}"})

    for j <- 1..@children do
      :ok = :mnesia.dirty_write({:join_children, j, rem(j, 30), rem(j, 30), j})
    end

    :ok
  end

  describe "the path of a joined source, chosen when the query is prepared" do
    test "an equality on its key reads it by key" do
      assert [{:read, :id}] =
               join_paths(from(c in Child, join: p in Parent, on: p.id == c.parent_id))

      assert [{:read, :id}] =
               join_paths(from(c in Child, join: p in Parent, on: c.parent_ref == p.id))
    end

    test "an equality on an indexed attribute reads it through the index" do
      assert [{:index_read, :parent_id}] =
               join_paths(from(p in Parent, join: c in Child, on: c.parent_id == p.id))
    end

    test "an equality on another attribute reads it from a map of the table" do
      assert [{:map, :parent_ref}] =
               join_paths(from(p in Parent, join: c in Child, on: c.parent_ref == p.id))
    end

    test "without an equality, every record" do
      assert [:all] = join_paths(from(p in Parent, join: c in Child, on: c.rank > p.id))
      assert [:all] = join_paths(from(p in Parent, cross_join: c in Child))
    end

    test "the first source by the conditions on it alone" do
      assert {:read, [_]} =
               path(
                 from(p in Parent,
                   join: c in Child,
                   on: c.parent_id == p.id,
                   where: p.id == ^3 and c.rank > ^10
                 )
               )

      assert :select =
               path(
                 from(p in Parent,
                   join: c in Child,
                   on: c.parent_id == p.id,
                   where: p.id == ^3 or c.rank > ^10
                 )
               )
    end
  end

  describe "the rows of each path" do
    test "by key, by index and from a map, the same pairs" do
      expected = Enum.sort(for j <- 1..@children, p = rem(j, 30), p in 1..@parents, do: {p, j})

      assert pairs(from(c in Child, join: p in Parent, on: p.id == c.parent_id)) == expected
      assert pairs(from(p in Parent, join: c in Child, on: c.parent_id == p.id)) == expected
      assert pairs(from(p in Parent, join: c in Child, on: c.parent_ref == p.id)) == expected
      assert length(expected) == 50
    end

    test "every pair the condition holds for" do
      expected = for p <- 1..@parents, j <- 1..@children, j < p, do: {p, j}

      assert pairs(from(p in Parent, join: c in Child, on: c.rank < p.id)) == expected
      assert length(pairs(from(p in Parent, cross_join: c in Child))) == @parents * @children
    end

    test "the rest of the `on`, with parameters and on either source" do
      assert pairs(
               from(p in Parent,
                 join: c in Child,
                 on: c.parent_id == p.id and c.rank > ^30 and p.group == ^1
               )
             ) == [{1, 31}, {6, 36}, {11, 41}, {16, 46}, {21, 51}]
    end

    test "the `wheres`, on either source" do
      query = from(p in Parent, join: c in Child, on: c.parent_id == p.id)

      assert pairs(from([p, c] in query, where: p.id == ^7)) == [{7, 7}, {7, 37}]
      assert pairs(from([p, c] in query, where: c.rank == ^37)) == [{7, 37}]

      assert pairs(from([p, c] in query, where: p.id == ^7 or c.rank == ^38)) == [
               {7, 7},
               {7, 37},
               {8, 38}
             ]

      assert pairs(from([p, c] in query, where: p.id == ^7, where: c.rank > ^30)) == [{7, 37}]
    end
  end

  describe "order_by, limit, offset and select" do
    test "sorted by a field of the joined source" do
      query =
        from(p in Parent,
          join: c in Child,
          on: c.parent_id == p.id,
          order_by: [desc: c.rank],
          offset: ^2,
          limit: ^3,
          select: {c.rank, p.name}
        )

      assert Repo.all(query) == [{53, "p23"}, {52, "p22"}, {51, "p21"}]
    end

    test "both structs" do
      [{%Parent{id: 7, group: 2, name: "p7"}, %Child{id: 37, parent_id: 7, rank: 37}}] =
        Repo.all(
          from(p in Parent,
            join: c in Child,
            on: c.parent_id == p.id,
            where: c.rank == ^37,
            select: {p, c}
          )
        )
    end
  end

  describe "the log" do
    # The suite runs at :info (test_helper.exs), and capture_log/2 captures
    # nothing below Logger.level/0, whatever its :level or the process's.
    # This module is async: false, so no other test runs meanwhile.
    setup do
      level = Logger.level()
      Logger.configure(level: :debug)
      on_exit(fn -> Logger.configure(level: level) end)
    end

    test "names the tables a query reads, and nothing else of them" do
      query = from(p in Parent, join: c in Child, on: c.parent_id == p.id, where: p.id == ^7)

      log = capture_log(fn -> Repo.all(query) end)

      assert log =~ "QUERY OK sources=join_parents,join_children type=all"
      refute log =~ "%Ecto.Adapters.Mnesia.Source{"
    end
  end

  defp pairs(query) do
    query
    |> select_pair()
    |> Repo.all()
    |> Enum.sort()
  end

  # {parent id, child id}, whichever source comes first.
  defp select_pair(%Ecto.Query{from: %{source: {"join_parents", _}}} = query),
    do: from([p, c] in query, select: {p.id, c.id})

  defp select_pair(query), do: from([c, p] in query, select: {p.id, c.id})

  defp join_paths(query), do: prepared(query).join_paths
  defp path(query), do: prepared(query).path

  defp prepared(query) do
    # {query, params} or, in later Ecto, with the cast parameters as well.
    planned = :all |> Ecto.Adapter.Queryable.plan_query(Mnesia, query) |> elem(0)
    {:cache, %Mnesia.Query{} = prepared} = Mnesia.prepare(:all, planned)
    prepared
  end
end
