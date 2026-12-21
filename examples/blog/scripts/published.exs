# Run with `mix run scripts/published.exs` after scripts/insert_posts.exs and
# the rest of the migrations: the posts written before the column was added
# read its default.
import Ecto.Query, only: [from: 2]

case Blog.Repo.all(from(p in Blog.Post, select: {p.title, p.published}, order_by: p.title)) do
  [{"Before", false}, {"Published?", false}] -> IO.puts("The posts read published: false.")
  posts -> Mix.raise("expected two posts with published: false, got #{inspect(posts)}")
end
