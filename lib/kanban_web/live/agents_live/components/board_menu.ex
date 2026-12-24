defmodule KanbanWeb.AgentsLive.Components.BoardMenu do
  @moduledoc """
  The board menu in the title row of `/agents`: every board the viewer can see, or
  all of them (W1383).

  Its form sends `filter_change`, which `KanbanWeb.AgentsLive` answers with a patch
  of the URL. The status is chosen with the pills
  (`KanbanWeb.AgentsLive.Components.StatusPills`), so a hidden `status` field keeps
  it when the board changes. It looks like the menus of `/metrics`: compact, with
  its own arrow, and in theme tokens only. Pure, no DB access.
  """
  use KanbanWeb, :html

  attr :boards, :list, required: true, doc: "the boards the viewer can see"
  attr :board_id, :integer, default: nil, doc: "the chosen board, nil for every board"
  attr :status, :atom, default: nil, doc: "the chosen status, which a change of board keeps"

  def board_menu(assigns) do
    ~H"""
    <div style="max-width: 100%;">
      <form
        id="agents-filter-form"
        phx-change="filter_change"
        style="display: flex; flex-wrap: wrap; align-items: center; margin: 0; max-width: 100%;"
      >
        <select
          id="agents-filter-board"
          name="board_id"
          aria-label={gettext("Board")}
          style={select_style()}
        >
          <option value="" selected={is_nil(@board_id)}>{gettext("All boards")}</option>
          <option :for={board <- @boards} value={board.id} selected={@board_id == board.id}>
            {board.name}
          </option>
        </select>
        <input type="hidden" name="status" value={@status || ""} />
      </form>
    </div>
    """
  end

  # A select is as wide as its longest option, so the max-width here, on the form
  # and on the block around it keeps a long board name inside a phone's width.
  defp select_style do
    [
      "appearance: none; -webkit-appearance: none; max-width: 100%;",
      "padding: 4px 26px 4px 10px; border-radius: 5px;",
      "font: inherit; font-size: 12px; font-weight: 500;",
      "color: var(--ink-2);",
      "background: var(--surface); border: 1px solid var(--line-input);",
      "background-image: linear-gradient(45deg, transparent 50%, var(--ink-3) 50%), linear-gradient(135deg, var(--ink-3) 50%, transparent 50%);",
      "background-position: calc(100% - 14px) center, calc(100% - 9px) center;",
      "background-size: 5px 5px, 5px 5px; background-repeat: no-repeat;",
      "cursor: pointer;"
    ]
  end
end
