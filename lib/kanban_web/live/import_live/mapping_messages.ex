defmodule KanbanWeb.ImportLive.MappingMessages do
  @moduledoc """
  The translated names and refusals of the Mapping page
  (`KanbanWeb.ImportLive.Mapping`). A Jira name in a message is untrusted text;
  HEEx escapes it.
  """
  use Gettext, backend: KanbanWeb.Gettext

  alias Kanban.Imports.Mapping
  alias Kanban.Imports.Mapping.Validation
  alias Kanban.Imports.Run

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
end
