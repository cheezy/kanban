defmodule KanbanWeb.Blog.Authors do
  @moduledoc """
  The people who write blog posts (W2950), keyed by the id a post names in
  its `author` front matter key.

  Every post must name an author listed here; `KanbanWeb.Blog` fails the
  build otherwise. Only public profile details belong here, never an email
  address.

  Each author has a one-line `bio` and may have a longer `about` (W2960):
  markdown rendered to `about_html` at compile time by the same escaping
  renderer as the posts, shown on the author's page at `/blog/authors/:id`.
  `KanbanWeb.Blog.Authors.Check` fails the build on a link that is not
  `https://` or an avatar missing from `priv/static/images/blog/authors`.
  """

  alias KanbanWeb.Blog.Authors.Check

  @type link :: %{label: String.t(), url: String.t()}
  @type author :: %{
          id: String.t(),
          name: String.t(),
          bio: String.t(),
          avatar: String.t(),
          links: [link()],
          about: String.t() | nil,
          about_html: String.t() | nil
        }

  @avatar_root Path.expand("../../../priv/static/images/blog/authors", __DIR__)

  @entries [
    %{
      id: "cheezy",
      name: "Jeff \"Cheezy\" Morgan",
      bio: "Software Developer, Continuous Delivery and AI Coach",
      avatar: "/images/blog/authors/cheezy.jpg",
      links: [
        %{label: "LinkedIn", url: "https://www.linkedin.com/in/jeffmorgan5/"},
        %{label: "GitHub", url: "https://github.com/cheezy"}
      ],
      about: """
      Hello, I'm Jeff "Cheezy" Morgan and yes Cheezy is a nickname given to me a
      long time ago. This blog is where I share ideas and experiences I have as I
      work with teams delivering software and as I build my own applications.
      Hopefully you find some value in the things I write.
      """
    }
  ]

  for author <- @entries do
    @external_resource Path.join(@avatar_root, Path.basename(author.avatar))
  end

  @authors Check.build!(@entries, @avatar_root)

  @by_id Map.new(@authors, &{&1.id, &1})

  @doc """
  Every author, in list order.
  """
  @spec all() :: [author()]
  def all, do: @authors

  @doc """
  Looks an author up by id. Any other value is `:error`.
  """
  @spec fetch(String.t()) :: {:ok, author()} | :error
  def fetch(id), do: Map.fetch(@by_id, id)
end
