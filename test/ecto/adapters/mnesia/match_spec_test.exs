defmodule Ecto.Adapters.Mnesia.MatchSpecTest do
  @moduledoc """
  A query on one table is a match specification (`Query.MatchSpec`): the path
  it reads by, chosen when it is prepared, and the rows each operator gives.
  25 rows, more than a page of the QLC path ever returned.
  """
  use Ecto.Adapters.Mnesia.RepoCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Ecto.Adapters.Mnesia

  @table :match_spec_rows
  @rows 25

  # Stores any term: a parameter can be what a match specification would
  # read as its own syntax.
  defmodule Term do
    use Ecto.Type

    def type, do: :any
    def cast(term), do: {:ok, term}
    def dump(term), do: {:ok, term}
    def load(term), do: {:ok, term}
  end

  defmodule Row do
    use Ecto.Schema

    schema "match_spec_rows" do
      field(:indexed, :integer)
      field(:plain, :integer)
      field(:name, :string)
      field(:term, Term)
    end
  end

  # Row i: indexed is i rem 5, five rows a value; plain is i; the last has
  # no name; the first three hold terms that look like specification syntax.
  setup do
    {:atomic, :ok} =
      :mnesia.create_table(@table,
        attributes: [:id, :indexed, :plain, :name, :term],
        index: [:indexed],
        type: :ordered_set
      )

    on_exit(fn -> :mnesia.delete_table(@table) end)

    terms = %{1 => {:a, 1}, 2 => [1, 2], 3 => :"$1"}

    for i <- 1..@rows do
      name = if i < @rows, do: "row #{i}"
      :ok = :mnesia.dirty_write({@table, i, rem(i, 5), i, name, Map.get(terms, i, i)})
    end

    :ok
  end

  describe "the path, chosen when the query is prepared" do
    test "== and in on the key read by key" do
      assert {:read, [{:param, 0}]} = path(from(r in Row, where: r.id == ^1))
      assert {:read, [{:value, 3}]} = path(from(r in Row, where: r.id == 3))
      assert {:read, [{:param, 0}]} = path(from(r in Row, where: ^1 == r.id))
      assert {:read, [_, _]} = path(from(r in Row, where: r.id in ^[1, 2]))
    end

    test "== and in on an indexed attribute read by the index" do
      assert {:index_read, :indexed, [_]} = path(from(r in Row, where: r.indexed == ^1))
      assert {:index_read, :indexed, [_, _]} = path(from(r in Row, where: r.indexed in ^[1, 2]))
    end

    test "the key before an index, in any condition every row meets" do
      assert {:read, _} = path(from(r in Row, where: r.indexed == ^2 and r.id == ^1))

      assert {:index_read, :indexed, _} =
               path(from(r in Row, where: r.plain > ^1, where: r.indexed == ^2))
    end

    test "anything else selects" do
      assert :select = path(Row)
      assert :select = path(from(r in Row, where: r.plain == ^1))
      assert :select = path(from(r in Row, where: r.plain in ^[1, 2]))
      assert :select = path(from(r in Row, where: r.id > ^1))
      assert :select = path(from(r in Row, where: r.id == ^1 or r.plain == ^2))
      assert :select = path(from(r in Row, where: r.id == ^1, or_where: r.plain == ^2))
      assert :select = path(from(r in Row, where: r.id == r.plain))
    end
  end

  describe "the rows of each path" do
    test "by key" do
      assert ids(from(r in Row, where: r.id == ^5)) == [5]
      assert ids(from(r in Row, where: r.id in ^[7, 3, 7, 99])) == [3, 7]
      assert ids(from(r in Row, where: r.id == ^5 and r.plain == ^6)) == []
      assert ids(from(r in Row, where: r.id == ^99)) == []
    end

    test "by index, more than 10 rows" do
      assert ids(from(r in Row, where: r.indexed in ^[1, 2, 3])) ==
               Enum.filter(1..@rows, &(rem(&1, 5) in [1, 2, 3]))

      assert ids(from(r in Row, where: r.indexed == ^1 and r.plain > ^10)) == [11, 16, 21]
    end

    test "by select, every row" do
      assert ids(Row) == Enum.to_list(1..@rows)
      assert length(Repo.all(Row)) == @rows
    end
  end

  describe "a parameter is a value, whatever it looks like" do
    test "a tuple, a list and the atom :\"$1\"" do
      assert ids(from(r in Row, where: r.term == ^{:a, 1})) == [1]
      assert ids(from(r in Row, where: r.term == ^[1, 2])) == [2]
      assert ids(from(r in Row, where: r.term == ^:"$1")) == [3]
      assert ids(from(r in Row, where: r.term in ^[:"$1", {:a, 1}])) == [1, 3]
    end

    test "is compared with =:=, as Ecto dumped it" do
      assert [%Row{id: 1, term: {:a, 1}}] = Repo.all(from(r in Row, where: r.term == ^{:a, 1}))
    end
  end

  describe "each operator" do
    test "comparisons" do
      assert ids(from(r in Row, where: r.plain != ^3)) == Enum.to_list(1..@rows) -- [3]
      assert ids(from(r in Row, where: r.plain < ^3)) == [1, 2]
      assert ids(from(r in Row, where: r.plain <= ^3)) == [1, 2, 3]
      assert ids(from(r in Row, where: r.plain > ^23)) == [24, 25]
      assert ids(from(r in Row, where: r.plain >= ^23)) == [23, 24, 25]
      assert ids(from(r in Row, where: r.plain == 4)) == [4]
    end

    test "and, or, not, or_where" do
      assert ids(from(r in Row, where: r.plain > ^2 and r.plain < ^5)) == [3, 4]
      assert ids(from(r in Row, where: r.plain == ^1 or r.plain == ^25)) == [1, 25]
      assert ids(from(r in Row, where: not (r.plain > ^2))) == [1, 2]
      assert ids(from(r in Row, where: r.plain == ^1, or_where: r.plain == ^2)) == [1, 2]
    end

    test "is_nil" do
      assert ids(from(r in Row, where: is_nil(r.name))) == [@rows]
      assert ids(from(r in Row, where: not is_nil(r.name))) == Enum.to_list(1..(@rows - 1))
    end

    test "in, a list or a parameter" do
      assert ids(from(r in Row, where: r.plain in [2, 4])) == [2, 4]
      assert ids(from(r in Row, where: r.plain in ^[2, 4])) == [2, 4]
      assert ids(from(r in Row, where: r.plain in ^[])) == []

      assert ids(from(r in Row, where: r.plain not in ^[2, 4])) ==
               Enum.to_list(1..@rows) -- [2, 4]
    end

    test "between two fields" do
      assert ids(from(r in Row, where: r.indexed == r.plain)) == [1, 2, 3, 4]
    end
  end

  describe "order_by, limit, offset and select" do
    test "sort by a field not selected, then offset and limit" do
      assert Repo.all(
               from(r in Row,
                 order_by: [desc: r.plain],
                 limit: ^3,
                 offset: ^1,
                 select: r.name
               )
             ) == ["row 24", "row 23", "row 22"]
    end

    test "sort by several fields" do
      assert Repo.all(
               from(r in Row, order_by: [asc: r.indexed, desc: r.id], limit: 6, select: r.id)
             ) ==
               [25, 20, 15, 10, 5, 21]
    end

    test "a stream is sorted" do
      {:ok, ids} =
        Repo.transaction(fn ->
          from(r in Row, order_by: [desc: r.id], select: r.id) |> Repo.stream() |> Enum.to_list()
        end)

      assert ids == Enum.to_list(@rows..1//-1)
    end
  end

  describe "update_all and delete_all" do
    test "through the index" do
      assert {5, _} =
               Repo.update_all(from(r in Row, where: r.indexed == ^1), set: [name: "updated"])

      assert ids(from(r in Row, where: r.name == ^"updated")) == [1, 6, 11, 16, 21]

      assert {10, _} = Repo.delete_all(from(r in Row, where: r.indexed in ^[2, 3]))
      assert ids(Row) == Enum.filter(1..@rows, &(rem(&1, 5) not in [2, 3]))
    end
  end

  defp ids(query),
    do: query |> from(select: [:id]) |> Repo.all() |> Enum.map(& &1.id) |> Enum.sort()

  defp path(query) do
    # {query, params} or, in later Ecto, with the cast parameters as well.
    planned = :all |> Ecto.Adapter.Queryable.plan_query(Mnesia, query) |> elem(0)
    {:cache, %Mnesia.Query{path: path}} = Mnesia.prepare(:all, planned)
    path
  end
end
