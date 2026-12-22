defmodule KanbanWeb.AgentsLive.FollowActions do
  @moduledoc """
  The `toggle_follow` event of the live agent panel, for both pages that show
  it: `KanbanWeb.AgentsLive` and `KanbanWeb.AgentsLive.Live`.

  The event says only whether to follow (`"follow"`, `"true"` or `"false"`).
  The agent is the one of the panel the page holds, so a name sent with the
  event is ignored, and `Kanban.AgentFollows.follow/2` checks again that the
  viewer can see it. The panel is not read again: only its `following` flag
  changes. Each follow or unfollow emits `[:kanban, :agents_live, :action_taken]`.
  """
  use Gettext, backend: KanbanWeb.Gettext

  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView, only: [clear_flash: 2, put_flash: 3]

  alias Kanban.AgentFollows
  alias Kanban.Agents.LivePanel

  @doc """
  Handles `toggle_follow`. `:panel_key` names the assign that holds the panel;
  with no panel, or with neither value asked for, nothing happens.
  """
  def handle_event("toggle_follow", params, socket, panel_key: panel_key) do
    {:noreply, toggle(socket, panel_key, socket.assigns[panel_key], params["follow"])}
  end

  defp toggle(socket, panel_key, %{header: header} = panel, wanted)
       when wanted in ["true", "false"] do
    follow? = wanted == "true"
    result = write(follow?, socket.assigns.current_scope, {header.name, header.owner_key})
    emit(follow?, result)

    case result do
      :ok -> show(socket, panel_key, LivePanel.put_following(panel, follow?))
      {:error, reason} -> put_flash(socket, :error, refusal(reason))
    end
  end

  defp toggle(socket, _panel_key, _panel, _wanted), do: socket

  # An earlier refusal would contradict the button.
  defp show(socket, panel_key, panel) do
    socket
    |> clear_flash(:error)
    |> assign(panel_key, panel)
  end

  defp write(true, scope, identity), do: AgentFollows.follow(scope, identity)
  defp write(false, scope, identity), do: AgentFollows.unfollow(scope, identity)

  # Fixed values only: no name or id (design section 20).
  defp emit(follow?, result) do
    Kanban.Telemetry.emit([:kanban, :agents_live, :action_taken], %{count: 1}, %{
      action: if(follow?, do: :follow, else: :unfollow),
      result: if(result == :ok, do: :ok, else: :refused)
    })
  end

  defp refusal(:too_many_follows) do
    gettext("You can follow at most %{max} agents. Stop following one to follow another.",
      max: AgentFollows.max_follows()
    )
  end

  # Lost access, a released only task and a long silence all end here, so the
  # words claim none of them.
  defp refusal(:not_found),
    do: gettext("This agent has no activity you can see right now, so it was not followed.")
end
