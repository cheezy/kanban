defmodule KanbanWeb.ImportLive.RewriteActions do
  @moduledoc """
  **Rebuild bundle** and **Discard draft** on the run page's list of rewrites
  (`KanbanWeb.ImportLive.RewriteList`): the two buttons of a row, and what
  pressing one does.

  Rebuild bundle (`Kanban.Imports.rebuild_rewrite/3`) is offered on a row that
  says **Rebuild needed**, Discard draft (`Kanban.Imports.discard_draft/3`) on
  a drafted one, both only while the run takes them
  (`t:Kanban.Imports.Rewrites.view/0`, `rebuildable` and `discardable`). A
  button carries the version of the draft and bundle its row showed
  (`KanbanWeb.ImportLive.RewriteMessages.version/1`), so a press that arrives
  after the row changed does nothing but say so, and both functions check the
  role and the rewrite again.

  `press/5` returns what the page is to do, for
  `KanbanWeb.ImportLive.Show`, which owns the socket.
  """
  use KanbanWeb, :html

  alias Kanban.Accounts.Scope
  alias Kanban.Imports
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrites
  alias Kanban.Imports.Run
  alias KanbanWeb.ImportLive.RewriteMessages

  @typedoc """
  What the page is to do: show a message and the run as it is now, the same
  for a rewrite (its id) that changed under the press and may be gone, leave
  for the Imports page with a message or without, or leave because imports
  are hidden from this person.
  """
  @type outcome ::
          {:show, :info | :error, String.t()}
          | {:changed, integer(), String.t()}
          | {:leave, String.t() | nil}
          | :hidden

  @doc "The buttons `rewrite` has now; nothing when it has none."
  attr :rewrite, :map, required: true
  attr :name, :string, required: true, doc: "the rewrite's name, for the confirmations"

  def buttons(assigns) do
    ~H"""
    <.button
      :if={@rewrite.rebuildable}
      type="button"
      id={"rebuild-rewrite-#{@rewrite.id}"}
      phx-click="rebuild_rewrite"
      phx-value-rewrite={@rewrite.id}
      phx-value-version={RewriteMessages.version(@rewrite)}
      phx-disable-with={gettext("Starting…")}
      data-confirm={rebuild_question(@rewrite, @name)}
    >
      {gettext("Rebuild bundle")}
    </.button>
    <.button
      :if={@rewrite.discardable}
      type="button"
      id={"discard-draft-#{@rewrite.id}"}
      phx-click="discard_draft"
      phx-value-rewrite={@rewrite.id}
      phx-value-version={RewriteMessages.version(@rewrite)}
      phx-disable-with={gettext("Discarding…")}
      data-confirm={
        gettext(
          "Discard the draft of %{name}? The draft and everything marked on it while reviewing are deleted. The agent can then draft it again.",
          name: @name
        )
      }
    >
      {gettext("Discard draft")}
    </.button>
    """
  end

  # A pending rewrite has nothing to lose by it, so it is not asked about.
  defp rebuild_question(%{status: :drafted}, name) do
    gettext(
      "Rebuild the bundle of %{name}? The draft is kept, but if the issues read differently with the new mapping, every one must be ticked again.",
      name: name
    )
  end

  defp rebuild_question(_pending, _name), do: nil

  @doc """
  Does what the button of `event` ("rebuild_rewrite" or "discard_draft") says
  to the rewrite `params` name, one of the `rewrites` the page shows of `run`.
  `:ignore` for one that is not among them.
  """
  @spec press(String.t(), map(), Scope.t(), Run.t(), [Rewrites.view()]) :: outcome() | :ignore
  def press(event, params, scope, %Run{} = run, rewrites) do
    case shown(rewrites, params["rewrite"]) do
      nil ->
        :ignore

      rewrite ->
        event |> act(params["version"], scope, run, rewrite) |> outcome(event, rewrite.id)
    end
  end

  defp act(event, version, scope, run, rewrite) do
    if offered?(event, rewrite) and version == RewriteMessages.version(rewrite),
      do: run_action(event, scope, seen(rewrite, run)),
      else: {:error, :stale}
  end

  defp shown(rewrites, id), do: Enum.find(rewrites, &(to_string(&1.id) == id))

  defp offered?("rebuild_rewrite", rewrite), do: rewrite.rebuildable
  defp offered?("discard_draft", rewrite), do: rewrite.discardable

  # The rewrite as the page shows it: the version both functions compare with
  # the one stored.
  defp seen(rewrite, run) do
    %Rewrite{
      id: rewrite.id,
      run_id: run.id,
      run: run,
      status: rewrite.status,
      draft_sha256: rewrite.draft_sha256,
      bundle_sha256: rewrite.bundle_sha256
    }
  end

  defp run_action("rebuild_rewrite", scope, seen),
    do: Imports.rebuild_rewrite(scope, seen, surface: :live_view)

  defp run_action("discard_draft", scope, seen),
    do: Imports.discard_draft(scope, seen, surface: :live_view)

  defp outcome({:error, reason}, _event, id) when reason in [:stale, :invalid_transition] do
    {:changed, id,
     gettext("This rewrite changed since you opened the page. It is shown as it is now.")}
  end

  defp outcome(result, event, _id), do: outcome(result, event)

  defp outcome({:ok, _rewrite}, "rebuild_rewrite") do
    {:show, :info,
     gettext("The bundle is being built again. This page updates when it is ready.")}
  end

  defp outcome({:ok, _rewrite}, "discard_draft"),
    do: {:show, :info, gettext("Draft discarded. The agent can draft this rewrite again.")}

  defp outcome({:error, reason}, _event)
       when reason in [:group_missing, :undecodable, :nothing_to_rewrite],
       do: {:show, :error, not_rebuilt(reason)}

  defp outcome({:error, :forbidden}, "rebuild_rewrite"),
    do: {:leave, gettext("Only an org-admin can rebuild a bundle.")}

  defp outcome({:error, :forbidden}, "discard_draft"),
    do: {:leave, gettext("Only an org-admin can discard a draft.")}

  defp outcome({:error, {:plan_required, :imports}}, _event), do: {:leave, nil}

  # The flag is off, the user is gone or disabled, or the workspace is out
  # of reach.
  defp outcome({:error, _hidden}, _event), do: :hidden

  defp not_rebuilt(:group_missing) do
    gettext(
      "The bundle cannot be built again, because Stride no longer has the issues it fetched for it. The bundle it has still works."
    )
  end

  defp not_rebuilt(:undecodable) do
    gettext(
      "The bundle cannot be built again, because Stride cannot read one of the issues it fetched for it. The bundle it has still works."
    )
  end

  defp not_rebuilt(:nothing_to_rewrite) do
    gettext(
      "The bundle was not built again: with the current mapping, none of its issues needs a rewrite. The bundle it has still works, or leave the rewrite in Jira."
    )
  end
end
