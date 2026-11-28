defmodule KanbanWeb.MarketingDemoBand do
  @moduledoc """
  The demo card in the home page hero (`KanbanWeb.MarketingComponents.marketing_hero/1`),
  which links to the public `/demo` replay (`KanbanWeb.DemoBoardLive`), so a
  visitor can watch agents work a board before signing up. It took the place
  of the hero's static mini board. Lives in its own module so
  `KanbanWeb.MarketingComponents` does not grow past the module-size
  guideline.

  The card, the badge and the small animated board are styled by the
  `.demo-band*` rules in `assets/css/app.css`, from theme tokens only, so
  both themes read and the animation stops under `prefers-reduced-motion`.

  Render inside the `.stride-marketing` CSS scope so the design tokens
  (`--ink`, `--ink-2`, `--line`, `--surface`, the `--st-*` status colours and
  the `--stride-*` brand colours) resolve.
  """
  use KanbanWeb, :html

  @doc """
  Renders the demo card: a badge, a heading, one sentence and a link to
  `/demo`, beside a small animated board in which one card travels from
  Ready to Done.
  """
  def marketing_demo_card(assigns) do
    ~H"""
    <div class="demo-band" data-demo-band>
      <div class="flex flex-col gap-3 min-w-0">
        <span class="demo-band-badge">
          <span class="demo-band-live" aria-hidden="true"></span>
          {gettext("Live demo board")}
        </span>
        <h2 class="demo-band-heading">{gettext("See agents work a board")}</h2>
        <p class="demo-band-lead">
          {gettext(
            "Watch a replay of agents claiming tasks, running their hooks and moving cards to Done. No account needed."
          )}
        </p>
        <.link navigate={~p"/demo"} class="demo-band-button" data-demo-link>
          <span class="demo-band-play" aria-hidden="true">
            <.icon name="hero-play-solid" class="w-3.5 h-3.5" />
          </span>
          {gettext("Watch a simulated demo")}
        </.link>
      </div>

      <%!-- Decorative: a small board in which one card, held by an agent,
              travels Ready, Doing, Review, Done. No text, so nothing to
              translate; hidden from assistive tech. --%>
      <div class="demo-band-board" aria-hidden="true" data-demo-band-board>
        <div :for={status <- ~w(ready doing review done)} class="demo-band-column">
          <span class={"demo-band-column-head demo-band-#{status}"}></span>
          <span class={"demo-band-card demo-band-#{status}"}></span>
          <span :if={status in ~w(ready done)} class={"demo-band-card demo-band-#{status}"}></span>
        </div>
        <span class="demo-band-mover">
          <span class="demo-band-mover-line"></span>
          <span class="demo-band-mover-line short"></span>
          <span class="demo-band-agent"></span>
        </span>
      </div>
    </div>
    """
  end
end
