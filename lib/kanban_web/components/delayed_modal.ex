defmodule KanbanWeb.DelayedModal do
  @moduledoc """
  The app's modal dialog: a fixed, full-viewport overlay with a centred panel.

  Render it in the `:modals` slot of `KanbanWeb.Layouts.app/1`, never in the
  page body (D498). The body renders inside the app shell's scrolling
  `<main>`, and iPad Safari draws the SideNav and the WinTop bar over a fixed
  overlay inside that scroller whatever its z-index, cutting off the modal's
  left side and its title. The slot renders after the sidebar and the main
  column, so the modal's `z-50` puts it above both. Flash toasts come later
  in the shell at the same z-index, so they still show above an open modal.
  Its root carries `data-delayed-modal`, which the tests use to check that no
  modal renders inside `<main>`.

  However it closes, the keyboard focus goes back to what opened it, once, when
  the server removes it. `on_cancel` must therefore lead to its removal.
  """
  use Phoenix.Component
  use Gettext, backend: KanbanWeb.Gettext

  import KanbanWeb.CoreComponents, only: [show_modal: 1, hide_modal: 1, conceal_modal: 2]

  alias Phoenix.LiveView.JS

  attr :id, :string, required: true

  attr :label, :string,
    required: true,
    doc: "The dialog's accessible name, read out when it opens (usually its visible title)."

  attr :show, :boolean, default: false
  attr :on_cancel, JS, default: %JS{}

  attr :server_cancel, :boolean,
    default: false,
    doc:
      "When true, the close button and Escape only run `on_cancel`; the dialog stays until the server removes it, so the server can ask first."

  attr :opening, :any,
    default: nil,
    doc:
      "A value that changes each time the modal is opened, such as the board's `:modal_opening`. It is added to the modal's DOM ids so a reopened modal is a new node rather than the one still closing (D482)."

  attr :max_width, :string,
    default: "max-w-3xl",
    doc: "Tailwind max-w-* class controlling the modal's maximum width."

  attr :padding, :string,
    default: "p-14",
    doc: "Tailwind padding class applied to the inner container."

  attr :mobile_fullscreen, :boolean,
    default: false,
    doc:
      "When true, the modal renders full-screen below the md breakpoint (no rounding, no outer padding, min-h-screen) and reverts to the centered max_width layout at md+."

  attr :close_on_click_away, :boolean,
    default: false,
    doc:
      "When true, a click outside the modal's container closes it, as the close button does. Off by default, so a click outside a form never throws away what was typed."

  slot :inner_block, required: true

  def delayed_modal(assigns) do
    assigns = assign(assigns, :id, dom_id(assigns.id, assigns.opening))

    ~H"""
    <div
      id={@id}
      phx-mounted={@show && show_modal(@id)}
      phx-remove={hide_modal(@id)}
      data-cancel={cancel_command(@on_cancel, @id, @server_cancel)}
      class="relative z-50 hidden"
      data-delayed-modal
      phx-hook={@close_on_click_away && "DelayedModalClickAway"}
    >
      <div
        id={"#{@id}-bg"}
        class="bg-base-200/90 fixed inset-0 transition-opacity"
        aria-hidden="true"
      />
      <div
        class="fixed inset-0 overflow-y-auto"
        aria-label={@label}
        role="dialog"
        aria-modal="true"
        tabindex="0"
      >
        <div class="flex min-h-full items-center justify-center">
          <div class={[
            "w-full",
            if(@mobile_fullscreen, do: md_max_width(@max_width), else: @max_width),
            if(@mobile_fullscreen,
              do: "p-0 md:p-6 lg:py-8",
              else: "p-4 sm:p-6 lg:py-8"
            )
          ]}>
            <div
              id={"#{@id}-container"}
              data-modal-container
              phx-window-keydown={JS.exec("data-cancel", to: "##{@id}")}
              phx-key="escape"
              class={
                [
                  # D48: ring-base-300 resolves to the sunken token (darker than the
                  # base-100 modal fill) so the modal edge vanished in dark. Add a
                  # visible raised edge in dark via base-content; light unchanged.
                  "shadow-base-300/20 ring-base-300/40 dark:ring-base-content/15 relative hidden bg-base-100 shadow-lg ring-1 transition",
                  if(@mobile_fullscreen,
                    do: "rounded-none md:rounded-2xl min-h-screen md:min-h-0",
                    else: "rounded-2xl"
                  ),
                  @padding
                ]
              }
            >
              <div class="absolute top-6 right-5">
                <button
                  phx-click={JS.exec("data-cancel", to: "##{@id}")}
                  type="button"
                  class="-m-3 flex-none p-3 text-[var(--ink-3)] hover:text-[var(--ink)]"
                  aria-label={gettext("Close")}
                >
                  <span class={["hero-x-mark-solid", "size-5"]} />
                </button>
              </div>
              <div id={"#{@id}-content"}>
                {render_slot(@inner_block)}
              </div>
            </div>
          </div>
        </div>
      </div>
    </div>
    """
  end

  # The dialog goes from the screen at once. The focus returns when the server has
  # removed it, which runs phx-remove: here too, it would return twice (D547).
  defp cancel_command(on_cancel, _id, true), do: on_cancel
  defp cancel_command(on_cancel, id, false), do: conceal_modal(on_cancel, id)

  @doc """
  The modal root's DOM id: `id` alone, or `id` and `opening` joined by `-`.

  A reopened modal needs ids the closing one does not have. Otherwise, when
  LiveView applies the closing patch and the reopening patch back to back,
  morphdom reuses the node whose `phx-remove` removal is pending, and that
  removal then deletes the reopened modal (D482).
  """
  def dom_id(id, nil), do: id
  def dom_id(id, opening), do: "#{id}-#{opening}"

  # Maps a `max-w-*` class to its `md:`-prefixed variant as literal strings so
  # Tailwind v4's `source(none)` static scanner picks them up. Add a new clause
  # when a new max_width value is introduced at a call site.
  defp md_max_width("max-w-sm"), do: "md:max-w-sm"
  defp md_max_width("max-w-md"), do: "md:max-w-md"
  defp md_max_width("max-w-lg"), do: "md:max-w-lg"
  defp md_max_width("max-w-xl"), do: "md:max-w-xl"
  defp md_max_width("max-w-2xl"), do: "md:max-w-2xl"
  defp md_max_width("max-w-3xl"), do: "md:max-w-3xl"
  defp md_max_width("max-w-4xl"), do: "md:max-w-4xl"
  defp md_max_width("max-w-5xl"), do: "md:max-w-5xl"
  defp md_max_width("max-w-6xl"), do: "md:max-w-6xl"
  defp md_max_width("max-w-7xl"), do: "md:max-w-7xl"
  defp md_max_width(other), do: other
end
