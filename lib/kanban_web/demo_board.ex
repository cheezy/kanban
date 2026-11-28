defmodule KanbanWeb.DemoBoard do
  @moduledoc """
  The sample board and move script behind the public `/demo` replay
  (`KanbanWeb.DemoBoardLive`).

  Everything here is static: there is no database, no real board and no
  real user. The board is a map of column atoms to card identifiers, and
  the script is an ordered list of moves, each made by a named agent and
  reporting the result of the hook that move runs.

  The story starts on an empty board (`initial_board/0`) under the intro
  message. When the intro goes, `upload/1` puts the work the product owner
  brainstormed with the Stride Ideation plugin into Backlog
  (`uploaded_board/0`): the goal G20 and its six tasks. `advance/1` then
  The team then marks the tasks that need a human review
  (`mark_for_review/1`) and moves the work to Ready (`promote/1`).
  `advance/1` then applies the moves: two agents claim the tasks, the two
  with no review go from Doing to Done, the two that need one pause in
  Review until the product owner accepts them, and the last two follow.
  After the last move every card is in Done and the board holds.

  The goal is placed by the rule a real board uses: it sits in the leftmost
  column that holds one of its children, and in Done once they all are, so
  it changes column in the same move as the child that drives it.
  `goals/1` gives the goals strip its progress.

  The data holds no display text, only atoms and identifiers. Card titles,
  column names and event sentences are translated at render time by the
  functions below, so a visitor sees them in their own locale. Agent names
  are product names and hook names are the `.stride.md` section names, so
  neither is translated.

  `docs/demo-board.md` explains how to change the script.
  """
  use Gettext, backend: KanbanWeb.Gettext

  @columns [:backlog, :ready, :doing, :review, :done]

  # The actors who make moves. Each agent works for a developer, named
  # beside it in the activity feed; Alex, the product owner, accepts the
  # reviewed tasks. The developer names are made up, never real accounts.
  @agents %{
    claude: %{kind: :agent, name: "Claude", palette: "agent-claude", developer: "Priya"},
    codex: %{kind: :agent, name: "Codex", palette: "agent-codex", developer: "Marco"},
    alex: %{kind: :human, name: "Alex", palette: "human-blue"}
  }

  # The product owner who wrote the cards. A made-up first name, never a
  # real account.
  @author %{kind: :human, name: "Alex", palette: "human-blue"}

  @cards %{
    "W21" => %{type: :work, priority: :high, key_files: 3, acceptance: 4, files_changed: 4},
    "W22" => %{type: :work, priority: :medium, key_files: 2, acceptance: 3, files_changed: 3},
    "W23" => %{type: :work, priority: :medium, key_files: 2, acceptance: 3, files_changed: 2},
    "W24" => %{type: :work, priority: :low, key_files: 2, acceptance: 3, files_changed: 3},
    "W25" => %{type: :work, priority: :medium, key_files: 1, acceptance: 3, files_changed: 2},
    "W26" => %{type: :work, priority: :low, key_files: 1, acceptance: 2, files_changed: 1}
  }

  # The goal cards, each with its children. A goal is a card on the board
  # like any other, but no move names it: `apply_step/2` places it after
  # every move.
  @goals %{
    "G20" => %{priority: :high, children: ["W21", "W22", "W23", "W24", "W25", "W26"]}
  }

  # The violet goal palette `KanbanWeb.GoalCard` and `KanbanWeb.GoalsStrip`
  # default to, shared by the goal chip on each child card.
  @goal_color "var(--stride-violet)"
  @goal_ink "var(--stride-violet-ink)"

  # The board under the intro message, before the product owner's upload.
  @initial_board %{
    columns: %{backlog: [], ready: [], doing: [], review: [], done: []},
    agents: %{},
    needs_review: []
  }

  # The board once the intro goes: the goal and its six tasks in Backlog.
  @uploaded_board %{
    columns: %{
      backlog: ["G20", "W21", "W22", "W23", "W24", "W25", "W26"],
      ready: [],
      doing: [],
      review: [],
      done: []
    },
    agents: %{},
    needs_review: []
  }

  # The tasks the team marks as needing a human review once it has looked
  # the Backlog over: the third and the fifth.
  @needs_review ["W23", "W25"]

  # Each move: who acts on which card, what kind of move it is, the column
  # the card ends in, and the hook the move runs with its result. A move may
  # also name story messages (`DemoBoardLive.message_text/1`) to show one
  # after another as it lands, and `hold: true` keeps the card in Review for
  # the review pause before the next move; the replay waits while either is
  # running.
  #
  # Two agents, Claude and Codex, take the tasks in order, W21 to W26, in
  # turn. The first claim brings up a message about the before_doing hook,
  # and the second claim three messages about the checks that run before
  # W21, the first task to finish, moves to Done. W21, W22, W24 and W26 need
  # no human review, so they go from Doing straight to Done. W23 and W25 need
  # one, so they pause in Review (the first brings up the review message)
  # until Alex accepts them. The goal ends in Done with its last task, which
  # brings up a message about the after_goal commands.
  @script [
    %{
      card: "W21",
      agent: :claude,
      event: :claim,
      to: :doing,
      hook: "before_doing",
      result: :passed,
      messages: [:before_doing]
    },
    %{
      card: "W22",
      agent: :codex,
      event: :claim,
      to: :doing,
      hook: "before_doing",
      result: :passed,
      # Shown before W21, the first task to finish, moves to Done.
      messages: [:after_doing, :exploratory_testing, :security_review]
    },
    %{
      card: "W21",
      agent: :claude,
      event: :finish,
      to: :done,
      hook: "after_doing",
      result: :passed
    },
    %{
      card: "W22",
      agent: :codex,
      event: :finish,
      to: :done,
      hook: "after_doing",
      result: :passed
    },
    %{
      card: "W23",
      agent: :claude,
      event: :claim,
      to: :doing,
      hook: "before_doing",
      result: :passed
    },
    %{
      card: "W24",
      agent: :codex,
      event: :claim,
      to: :doing,
      hook: "before_doing",
      result: :passed
    },
    %{
      card: "W23",
      agent: :claude,
      event: :submit,
      to: :review,
      hook: "after_doing",
      result: :passed,
      messages: [:review_waits],
      hold: true
    },
    %{
      card: "W24",
      agent: :codex,
      event: :finish,
      to: :done,
      hook: "after_doing",
      result: :passed
    },
    %{
      card: "W23",
      agent: :alex,
      event: :accept,
      to: :done,
      hook: "after_review",
      result: :passed
    },
    %{
      card: "W25",
      agent: :claude,
      event: :claim,
      to: :doing,
      hook: "before_doing",
      result: :passed
    },
    %{
      card: "W26",
      agent: :codex,
      event: :claim,
      to: :doing,
      hook: "before_doing",
      result: :passed
    },
    %{
      card: "W25",
      agent: :claude,
      event: :submit,
      to: :review,
      hook: "after_doing",
      result: :passed,
      hold: true
    },
    %{
      card: "W25",
      agent: :alex,
      event: :accept,
      to: :done,
      hook: "after_review",
      result: :passed
    },
    %{
      card: "W26",
      agent: :codex,
      event: :finish,
      to: :done,
      hook: "after_doing",
      result: :passed,
      # The goal is finished with its last task.
      messages: [:after_goal]
    }
  ]

  # How many applied moves the activity feed keeps.
  @feed_length 4

  @typedoc "A column of the sample board."
  @type column :: :backlog | :ready | :doing | :review | :done

  @typedoc "The board: card identifiers per column, and which agent holds each card."
  @type board :: %{
          columns: %{column() => [String.t()]},
          agents: %{String.t() => atom()},
          needs_review: [String.t()]
        }

  @typedoc "The replay: the index of the next move, the board, and the moves applied so far."
  @type replay :: %{index: non_neg_integer(), board: board(), events: [map()]}

  @doc "The columns of the sample board, in board order."
  @spec columns() :: [column()]
  def columns, do: @columns

  @doc "The ordered list of moves the replay makes."
  @spec script() :: [map()]
  def script, do: @script

  @doc "Whether the replay has made every move of the script."
  @spec finished?(replay()) :: boolean()
  def finished?(%{index: index}), do: index >= length(@script)

  @doc "The empty board under the intro message, before the upload."
  @spec initial_board() :: board()
  def initial_board, do: @initial_board

  @doc "The board once the product owner's goal and tasks are in Backlog."
  @spec uploaded_board() :: board()
  def uploaded_board, do: @uploaded_board

  @doc "The replay before the upload: an empty board and an empty feed."
  @spec new() :: replay()
  def new, do: %{index: 0, board: initial_board(), events: []}

  @doc """
  The replay just after the product owner's upload, ready for its first
  move: the goal and its tasks in Backlog, and an empty feed.
  """
  @spec upload(replay()) :: replay()
  def upload(_replay), do: %{index: 0, board: uploaded_board(), events: []}

  @doc """
  The replay after the team's Backlog review: the tasks it decided need a
  human review (the third and fifth) carry the review pill.
  """
  @spec mark_for_review(replay()) :: replay()
  def mark_for_review(%{board: board} = replay),
    do: %{replay | board: %{board | needs_review: @needs_review}}

  @doc """
  The replay once the team moves the reviewed work to Ready, where agents can
  claim it: every card in Backlog, the goal first, moves to Ready in the same
  order. The review pills stay.
  """
  @spec promote(replay()) :: replay()
  def promote(%{board: board} = replay),
    do: %{replay | board: %{board | columns: promoted(board.columns)}}

  defp promoted(%{backlog: backlog, ready: ready} = columns),
    do: %{columns | backlog: [], ready: backlog ++ ready}

  @doc """
  Applies the next move of the script. After the last move the replay holds
  the board as it is: it does not start again.
  """
  @spec advance(replay()) :: replay()
  def advance(%{index: index} = replay) when index >= length(@script), do: replay

  def advance(%{index: index, board: board, events: events}) do
    step = Enum.at(@script, index)

    %{
      index: index + 1,
      board: apply_step(board, step),
      events: Enum.take([step | events], @feed_length)
    }
  end

  @doc """
  Moves the step's card to the step's column and records the step's agent
  against it. A step whose column is the one the card is already in (a
  failing hook) leaves the card where it is.

  Then it places every goal in the column `goal_column/2` picks. Every column
  keeps its cards in board order (`card_order/0`): the goal first, then the
  tasks W21 to W26, however they arrived.
  """
  @spec apply_step(board(), map()) :: board()
  def apply_step(%{columns: columns, agents: agents} = board, %{card: card, agent: agent, to: to}) do
    columns = columns |> move_card(card, to) |> place_goals()
    %{board | columns: columns, agents: record_agent(agents, card, agent)}
  end

  # A card keeps the agent that did its work: a person accepting it in
  # Review does not become its completer.
  defp record_agent(agents, card, actor) do
    case agent(actor) do
      %{kind: :agent} -> Map.put(agents, card, actor)
      _person -> agents
    end
  end

  defp place_goals(columns) do
    @goals
    |> Map.keys()
    |> Enum.reduce(columns, &move_card(&2, &1, goal_column(&2, &1)))
  end

  defp move_card(columns, card, to) do
    if card in Map.fetch!(columns, to) do
      columns
    else
      columns
      |> Map.new(fn {column, cards} -> {column, List.delete(cards, card)} end)
      |> Map.update!(to, &Enum.sort_by([card | &1], fn id -> card_position(id) end))
    end
  end

  @doc "The order cards keep within a column: the goal, then W21 to W26."
  @spec card_order() :: [String.t()]
  def card_order, do: @uploaded_board.columns.backlog

  defp card_position(card), do: Enum.find_index(card_order(), &(&1 == card))

  @doc """
  The column a goal belongs in, given where its children are: the leftmost
  column that holds one of them. Done is the last column, so that is Done
  once every child is done. A real board places a goal by the same rule.
  """
  @spec goal_column(%{column() => [String.t()]}, String.t()) :: column()
  def goal_column(columns, goal) do
    goal
    |> children()
    |> Enum.map(&column_of(columns, &1))
    |> Enum.min_by(&column_position/1)
  end

  @doc """
  How many of a goal's children sit in each column, plus their total, in the
  `:flow` shape `KanbanWeb.GoalsStrip` and `KanbanWeb.SegmentedProgressBar`
  read.
  """
  @spec goal_flow(board(), String.t()) :: %{atom() => non_neg_integer()}
  def goal_flow(%{columns: columns}, goal) do
    children = children(goal)
    counts = children |> Enum.map(&column_of(columns, &1)) |> Enum.frequencies()

    @columns
    |> Map.new(&{&1, Map.get(counts, &1, 0)})
    |> Map.put(:total, length(children))
  end

  @doc """
  The goals for the strip above the columns, as the maps
  `KanbanWeb.GoalsStrip.goals_strip/1` renders. Only goals on the board are
  listed, so the strip is empty before the upload. Each is marked promoted,
  so the strip shows no "unpromoted" badge.
  """
  @spec goals(board()) :: [map()]
  def goals(%{columns: columns} = board) do
    for goal <- @goals |> Map.keys() |> Enum.sort(), column_of(columns, goal) do
      %{
        identifier: goal,
        name: card_title(goal),
        color: @goal_color,
        ink: @goal_ink,
        flow: goal_flow(board, goal),
        promoted: true
      }
    end
  end

  defp children(goal), do: @goals |> Map.fetch!(goal) |> Map.fetch!(:children)

  defp column_of(columns, card) do
    Enum.find_value(@columns, &(card in Map.fetch!(columns, &1) && &1))
  end

  defp column_position(column), do: Enum.find_index(@columns, &(&1 == column))

  defp goal_of(card) do
    Enum.find_value(@goals, fn {goal, %{children: children}} -> card in children && goal end)
  end

  @doc """
  The cards in a column, as the maps `KanbanWeb.TaskCard.task_card/1`
  renders. The agent appears as the claimant while the card is in Doing and
  as the one who completed it in Review and Done. A goal carries its
  children's progress, and a child carries the chip of its goal.
  """
  @spec cards_in(board(), column()) :: [map()]
  def cards_in(%{columns: columns, agents: agents} = board, column) do
    columns
    |> Map.fetch!(column)
    |> Enum.map(&card(board, &1, column, agent(Map.get(agents, &1))))
  end

  defp card(board, identifier, _column, _agent) when is_map_key(@goals, identifier) do
    flow = goal_flow(board, identifier)

    %{
      identifier: identifier,
      type: :goal,
      priority: @goals |> Map.fetch!(identifier) |> Map.fetch!(:priority),
      title: card_title(identifier),
      author: @author,
      children: Map.take(flow, [:done, :review, :doing, :ready, :total]),
      promoted: true
    }
  end

  defp card(board, identifier, column, agent) do
    data = Map.fetch!(@cards, identifier)

    %{
      identifier: identifier,
      type: data.type,
      priority: data.priority,
      title: card_title(identifier),
      author: @author,
      claimed_by: if(column == :doing, do: agent),
      completed_by: if(column in [:review, :done], do: agent),
      key_files_count: data.key_files,
      acceptance_count: data.acceptance,
      files_changed_count: if(column in [:review, :done], do: data.files_changed),
      goal: goal_chip(goal_of(identifier)),
      needs_review: identifier in board.needs_review
    }
  end

  defp goal_chip(nil), do: nil

  defp goal_chip(goal),
    do: %{identifier: goal, short: card_title(goal), color: @goal_color, ink: @goal_ink}

  @doc "The avatar map for an agent key, or `nil` for none."
  @spec agent(atom() | nil) :: map() | nil
  def agent(nil), do: nil
  def agent(key), do: Map.fetch!(@agents, key)

  @doc """
  The number of task cards in a column, which a column header shows. A goal
  card is left out, as a real board counts only work tasks and defects.
  """
  @spec task_count(board(), column()) :: non_neg_integer()
  def task_count(%{columns: columns}, column),
    do: columns |> Map.fetch!(column) |> Enum.count(&(not is_map_key(@goals, &1)))

  @doc """
  The translated name of a column. The names have their own `demo column`
  context, so each locale can give the five columns five distinct names.
  """
  @spec column_name(column()) :: String.t()
  def column_name(:backlog), do: pgettext("demo column", "Backlog")
  def column_name(:ready), do: pgettext("demo column", "Ready")
  def column_name(:doing), do: pgettext("demo column", "Doing")
  def column_name(:review), do: pgettext("demo column", "Review")
  def column_name(:done), do: pgettext("demo column", "Done")

  @doc "The translated title of a sample card."
  @spec card_title(String.t()) :: String.t()
  def card_title("G20"), do: gettext("Send board updates to Slack")
  def card_title("W21"), do: gettext("Add a Slack webhook setting to each board")
  def card_title("W22"), do: gettext("Post to Slack when an agent claims a task")
  def card_title("W23"), do: gettext("Post to Slack when a task reaches Review")
  def card_title("W24"), do: gettext("Let members mute Slack alerts for a board")
  def card_title("W25"), do: gettext("Retry Slack posts that fail to send")
  def card_title("W26"), do: gettext("Document the Slack alerts for board owners")

  @doc "The translated sentence the activity feed shows for a move."
  @spec describe(map()) :: String.t()
  def describe(%{event: event, card: card, agent: agent}) do
    bindings = [agent: actor_label(agent), card: card]

    case event do
      :claim -> claimed(bindings)
      :submit -> submitted(bindings)
      :finish -> finished(bindings)
      :accept -> accepted(bindings)
      :hook_failed -> hook_failed(bindings)
    end
  end

  @doc """
  How the activity feed names who made a move: "developer / agent" for an
  agent, and the person's name for a person.
  """
  @spec actor_label(atom()) :: String.t()
  def actor_label(key) do
    case agent(key) do
      %{kind: :agent, developer: developer, name: name} -> "#{developer} / #{name}"
      %{name: name} -> name
    end
  end

  # One function per sentence: gettext needs each msgid as a literal.
  defp claimed(bindings), do: gettext("%{agent} claimed %{card}", bindings)
  defp submitted(bindings), do: gettext("%{agent} sent %{card} to Review", bindings)
  defp finished(bindings), do: gettext("%{agent} moved %{card} to Done", bindings)
  defp accepted(bindings), do: gettext("%{agent} accepted %{card}", bindings)

  defp hook_failed(bindings),
    do: gettext("%{agent} hit a failing hook on %{card} and is fixing it", bindings)

  @doc "The translated label for a hook result."
  @spec result_label(:passed | :failed) :: String.t()
  def result_label(:passed), do: pgettext("hook result", "passed")
  def result_label(:failed), do: pgettext("hook result", "failed")
end
