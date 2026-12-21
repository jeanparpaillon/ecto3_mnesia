defmodule BlogTest do
  # The tables are those `mix ecto.migrate` made, in another VM: this one
  # started after it, and its repository waited for them to be loaded.
  use ExUnit.Case

  import Ecto.Query, only: [from: 2]

  alias Blog.Comment
  alias Blog.Post
  alias Blog.Repo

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

    assert {2, _} = Repo.delete_all(from(c in Comment, where: c.post_id == ^post.id))
    {:ok, _} = Repo.delete(read)
    assert Repo.get(Post, post.id) == nil
  end

  test "a comment on a post that does not exist fails on its foreign key" do
    changeset = Comment.changeset(%Comment{}, %{body: "Lost", post_id: -1})

    assert {:error, changeset} = Repo.insert(changeset)
    assert {"does not exist", _} = changeset.errors[:post_id]
  end
end
