defmodule Kanban.Tasks.TaskComment do
  use Ecto.Schema
  import Ecto.Changeset

  alias Kanban.ChangesetText

  @type t :: %__MODULE__{}

  @content_max_length 10_000
  @agent_name_max_length 255

  schema "task_comments" do
    field :content, :string
    field :author_agent_name, :string
    field :edited_at, :utc_datetime
    field :mentioned_user_ids, {:array, :integer}, default: []

    # Set by Kanban.Tasks.Comments on a successful create or update: the
    # members this write newly mentions (on create, every stored id; on an
    # edit, the ids that were not mentioned before). Never persisted, never cast.
    field :newly_mentioned_user_ids, {:array, :integer}, virtual: true, default: []

    belongs_to :task, Kanban.Tasks.Task
    belongs_to :author, Kanban.Accounts.User, foreign_key: :author_user_id
    has_many :attachments, Kanban.Attachments.TaskAttachment, foreign_key: :comment_id

    timestamps()
  end

  @doc """
  Maximum number of codepoints a comment's `content` may hold.
  """
  def content_max_length, do: @content_max_length

  @doc """
  D111: `:task_id` is NOT cast from `attrs` — it is set server-side on the struct
  (`%TaskComment{task_id: task.id}`) by the caller. This makes the comment's
  authorship-of-scope structurally un-forgeable: a client-supplied `task_id` can
  never redirect a comment to a task on another board, even if a future caller
  forgets to overwrite it. `validate_required` still asserts the struct carries a
  `task_id`.

  The same rule covers authorship: `:author_user_id`, `:author_agent_name`,
  `:mentioned_user_ids` and the virtual `:newly_mentioned_user_ids` are
  server-set fields that are never cast (they live on the struct, or for
  `:author_agent_name` come through `put_author_agent_name/2`), so a client
  cannot post a comment impersonating another user or agent, or mention
  someone the server did not resolve. `:content` is capped at `content_max_length/0`
  codepoints (so a run of combining marks cannot store megabytes), may not
  contain a NUL character or invalid UTF-8 (`Kanban.ChangesetText`, keeping
  this endpoint's "is invalid" message), and is blank when it holds only
  whitespace and invisible format characters.
  """
  def changeset(task_comment, attrs) do
    task_comment
    |> cast(attrs, [:content])
    |> ChangesetText.validate_storable([:content], message: "is invalid")
    |> validate_required([:content, :task_id])
    |> validate_length(:content, max: @content_max_length, count: :codepoints)
    |> ChangesetText.validate_visible([:content])
    |> foreign_key_constraint(:task_id)
    |> foreign_key_constraint(:author_user_id)
  end

  @doc """
  `true` when two texts of a comment are the same. A browser sends a textarea's
  line breaks as CRLF, so those count as plain line breaks.
  """
  def same_text?(one, other), do: plain_breaks(one) == plain_breaks(other)

  defp plain_breaks(text) when is_binary(text), do: String.replace(text, "\r\n", "\n")
  defp plain_breaks(_no_text), do: ""

  @doc """
  Puts the server-resolved `author_agent_name` on a create changeset and
  checks it fits the column (at most #{@agent_name_max_length} characters), so
  an over-long name is a changeset error rather than a database error. The
  value comes from the server's attribution step, never from `attrs`.
  """
  def put_author_agent_name(changeset, agent_name) do
    changeset
    |> put_change(:author_agent_name, agent_name)
    |> ChangesetText.validate_storable([:author_agent_name], message: "is invalid")
    |> validate_length(:author_agent_name, max: @agent_name_max_length, count: :codepoints)
    |> ChangesetText.validate_visible([:author_agent_name])
  end
end
