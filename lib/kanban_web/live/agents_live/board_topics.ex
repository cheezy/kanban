defmodule KanbanWeb.AgentsLive.BoardTopics do
  @moduledoc """
  The board topics that `/agents` (`KanbanWeb.AgentsLive`) follows: `"agents:ID"` and
  `"board:ID"` for each board the viewer can see.

  A task change broadcasts to `"agents:ID"`, so only a change on one of the viewer's
  boards reaches the page (D125). `"board:ID"` brings
  `{Kanban.Boards, :members_changed, board_id}`, the signal of a lost or deleted board,
  the changes to a goal whose after-goal step was tried or to the Up next card, the edits
  that change what the page shows of a held or finished task
  (`KanbanWeb.AgentsLive.ShownEdits`), and those of the open comment thread.
  """

  alias Kanban.Accounts.User
  alias Kanban.Boards
  alias Kanban.Boards.Board

  @prefixes ["agents", "board"]

  @doc """
  Reads the boards `user` can see now, moves the calling process's subscriptions from
  those of the boards in `current` to theirs, and returns them.

  A board's own topic tells that it was lost, so a loss between the read and the
  subscription is told to nobody. Each time a board's topics are new, the boards are
  therefore read again, until a read brings no new one (D521). Every later loss
  arrives as a message.
  """
  @spec follow(User.t(), [Board.t()]) :: [Board.t()]
  def follow(user, current) do
    wanted = Boards.list_boards(user)
    current |> missing_from(wanted) |> each_topic(&Phoenix.PubSub.unsubscribe/2)

    case missing_from(wanted, current) do
      [] ->
        wanted

      gained ->
        each_topic(gained, &Phoenix.PubSub.subscribe/2)
        follow(user, wanted)
    end
  end

  @doc "The boards of `boards` that `others` lacks."
  @spec missing_from([Board.t()], [Board.t()]) :: [Board.t()]
  def missing_from(boards, others) do
    ids = MapSet.new(others, & &1.id)
    Enum.reject(boards, &MapSet.member?(ids, &1.id))
  end

  @doc """
  Whether `boards` and `others`, two reads by one viewer, hold the same boards with the
  same access to each, in any order.
  """
  @spec same_access?([Board.t()], [Board.t()]) :: boolean()
  def same_access?(boards, others), do: access(boards) == access(others)

  defp access(boards), do: Map.new(boards, &{&1.id, &1.user_access})

  defp each_topic(boards, fun) do
    for board <- boards, prefix <- @prefixes, do: fun.(Kanban.PubSub, "#{prefix}:#{board.id}")
    :ok
  end
end
