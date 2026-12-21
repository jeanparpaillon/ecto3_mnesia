defmodule BlogTest do
  # There is no sandbox: the tests share the tables, so they run one at a
  # time (async: false), and each starts from empty tables.
  use ExUnit.Case, async: false

  import Ecto.Query, only: [from: 2]

  alias Blog.Comment
  alias Blog.Post
  alias Blog.Repo

  setup do
    # The comments go with their posts: on_delete: :delete_all.
    Repo.delete_all(Post)
    :ok
  end

  test "a post and its comments are inserted, read, updated and deleted" do
    {:ok, post} = %Post{} |> Post.changeset(%{title: "Hello", body: "On Mnesia"}) |> Repo.insert()

    for body <- ["First", "Second"] do
      {:ok, _} = %Comment{} |> Comment.changeset(%{body: body, post_id: post.id}) |> Repo.insert()
    end

    read = Repo.one!(from(p in Post, where: p.id == ^post.id, preload: :comments))
    assert read.title == "Hello"
    assert read.comments |> Enum.map(& &1.body) |> Enum.sort() == ["First", "Second"]

    {:ok, _} = post |> Post.changeset(%{title: "Hello again"}) |> Repo.update()
    assert %Post{id: id} = Repo.get_by!(Post, title: "Hello again")
    assert id == post.id

    {:ok, _} = Repo.delete(read)
    assert Repo.get(Post, post.id) == nil
  end

  test "deleting a post deletes its comments" do
    {:ok, post} = %Post{} |> Post.changeset(%{title: "Gone"}) |> Repo.insert()

    {:ok, _} =
      %Comment{} |> Comment.changeset(%{body: "With it", post_id: post.id}) |> Repo.insert()

    {:ok, _} = Repo.delete(post)
    assert Repo.all(from(c in Comment, where: c.post_id == ^post.id)) == []
  end

  test "a second post with the same title fails on its unique index" do
    {:ok, post} = %Post{} |> Post.changeset(%{title: "Once"}) |> Repo.insert()
    refute post.published

    assert {:error, changeset} = %Post{} |> Post.changeset(%{title: "Once"}) |> Repo.insert()
    assert {"has already been taken", _} = changeset.errors[:title]
  end

  test "a comment on a post that does not exist fails on its foreign key" do
    changeset = Comment.changeset(%Comment{}, %{body: "Lost", post_id: -1})

    assert {:error, changeset} = Repo.insert(changeset)
    assert {"does not exist", _} = changeset.errors[:post_id]
  end
end
