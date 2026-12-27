defmodule KanbanWeb.ImportLive.RewriteMessages do
  @moduledoc """
  The translated messages of the Rewrite page (`KanbanWeb.ImportLive.Rewrite`):
  what happened when the rewrite moved on while the page was open
  (`moved/3`), and why a sign-off, a note or a reason was refused. Also the
  version of the draft and bundle a page shows (`version/1`), which each
  action carries.

  Only fixed texts, numbers and a changeset's own messages are shown, never
  the agent's or Jira's values.
  """
  use Gettext, backend: KanbanWeb.Gettext

  import KanbanWeb.CoreComponents, only: [translate_error: 1]

  alias Kanban.Imports.Paths
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrites
  alias KanbanWeb.ImportLive.RunMessages

  @typedoc "A flash to show: its kind and its text."
  @type flash :: {:info | :error, String.t()}

  @doc """
  Which draft and bundle `rewrite`, or its row on the run page, holds, as one
  string for a button or a form to carry.
  """
  @spec version(Rewrite.t() | Rewrites.view()) :: String.t()
  def version(%{draft_sha256: draft, bundle_sha256: bundle}), do: "#{draft}:#{bundle}"

  @doc """
  What to say when the page showed `before` and the rewrite is now `now`
  (each a page of `Kanban.Imports.rewrite_page/3`), changed on another page,
  by the agent or by the job that builds bundles. Who did it is not said: it
  may be the same person in another tab. Nil when nothing the person may be
  acting on has changed. `leaving?` is whether the Leave in Jira dialog is
  open.
  """
  @spec moved(map(), map(), boolean()) :: flash() | nil
  def moved(%{status: status} = before, %{status: status} = now, _leaving?) do
    if status == :drafted and version(before.rewrite) != version(now.rewrite),
      do: changed(before.rewrite, now.rewrite)
  end

  def moved(_before, %{status: :preparing}, _leaving?), do: {:error, building()}

  def moved(%{status: :preparing} = before, %{status: status} = now, _leaving?)
      when status in [:pending, :drafted] do
    if kept_bundle?(before.rewrite, now.rewrite),
      do: {:error, RunMessages.bundle_kept()},
      else: {:info, ready(status)}
  end

  def moved(%{status: :drafted}, %{status: :pending}, _leaving?),
    do: {:error, gettext("This draft was sent back or discarded.")}

  def moved(_before, %{status: :drafted}, _leaving?), do: nil
  def moved(_before, _closed, true), do: {:error, RunMessages.leave_too_late()}
  def moved(_before, _closed, false), do: {:error, gettext("This rewrite was closed.")}

  # A rebuild that could build nothing leaves the bundle, and the mapping it
  # was built with, as they were.
  defp kept_bundle?(%Rewrite{bundle_sha256: sha256}, %Rewrite{bundle_sha256: sha256} = now)
       when is_binary(sha256) do
    %{status: status, bundle_mapping_version: version, run: %{mapping_version: run_version}} = now
    Rewrite.rebuild_needed?(status, version, run_version)
  end

  defp kept_bundle?(_before, _now), do: false

  defp ready(:drafted),
    do:
      gettext("The bundle is ready. Check the issues and what is uncovered before you sign off.")

  defp ready(:pending), do: gettext("The bundle is ready.")

  defp changed(%{draft_sha256: sha256}, %{draft_sha256: sha256}) do
    {:error,
     gettext("The bundle was built again. Check the issues and what is uncovered before you act.")}
  end

  defp changed(_before, _now), do: {:error, draft_changed()}

  @doc "Why nothing can be changed while the bundle is being built."
  @spec building() :: String.t()
  def building,
    do: gettext("The bundle is being built. Nothing can be changed here until it is ready.")

  @doc "Why an action on a draft that is no longer the one shown did nothing."
  @spec draft_changed() :: String.t()
  def draft_changed,
    do: gettext("This draft changed since you opened it. It is shown as it is now.")

  @doc "Why a note written for another version of the draft was not sent yet."
  @spec note_outdated() :: String.t()
  def note_outdated do
    gettext(
      "The draft changed after you wrote this note, so it was not sent. Read the draft as it is now, then send the note again."
    )
  end

  @doc "Why a note or a reason was refused."
  @spec text_error(:reason_required | :reason_too_long | :invalid_changes) :: String.t()
  def text_error(:reason_required), do: gettext("Say why.")

  def text_error(:reason_too_long),
    do: gettext("Keep it to %{count} characters or fewer.", count: Paths.reason_max())

  def text_error(:invalid_changes),
    do: gettext("This text cannot be saved. Remove any odd characters.")

  @doc "Why a sign-off was refused, when no single task is the reason."
  @spec refusal_text(atom()) :: String.t()
  def refusal_text(:not_signable),
    do: gettext("Tick every Jira issue and cover or drop every key before signing off.")

  def refusal_text(:unticked), do: gettext("Tick every Jira issue before signing off.")

  def refusal_text(:uncovered),
    do: gettext("Some Jira text is not covered. Cover or drop it before signing off.")

  def refusal_text(:nothing_to_write),
    do: gettext("Every task is left out, so there is nothing to sign off.")

  def refusal_text(:goal_missing),
    do: gettext("The goal this epic's tasks belong to is no longer on the board.")

  def refusal_text(:no_backlog_column),
    do: gettext("The board has no Backlog column to write the tasks to.")

  @doc """
  Why the task at `index` of the draft cannot be written: it cites only
  issues the bundle, built again since, no longer holds. With `:goal`, why the
  draft's goal cannot be: its epic is no longer there.
  """
  @spec issues_gone(non_neg_integer() | :goal) :: String.t()
  def issues_gone(:goal) do
    gettext(
      "The goal of this draft was written from a Jira epic that is no longer part of this rewrite. Send the draft back or discard it."
    )
  end

  def issues_gone(index) do
    gettext(
      "Task %{number} cites only Jira issues that are no longer part of this rewrite. Leave the task out, or send the draft back.",
      number: index + 1
    )
  end

  @doc """
  Why the task at `which`, an index of the draft or `:goal`, cannot be
  written, from its `changeset`.
  """
  @spec invalid_task(non_neg_integer() | :goal, Ecto.Changeset.t()) :: String.t()
  def invalid_task(which, changeset) do
    errors =
      changeset
      |> Ecto.Changeset.traverse_errors(&translate_error/1)
      |> Enum.map_join("; ", &field_errors/1)

    case which do
      index when is_integer(index) ->
        gettext("Task %{number} cannot be written: %{errors}", number: index + 1, errors: errors)

      _goal ->
        gettext("The goal cannot be written: %{errors}", errors: errors)
    end
  end

  # An embed's errors come back nested: name the field only.
  defp field_errors({field, [message | _rest] = messages}) when is_binary(message),
    do: "#{field}: #{Enum.join(messages, ", ")}"

  defp field_errors({field, _nested}), do: to_string(field)
end
