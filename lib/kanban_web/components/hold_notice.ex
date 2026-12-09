defmodule KanbanWeb.HoldNotice do
  @moduledoc """
  The one sentence, lock icon and refusal flash every screen shows for a
  Delete that a legal hold turns off
  (`docs/plans/RETENTION-AND-LEGAL-HOLD-DESIGN.md` §10.3, §10.4).

  Members are told only that deleting is turned off by their Organization,
  never the matter, the reason or the hold (D3), so nothing here takes a hold.
  A disabled Delete is cosmetic: the contexts still refuse, and each caller
  shows `refusal_message/0` for `{:error, :legal_hold}`.
  """
  use Phoenix.Component
  use Gettext, backend: KanbanWeb.Gettext

  import KanbanWeb.CoreComponents, only: [icon: 1]

  @doc "The sentence shown beside every disabled Delete on a held board."
  @spec sentence() :: String.t()
  def sentence, do: gettext("Deleting is turned off on this board by your Organization.")

  @doc "The flash for a delete the server refused because the board is held."
  @spec refusal_message() :: String.t()
  def refusal_message,
    do:
      gettext("This can't be deleted: deleting is turned off on this board by your Organization.")

  @doc """
  The hold sentence with its lock icon, as a line on a page whose rows are
  too narrow for it (the board, the Archive page): the visible sentence the
  rows' compact `disabled_delete/1` controls stand for.
  """
  attr :id, :string, default: "hold-notice"

  def page_notice(assigns) do
    assigns = assign(assigns, :sentence, sentence())

    ~H"""
    <p
      id={@id}
      data-hold-notice
      role="status"
      class="inline-flex items-center gap-1.5 text-xs"
      style="color: var(--ink-2); margin: 0;"
    >
      <.icon name="hero-lock-closed" class="h-3.5 w-3.5" />
      {@sentence}
    </p>
    """
  end

  @doc """
  A disabled Delete: the lock icon and the hold sentence, visible beside the
  control rather than only in a tooltip. `compact` hides the sentence
  visually where a row has no room for it, keeping it for screen readers and
  as the title; use it only on a page that also renders `page_notice/1`.
  """
  attr :id, :string, default: nil
  attr :label, :string, required: true, doc: "the action, e.g. \"Delete task\""
  attr :compact, :boolean, default: false
  attr :class, :string, default: nil

  def disabled_delete(assigns) do
    assigns = assign(assigns, :sentence, sentence())

    ~H"""
    <span
      id={@id}
      data-hold-disabled-delete
      class={["inline-flex items-center gap-1.5", @class]}
      title={@sentence}
    >
      <button
        type="button"
        disabled
        aria-disabled="true"
        aria-label={@label}
        class="inline-flex items-center justify-center min-h-11 min-w-11 md:min-h-0 md:min-w-0 p-1 rounded cursor-not-allowed"
        style="color: var(--ink-3);"
      >
        <.icon name="hero-lock-closed" class="h-3.5 w-3.5" />
      </button>
      <span
        data-hold-sentence
        class={["text-xs", @compact && "sr-only"]}
        style="color: var(--ink-2);"
      >
        {@sentence}
      </span>
    </span>
    """
  end
end
