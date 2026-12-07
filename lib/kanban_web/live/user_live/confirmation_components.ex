defmodule KanbanWeb.UserLive.ConfirmationComponents do
  @moduledoc """
  The pieces of the account confirmation page's getting-started list
  (`KanbanWeb.UserLive.Confirmation`): the numbered step, the guide link, the
  per-agent plugin picker and the copy button.

  They live apart from the LiveView so it stays small. Every colour is a
  theme token, so the list reads the same in light and dark mode.
  """
  use KanbanWeb, :html

  alias KanbanWeb.OnboardingPlugins

  # A code block: sunken so it stands out from the step card it sits in.
  @code_style "flex: 1; min-width: 0; padding: 7px 10px; border-radius: 6px; " <>
                "background: var(--surface-sunken); border: 1px solid var(--line); " <>
                "color: var(--ink); font-family: var(--font-mono); font-size: 11px; " <>
                "line-height: 1.55; white-space: pre-wrap; word-break: break-word;"

  @doc "The inline style of a command or prompt code block."
  def code_style, do: @code_style

  attr :number, :string, required: true
  attr :title, :string, required: true
  # `rich` steps render their body in a block-level <div> instead of the default
  # <p>, so a step can hold block content (e.g. the tab picker's buttons/panels)
  # without producing invalid HTML. Text-only steps keep the default <p>.
  attr :rich, :boolean, default: false
  attr :first, :boolean, default: false
  slot :inner_block, required: true

  @doc "One numbered step of the getting-started list."
  def onboarding_step(assigns) do
    ~H"""
    <li style={"display: flex; gap: 14px; padding: 16px 18px;" <> if(@first, do: "", else: " border-top: 1px solid var(--line);")}>
      <span
        aria-hidden="true"
        style="width: 26px; height: 26px; border-radius: 50%; background: var(--stride-orange-soft); box-shadow: inset 0 0 0 1px var(--line); color: var(--stride-orange-ink); font-family: var(--font-mono); font-size: 11.5px; font-weight: 600; display: inline-flex; align-items: center; justify-content: center; flex-shrink: 0;"
      >
        {@number}
      </span>
      <div style="flex: 1; min-width: 0; padding-top: 3px;">
        <div style="font-size: 13.5px; font-weight: 600; color: var(--ink); letter-spacing: -0.01em;">
          {@title}
        </div>
        <div
          :if={@rich}
          style="margin: 4px 0 0; font-size: 12.5px; line-height: 1.55; color: var(--ink-3); text-wrap: pretty;"
        >
          {render_slot(@inner_block)}
        </div>
        <p
          :if={!@rich}
          style="margin: 4px 0 0; font-size: 12.5px; line-height: 1.55; color: var(--ink-3); text-wrap: pretty;"
        >
          {render_slot(@inner_block)}
        </p>
      </div>
    </li>
    """
  end

  attr :href, :string, required: true
  attr :rest, :global
  slot :inner_block, required: true

  @doc "A guide link under a step, opened in a new tab, on its own line."
  def guide_link(assigns) do
    ~H"""
    <.link
      href={@href}
      target="_blank"
      rel="noopener noreferrer"
      style="display: flex; width: fit-content; align-items: center; gap: 4px; margin-top: 8px; color: var(--ink); font-weight: 500; text-decoration: underline; text-decoration-color: var(--line-strong); text-underline-offset: 3px;"
      {@rest}
    >
      {render_slot(@inner_block)} <span aria-hidden="true" style="color: var(--ink-3);">↗</span>
    </.link>
    """
  end

  # Segmented per-agent picker for the "Install the Stride plugin" step. The
  # agent list, install commands, and links come from KanbanWeb.OnboardingPlugins
  # (the single source of truth) — never inline the agent data here. Tab state
  # lives in the `selected_agent` assign and is driven by the "select_agent"
  # handle_event; only the selected agent's panel is rendered. Agent labels are
  # brand names rendered verbatim (not gettext'd); the per-plugin `note` field is
  # deliberately NOT rendered — the human-facing helper text is derived from the
  # structured flags with literal gettext strings so every string is extractable
  # and translated in all locales.
  attr :selected_agent, :string, required: true

  @doc "The per-agent install picker of the plugin step."
  def agent_plugin_picker(assigns) do
    assigns =
      assigns
      |> assign(:agent, OnboardingPlugins.get(assigns.selected_agent))
      |> assign(:code_style, @code_style)

    ~H"""
    <div style="margin-top: 10px;">
      <div
        role="tablist"
        aria-label={gettext("Coding agents")}
        style="display: flex; flex-wrap: wrap; gap: 6px;"
      >
        <button
          :for={agent <- OnboardingPlugins.agents()}
          type="button"
          role="tab"
          id={"agent-tab-#{agent.key}"}
          aria-selected={to_string(@selected_agent == agent.key)}
          {if @selected_agent == agent.key, do: %{"aria-controls" => "agent-panel-#{agent.key}"}, else: %{}}
          phx-click="select_agent"
          phx-value-agent={agent.key}
          style={tab_style(@selected_agent == agent.key)}
        >
          {agent.label}
        </button>
      </div>

      <div
        :if={@agent}
        role="tabpanel"
        id={"agent-panel-#{@agent.key}"}
        aria-labelledby={"agent-tab-#{@agent.key}"}
        style="margin-top: 12px; display: flex; flex-direction: column; gap: 14px;"
      >
        <div>
          <.section_label>{gettext("Workflow plugin")}</.section_label>
          <div style="display: flex; flex-direction: column; gap: 8px;">
            <div :for={{step, index} <- Enum.with_index(@agent.workflow_steps)}>
              <div
                :if={length(@agent.workflow_steps) > 1}
                style="font-size: 11.5px; color: var(--ink-3); margin-bottom: 4px; text-wrap: pretty;"
              >
                {step.title}
              </div>
              <span style="display: flex; gap: 8px; align-items: flex-start;">
                <code
                  id={"workflow-command-#{@agent.key}-#{index}"}
                  style={@code_style}
                >{step.command}</code>
                <.copy_button
                  id={"workflow-copy-#{@agent.key}-#{index}"}
                  target={"workflow-command-#{@agent.key}-#{index}"}
                />
              </span>
            </div>
          </div>
          <div style="margin-top: 6px; font-size: 11.5px; color: var(--ink-3); text-wrap: pretty;">
            <.link
              href={@agent.workflow_url}
              target="_blank"
              rel="noopener noreferrer"
              style="color: var(--ink); text-decoration: underline; text-decoration-color: var(--line-strong); text-underline-offset: 3px;"
            >
              {if @agent.uses_marketplace,
                do: gettext("View in the marketplace"),
                else: gettext("View the plugin repository")}
            </.link>
            <span>
              · {if @agent.uses_marketplace,
                do: gettext("Installs through the Stride marketplace."),
                else: gettext("Installs from its own repository — no marketplace.")}
            </span>
          </div>
        </div>

        <div :if={@agent.ideation_command}>
          <.section_label>{gettext("Ideation plugin (recommended)")}</.section_label>
          <span style="display: flex; gap: 8px; align-items: flex-start;">
            <code id={"ideation-command-#{@agent.key}"} style={@code_style}>{@agent.ideation_command}</code>
            <.copy_button
              id={"ideation-copy-#{@agent.key}"}
              target={"ideation-command-#{@agent.key}"}
            />
          </span>
          <div style="margin-top: 6px; font-size: 11.5px; color: var(--ink-3); text-wrap: pretty;">
            <.link
              href={@agent.ideation_url}
              target="_blank"
              rel="noopener noreferrer"
              style="color: var(--ink); text-decoration: underline; text-decoration-color: var(--line-strong); text-underline-offset: 3px;"
            >
              {gettext("View the ideation plugin")}
            </.link>
          </div>
        </div>

        <p
          :if={is_nil(@agent.ideation_command)}
          style="margin: 0; font-size: 11.5px; color: var(--ink-3);"
        >
          {gettext("No separate ideation plugin yet.")}
        </p>
      </div>
    </div>
    """
  end

  slot :inner_block, required: true

  defp section_label(assigns) do
    ~H"""
    <div style="font-family: var(--font-mono); font-size: 10px; text-transform: uppercase; letter-spacing: 0.06em; color: var(--ink-3); margin-bottom: 6px;">
      {render_slot(@inner_block)}
    </div>
    """
  end

  # Pill style for a picker tab; selected tabs invert to the ink/surface pair to
  # match the page's primary affordance. Only theme tokens (no literal colors) so
  # the picker stays correct in light and dark mode.
  @doc false
  def tab_style(selected?) do
    base =
      "padding: 5px 12px; border-radius: 999px; font-size: 12px; font-weight: 500; " <>
        "font-family: inherit; cursor: pointer; transition: background-color 120ms ease, color 120ms ease;"

    if selected? do
      base <> " background: var(--ink); color: var(--surface); border: 1px solid var(--ink);"
    else
      base <>
        " background: var(--surface-2); color: var(--ink-2); border: 1px solid var(--line);"
    end
  end

  # Copy button reused for the prompt and the picker's command blocks. It
  # copies the visible text of the element whose id is `target` through the
  # app-wide stride:copy handler (assets/js/copy_to_clipboard.js), as the
  # webhook signing secret does, and shows "Copied!" only once the browser has
  # accepted the text, or a failure message when the clipboard is missing or
  # refuses. No inline event handler: the nonce-based script-src refuses those
  # (D497). The status ids derive from `id`, so several buttons on one page each
  # show their own status.
  attr :id, :string, required: true
  attr :target, :string, required: true, doc: "id of the element whose text is copied"

  @doc "A button that copies the text of the element with id `target` to the clipboard."
  def copy_button(assigns) do
    ~H"""
    <span style="display: inline-flex; flex-direction: column; align-items: flex-end; gap: 4px; flex-shrink: 0; max-width: 180px;">
      <button
        id={@id}
        type="button"
        phx-click={
          JS.dispatch("stride:copy",
            to: "#" <> @target,
            detail: %{copied: @id <> "-copied", failed: @id <> "-failed"}
          )
        }
        style="padding: 7px 12px; border-radius: 6px; border: none; background: var(--ink); color: var(--surface); font-size: 12px; font-weight: 500; cursor: pointer; white-space: nowrap;"
      >
        {gettext("Copy")}
      </button>
      <span
        id={@id <> "-copied"}
        role="status"
        style="display: none; font-size: 11.5px; color: var(--ink-2); text-align: right;"
      >
        {gettext("Copied!")}
      </span>
      <span
        id={@id <> "-failed"}
        role="status"
        style="display: none; font-size: 11.5px; color: var(--st-blocked); text-align: right; text-wrap: pretty;"
      >
        {gettext("Couldn't copy it. Select the text and copy it yourself.")}
      </span>
    </span>
    """
  end
end
