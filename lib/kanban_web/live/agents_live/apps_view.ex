defmodule KanbanWeb.AgentsLive.AppsView do
  @moduledoc """
  What the mobile apps receive for the agent of `/agents/live/:agent_key` (W3175),
  for the "As the apps see it" section of that page's live agent panel.

  It is built by the functions the API uses, so the panel and the apps can
  never drift:

    * the entry is `KanbanWeb.API.Me.AgentJSON.agent/2` over
      `Kanban.Agents.list_agents_for_app/2`, the roster `GET /api/me/agents`
      renders, matched by name and owner id (`{name, owner_key}`), never by
      name alone;
    * `agents_working` is `Kanban.Decisions.agents_working/1`, the decisions
      summary's count;
    * the plan check is `Kanban.Agents.AppAgents.check_plan/2`, the one the
      controller answers with.

  What the API answers depends on the device, so the entry is the one the viewer's most
  recently used signed-in device gets (`Kanban.Devices.latest_app/1`): in its language, with
  its "today", and with the agent's state as text when its app version needs that
  (`Kanban.Devices.AppPolicy.agent_text?/1`). A viewer with no such device gets the entry of
  the released app, in the language and the time zone of the page. `app` says which of the
  two it is, and the app version: nothing else of a device is in the result.

  The result is shown only in the panel: it is never logged or flashed.
  """

  alias Kanban.Accounts.Scope
  alias Kanban.Agents
  alias Kanban.Agents.AppAgents
  alias Kanban.Decisions
  alias Kanban.Devices
  alias KanbanWeb.API.Me.AgentJSON

  # The version of the apps in the stores. Change it when a new one is released.
  @released_version "1.0.0"

  @typedoc "Whose entry it is, with the app version; a device may not have reported one."
  @type app :: {:device, String.t() | nil} | {:released, String.t()}

  @type result ::
          {:ok, %{entry: map(), agents_working: non_neg_integer(), app: app()}}
          | :plan_locked
          | :no_entry

  @doc """
  The live agent panel's section key for this view: the view is loaded only while
  that section is expanded.
  """
  @spec section() :: String.t()
  def section, do: "apps"

  @doc """
  The apps' view of the agent `{name, owner_key}` for the viewer in `scope`:

    * `{:ok, %{entry: entry, agents_working: count, app: app}}` when the apps list it;
    * `:plan_locked` when the viewer's plan lacks `:mobile_app`, so the API
      would refuse;
    * `:no_entry` when the apps would not list the agent: a dormant agent, an
      agent only on boards the plan does not unlock, or one the viewer cannot
      see.

  Options: `:timezone`, the zone a viewer with no device has the roster's "today" counts
  taken in (default `"Etc/UTC"`).
  """
  @spec load(Scope.t() | nil, {String.t(), String.t()}, keyword()) :: result()
  def load(scope, {name, owner_key}, opts \\ []) do
    with :ok <- check_plan(scope),
         {app, device} = app(scope, opts[:timezone]),
         {:ok, agent} <- find_agent(scope, name, owner_key, device.time_zone) do
      {:ok,
       %{
         entry: AgentJSON.agent(agent, AgentJSON.reader(device)),
         agents_working: Decisions.agents_working(scope),
         app: app
       }}
    end
  end

  defp app(scope, timezone) do
    case Devices.latest_app(scope) do
      nil -> {{:released, @released_version}, released_app(scope, timezone)}
      device -> {{:device, device.app_version}, device}
    end
  end

  defp released_app(scope, timezone) do
    %{
      platform: :ios,
      app_version: @released_version,
      locale: Gettext.get_locale(KanbanWeb.Gettext),
      time_zone: timezone,
      user_id: user_id(scope)
    }
  end

  defp user_id(%Scope{user: %{id: id}}), do: id
  defp user_id(_scope), do: nil

  defp check_plan(scope) do
    case AppAgents.check_plan(scope, surface: :live_view) do
      :ok -> :ok
      {:error, {:plan_required, :mobile_app}} -> :plan_locked
    end
  end

  defp find_agent(scope, name, owner_key, timezone) do
    %{agents: agents} = Agents.list_agents_for_app(scope, timezone: timezone)

    case Enum.find(agents, &(&1.name == name and &1.owner_key == owner_key)) do
      nil -> :no_entry
      agent -> {:ok, agent}
    end
  end
end
