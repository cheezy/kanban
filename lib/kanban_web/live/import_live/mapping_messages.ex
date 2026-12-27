defmodule KanbanWeb.ImportLive.MappingMessages do
  @moduledoc """
  The translated names and refusals of the Mapping page
  (`KanbanWeb.ImportLive.Mapping`). A Jira name in a message is untrusted text;
  HEEx escapes it.
  """
  use Gettext, backend: KanbanWeb.Gettext

  alias Kanban.Imports.Mapping
  alias Kanban.Imports.Mapping.Validation
  alias Kanban.Imports.People
  alias Kanban.Imports.People.Invites
  alias Kanban.Imports.Run
  alias Kanban.Tasks.CredentialShapes

  @doc """
  `reason/1` with every name that is in `hidden`, or looks like it holds a
  credential itself, replaced by `hidden_name/0`.
  """
  @spec reason(Validation.reason(), [String.t()]) :: String.t()
  def reason(reason, _hidden) when is_atom(reason), do: reason(reason)

  def reason(reason, hidden) when is_tuple(reason) and is_list(hidden) do
    reason
    |> Tuple.to_list()
    |> Enum.map(&shown_part(&1, hidden))
    |> List.to_tuple()
    |> reason()
  end

  defp shown_part(name, hidden) when is_binary(name),
    do: if(name in hidden or CredentialShapes.match?(name), do: hidden_name(), else: name)

  defp shown_part(code, _hidden), do: code

  @doc "What a sentence shows for a label whose name is hidden."
  @spec hidden_name() :: String.t()
  def hidden_name, do: gettext("(hidden)")

  @doc "Why `Kanban.Imports.save_mapping/5` refused a value."
  @spec reason(Validation.reason()) :: String.t()
  def reason({:ready_column, name}) do
    gettext(
      "%{name} cannot go to Ready: an agent could claim the work before anyone has looked at it. Choose Backlog instead.",
      name: name
    )
  end

  def reason({:unknown_column, name}),
    do: gettext("%{name} needs a column of the board.", name: name)

  def reason({:goal_not_allowed, name, :sub_task}) do
    gettext(
      "%{name} cannot become a goal: its issues are sub-tasks, and a goal cannot be inside another issue.",
      name: name
    )
  end

  def reason({:goal_not_allowed, name, :has_parent}) do
    gettext(
      "%{name} cannot become a goal: some of its issues are under an epic, and a goal cannot be inside a goal.",
      name: name
    )
  end

  def reason({:epic_not_goal, name}) do
    gettext("%{name} must stay a goal: it is a type of epic, and its issues hold other issues.",
      name: name
    )
  end

  def reason({:unknown_type, name}),
    do: gettext("%{name} needs a Stride type.", name: name)

  def reason({:unknown_priority, name}),
    do: gettext("%{name} needs a Stride priority.", name: name)

  def reason({:label_blank, name}), do: gettext("Give the label %{name} a name.", name: name)

  def reason({:label_too_long, name}) do
    gettext("The new name for %{name} is too long. Keep it to %{count} characters or fewer.",
      name: name,
      count: Mapping.label_max_length()
    )
  end

  def reason({:label_unstorable, name}),
    do: gettext("The new name for %{name} has characters that cannot be stored.", name: name)

  def reason({:label_color, name}),
    do: gettext("Choose a color for the label %{name}.", name: name)

  def reason({:label_merged, name}) do
    gettext("%{name} is merged into another label. Separate it before you change it.",
      name: name
    )
  end

  def reason({:label_taken, name, _other_key, other}) do
    gettext("%{name} cannot be called that: the label %{other} already is.",
      name: name,
      other: other
    )
  end

  def reason({:label_loop, name, other}) do
    gettext("%{name} cannot be merged into %{other}: that label is already merged into it.",
      name: name,
      other: other
    )
  end

  def reason({:label_target_gone, name, target}) do
    gettext(
      "The label %{name} is merged into %{target}, which this change removes. Separate it on the Labels tab first.",
      name: name,
      target: target
    )
  end

  def reason({:label_clash, name}) do
    gettext(
      "This change adds a label called %{name}, and another label already has that name. Rename that one on the Labels tab first.",
      name: name
    )
  end

  def reason(:unknown_value),
    do: gettext("This page no longer matches the import. Reload it and try again.")

  @doc "Why the mapping of a run with `status`, no longer or not yet `fetched`, cannot be changed."
  @spec read_only(Run.status()) :: String.t()
  def read_only(status) when status in [:draft, :fetching],
    do: gettext("The mapping can be changed once the fetch has finished.")

  def read_only(:cancelled),
    do: gettext("This import was cancelled, so its mapping can no longer be changed.")

  def read_only(:failed),
    do: gettext("This import failed, so its mapping can no longer be changed.")

  def read_only(_importing_or_after),
    do: gettext("Import has been pressed, so the mapping can no longer be changed.")

  @doc "The name of a board column."
  @spec column(String.t()) :: String.t()
  def column("Backlog"), do: gettext("Backlog")
  def column("Doing"), do: gettext("Doing")
  def column("Review"), do: gettext("Review")
  def column("Done"), do: gettext("Done")

  @doc "The name of a Stride type."
  @spec type(String.t()) :: String.t()
  def type("work"), do: gettext("Work")
  def type("defect"), do: gettext("Defect")
  def type("goal"), do: gettext("Goal")

  @doc "The name of a Stride priority."
  @spec priority(String.t()) :: String.t()
  def priority("low"), do: gettext("Low")
  def priority("medium"), do: gettext("Medium")
  def priority("high"), do: gettext("High")
  def priority("critical"), do: gettext("Critical")

  @doc "What Jira calls the kind of status, or nil when it did not say."
  @spec category(String.t() | nil) :: String.t() | nil
  def category("todo"), do: gettext("Not started in Jira")
  def category("in_progress"), do: gettext("In progress in Jira")
  def category("review"), do: gettext("In review in Jira")
  def category("done"), do: gettext("Done in Jira")
  def category(_unknown), do: nil

  @doc "Why a type offers no goal, or offers nothing else, or nil when it offers all."
  @spec type_note(Validation.type_rule()) :: String.t() | nil
  def type_note(:goal_only), do: gettext("Epics always become goals.")
  def type_note(:sub_task), do: gettext("Sub-tasks cannot become goals.")

  def type_note(:has_parent),
    do: gettext("Some of these issues are under an epic, so they cannot become goals.")

  def type_note(:any), do: nil

  @doc "How an issue refers to a person."
  @spec role(People.role()) :: String.t()
  def role(:assignee), do: gettext("Assignee")
  def role(:reporter), do: gettext("Reporter")
  def role(:commenter), do: gettext("Commented")
  def role(:actor), do: gettext("Changed an issue")

  @doc "Where a person who cannot be invited now stands."
  @spec person_state(Invites.state()) :: String.t()
  def person_state(:waiting), do: gettext("Waiting to be sent")
  def person_state(:invited), do: gettext("Invited")

  def person_state(:no_email),
    do: gettext("Jira hides this person's email address, so they cannot be invited.")

  def person_state(:bad_email), do: gettext("This is not a valid email address.")

  @doc "Why `Kanban.Imports.invite_person/4` invited nobody, for a reason the Mapping page shows."
  @spec not_invited(Invites.error()) :: String.t()
  def not_invited(:unknown_person),
    do: gettext("The import no longer names this person, so nobody was invited.")

  def not_invited(:already_matched), do: gettext("This person is matched already.")
  def not_invited(:already_invited), do: gettext("This address has an open invitation already.")

  def not_invited(:already_waiting),
    do: gettext("An invitation to this address is waiting to be sent.")

  def not_invited(:email_hidden), do: person_state(:no_email)
  def not_invited(:email_invalid), do: person_state(:bad_email)
  def not_invited(:forbidden), do: gettext("Only an org-admin can invite people.")

  def not_invited(reason) when reason in [:not_fetched, :stale],
    do: gettext("The import has moved on, so nobody was invited.")

  @doc "The same, when picks of the mapping that were not saved went with it."
  @spec not_invited_and_dropped() :: String.t()
  def not_invited_and_dropped do
    gettext(
      "The import has moved on, so nobody was invited. What you had not saved here was dropped."
    )
  end
end
