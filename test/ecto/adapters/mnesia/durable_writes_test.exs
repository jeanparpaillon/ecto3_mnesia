defmodule Ecto.Adapters.Mnesia.DurableWritesTest do
  @moduledoc """
  `durable_writes: true`: a write that has returned is on disc, though the
  VM halts at once without stopping Mnesia (#40).

  Each phase runs in a VM of its own, a peer node on the same directory of
  Mnesia: it reads what the phase before wrote, writes once more, and is
  halted as soon as the write returns. Without the option, Mnesia writes
  its log to disc up to 2 seconds after the commit, and the halt loses the
  write.
  """
  use ExUnit.Case, async: false

  alias Durable.CreatePosts
  alias Durable.Post
  alias Ecto.Adapters.Mnesia
  alias Ecto.Adapters.Mnesia.TestRepo, as: Repo
  alias Ecto.Changeset

  # The quoted code of this module runs in the peers, and its aliases with
  # it: quote keeps them. Durable.Post and Durable.CreatePosts exist there
  # only (@modules).

  # Compiled in each peer: the modules of this file are in the memory of
  # this VM only.
  @modules """
  defmodule Durable.Post do
    use Ecto.Schema

    schema "durable_posts" do
      field(:title, :string)
      field(:views, :integer, default: 0)
    end
  end

  defmodule Durable.CreatePosts do
    use Ecto.Migration

    def change do
      create table(:durable_posts) do
        add(:title, :string)
        add(:views, :integer)
      end
    end
  end
  """

  setup do
    dir = Path.join(System.tmp_dir!(), "durable_writes_#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(dir) end)
    %{dir: dir}
  end

  test "each write is on disc when it returns", %{dir: dir} do
    phases = [
      {[],
       quote do
         Repo.insert!(%Post{title: "a"})
       end},
      {[{"a", 0}],
       quote do
         Repo.insert_all(Post, [[title: "b"], [title: "c"]])
       end},
      {[{"a", 0}, {"b", nil}, {"c", nil}],
       quote do
         post = Repo.get_by!(Post, title: "a")
         Repo.update!(Changeset.change(post, views: 1))
       end},
      {[{"a", 1}, {"b", nil}, {"c", nil}],
       quote do
         Repo.update_all(Post, set: [views: 2])
       end},
      {[{"a", 2}, {"b", 2}, {"c", 2}],
       quote do
         post = Repo.get_by!(Post, title: "c")
         Repo.delete!(post)
       end},
      {[{"a", 2}, {"b", 2}],
       quote do
         Repo.transaction(fn ->
           Repo.insert!(%Post{title: "d"})
           Repo.insert!(%Post{title: "e"})
         end)
       end},
      {[{"a", 2}, {"b", 2}, {"d", 0}, {"e", 0}],
       quote do
         import Ecto.Query
         Repo.delete_all(from(p in Post, where: p.title != "e"))
       end},
      {[{"e", 0}], nil}
    ]

    for {{before, write}, n} <- Enum.with_index(phases) do
      peer = start_peer!(dir, first: n == 0)
      assert eval(peer, read()) == before, "before phase #{n}"
      if write, do: halt_after!(peer, write), else: :peer.stop(peer)
    end
  end

  test "a value that is not a boolean raises" do
    assert_raise ArgumentError, ~r/:durable_writes is true or false, got: "yes"/, fn ->
      Mnesia.Config.new(durable_writes: "yes", path: "./mnesia.unused")
    end
  end

  # A VM with the code of this one, a repository started with
  # durable_writes: true on `dir`, and its table, made by the first.
  defp start_peer!(dir, first: first) do
    {:ok, peer, _node} =
      :peer.start(%{
        connection: :standard_io,
        args: Enum.flat_map(:code.get_path(), &[~c"-pa", &1])
      })

    # Code.eval_quoted/2 needs the application :elixir started: on Elixir
    # 1.15, CI's lowest job, a peer has not, and its table :elixir_config
    # does not exist.
    {:ok, _} = :peer.call(peer, :application, :ensure_all_started, [:elixir])

    eval(
      peer,
      quote do
        {:ok, _} = Application.ensure_all_started(:ecto_sql)
        Logger.configure(level: :error)
        Code.compile_string(unquote(@modules))
        options = %{path: unquote(dir)}
        if unquote(first), do: :ok = Mnesia.storage_up(options)

        # The process of this call ends with it, and would take the
        # repository along.
        {:ok, repo} =
          Repo.start_link(path: unquote(dir), durable_writes: true)

        Process.unlink(repo)

        if unquote(first) do
          Ecto.Migrator.run(
            Repo,
            [{1, CreatePosts}],
            :up,
            all: true,
            log: false
          )
        end

        :ok
      end
    )

    peer
  end

  defp read do
    quote do
      import Ecto.Query

      Repo.all(from(p in Post, select: {p.title, p.views}, order_by: p.title))
    end
  end

  # The write, then a halt of the VM sent as soon as it returns, without
  # stopping its applications: what was not on disc then is lost.
  defp halt_after!(peer, write) do
    ref = Process.monitor(peer)
    eval(peer, write)
    :peer.cast(peer, :erlang, :halt, [])
    assert_receive {:DOWN, ^ref, :process, ^peer, _}, 10_000
  end

  defp eval(peer, quoted) do
    {value, _binding} = :peer.call(peer, Code, :eval_quoted, [quoted], 30_000)
    value
  end
end
