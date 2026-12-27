defmodule KanbanWeb.AgentsLive.AppsView do
  @moduledoc """
  What the mobile apps receive for the agent of `/agents/live/:agent_key` (W3175),
  for the "As the apps see it" section of that page's live agent panel.

  It is built by the functions the API uses, so the panel and the apps can
  never drift:

    * the entry is `KanbanWeb.API.Me.AgentJSON.agent/1` over
      `Kanban.Agents.list_agents_for_app/2`, the roster `GET /api/me/agents`
      renders, matched by name and owner id (`{name, owner_key}`), never by
      name alone;
    * `agents_working` is `Kanban.Decisions.agents_working/1`, the decisions
      summary's count;
    * the plan check is `Kanban.Agents.AppAgents.check_plan/2`, the one the
      controller answers with.

  The roster's "today" counts are taken in the viewer's time zone here; the
  API takes them in the device's, so the two agree whenever the device and the
  browser share a zone.

  An app older than `Kanban.Devices.AppPolicy.live_agents_versions/0` gets the agent's
  state in front of the current task's title, a text when it has no task in Doing, and
  `working` for an agent between tasks. That depends on the device, so here are the plain
  values.

  The result is shown only in the panel: it is never logged or flashed.
  """

  alias Kanban.Accounts.Scope
  alias Kanban.Agents
  alias Kanban.Agents.AppAgents
  alias Kanban.Decisions
  alias KanbanWeb.API.Me.AgentJSON

  @type result ::
          {:ok, %{entry: map(), agents_working: non_neg_integer()}}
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

    * `{:ok, %{entry: entry, agents_working: count}}` when the apps list it;
    * `:plan_locked` when the viewer's plan lacks `:mobile_app`, so the API
      would refuse;
    * `:no_entry` when the apps would not list the agent: a dormant agent, an
      agent only on boards the plan does not unlock, or one the viewer cannot
      see.

  Options: `:timezone`, the zone the roster's "today" counts are taken in
  (default `"Etc/UTC"`).
  """
  @spec load(Scope.t() | nil, {String.t(), String.t()}, keyword()) :: result()
  def load(scope, {name, owner_key}, opts \\ []) do
    with :ok <- check_plan(scope),
         {:ok, agent} <- find_agent(scope, name, owner_key, opts) do
      {:ok, %{entry: AgentJSON.agent(agent), agents_working: Decisions.agents_working(scope)}}
    end
  end

  defp check_plan(scope) do
    case AppAgents.check_plan(scope, surface: :live_view) do
      :ok -> :ok
      {:error, {:plan_required, :mobile_app}} -> :plan_locked
    end
  end

  defp find_agent(scope, name, owner_key, opts) do
    %{agents: agents} = Agents.list_agents_for_app(scope, timezone: opts[:timezone])

    case Enum.find(agents, &(&1.name == name and &1.owner_key == owner_key)) do
      nil -> :no_entry
      agent -> {:ok, agent}
    end
  end
end
