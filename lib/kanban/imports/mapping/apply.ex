defmodule Kanban.Imports.Mapping.Apply do
  @moduledoc """
  Applies a `Kanban.Imports.Mapping` to one `Kanban.Imports.Item`, without
  writing anything, so the preview shows exactly what an import would write
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 9 and 10).

  `apply/2` maps the item's status to a column and status, its type,
  priority, complexity and labels, then runs the result through
  `Kanban.Tasks.Task.changeset/2` and `Ecto.Changeset.apply_action/2`. It
  never inserts, and it never raises on what Jira sent:

    * a value the changeset refuses is kept as unmapped data under
      `"refused"`, a `:refused` warning names the field, and the default
      takes its place (a title too long is cut, one that cannot be stored
      becomes the issue key)
    * a column the mapping names that an import may not target, such as
      Ready, is refused the same way and the status's default column used
    * when even the defaults are refused, the result is `valid?: false` with
      an `:invalid` warning per error

  Warnings name the field and the rule, never the Jira value, so a warning
  can be shown without escaping concerns beyond the usual. Refused values
  that cannot be stored as text (a NUL byte, invalid UTF-8) are kept
  Base64-encoded.

  The result's `column` is a column name, which the writer resolves on the
  destination board; `attrs` are the validated task fields; `labels` are
  the label names and colours to set through `Kanban.Labels`, which the
  task changeset does not cast. Positions are the writer's: the `position`
  given to the changeset here is a placeholder. `archive` is always nil here:
  whether an issue closed without being done is archived depends on the whole
  run, so `Kanban.Imports.Mapping.Closed` sets it.
  """

  import Kernel, except: [apply: 2]

  alias Ecto.Changeset
  alias Kanban.ChangesetText
  alias Kanban.Imports.Item
  alias Kanban.Imports.Mapping
  alias Kanban.Imports.Mapping.Closed
  alias Kanban.Imports.Mapping.Completion
  alias Kanban.Imports.Mapping.Defaults
  alias Kanban.Imports.Text.Adf
  alias Kanban.Tasks.Task

  @attr_fields [
    :title,
    :description,
    :type,
    :priority,
    :complexity,
    :status,
    :completed_at,
    :needs_review,
    :review_status
  ]

  @title_max_length 255

  @defaulted_fields [:title, :type, :priority, :complexity, :status]

  @type warning_code ::
          :refused | :invalid | :status_unknown | :completed_at_repaired | :not_imported

  @type warning :: %{code: warning_code(), field: String.t() | nil, message: String.t()}

  @type label :: %{name: String.t(), color: String.t()}

  @type result :: %{
          external_id: String.t(),
          external_key: String.t(),
          skip?: boolean(),
          valid?: boolean(),
          column: String.t() | nil,
          attrs: %{atom() => term()},
          labels: [label()],
          archive: Closed.archive() | nil,
          warnings: [warning()],
          unmapped: %{String.t() => term()}
        }

  @doc """
  Maps `item` with `mapping` and validates the result against the task
  changeset, without inserting. See the module documentation for the shape
  of the result. An initiative is never a task (section 10.1), so it comes
  back with `skip?: true` and a `:not_imported` warning.
  """
  @spec apply(Item.t(), Mapping.t()) :: result()
  def apply(%Item{kind: :initiative} = item, %Mapping{}) do
    item
    |> draft()
    |> Map.put(:skip?, true)
    |> warn(:not_imported, nil, "an initiative is kept as unmapped data, not imported as a task")
    |> finish()
  end

  def apply(%Item{} = item, %Mapping{} = mapping) do
    item
    |> draft()
    |> map_item(item, mapping)
    |> validate(item, mapping)
    |> finish()
  end

  # -- building the draft ------------------------------------------------------

  # Labels come after the status, since the jira-status: label compares the
  # status's name with the column it landed in.
  defp map_item(draft, item, mapping) do
    draft
    |> put_status(item, mapping)
    |> put_text(item)
    |> put_choices(item, mapping)
    |> put_environment(item)
    |> put_completed_at(item, mapping)
    |> put_labels(item, mapping)
    |> put_unmapped(item)
  end

  defp draft(%Item{external_id: id, external_key: key}) do
    %{
      external_id: id,
      external_key: key,
      skip?: false,
      valid?: false,
      column: nil,
      attrs: %{},
      labels: [],
      archive: nil,
      warnings: [],
      unmapped: %{}
    }
  end

  defp put_status(draft, %Item{status: status} = item, %Mapping{statuses: statuses}) do
    category = category(status)
    default = Defaults.status_target(category)
    entry = status_entry(statuses, Defaults.status_key(status)) || default

    draft
    |> warn_unknown_status(category)
    |> put_column(entry["column"], default["column"])
    |> put_attr(:status, entry["status"] || default["status"])
    |> drop_goal_review(item)
  end

  # A goal's column follows its children, so its own status gives it no review
  # to wait for, in a column it may never be in.
  defp drop_goal_review(draft, %Item{kind: :epic}),
    do: %{draft | attrs: Map.drop(draft.attrs, [:needs_review, :review_status])}

  defp drop_goal_review(draft, _item), do: draft

  defp category(%{category: category}), do: category
  defp category(_status), do: nil

  defp status_entry(statuses, key) when is_map(statuses) and is_binary(key) do
    case Map.get(statuses, key) do
      %{} = entry -> entry
      _ -> nil
    end
  end

  defp status_entry(_statuses, _key), do: nil

  defp warn_unknown_status(draft, category) do
    if Defaults.category_string(category),
      do: draft,
      else: warn(draft, :status_unknown, "status", "status in no known category, put in Backlog")
  end

  defp put_column(draft, column, default) do
    if column in Mapping.columns() do
      set_column(draft, column)
    else
      draft
      |> refuse("column", column, "is not a column an import may write to; the default was used")
      |> set_column(default)
    end
  end

  # Review is the one column that carries review fields (section 10.3).
  defp set_column(draft, "Review" = column) do
    %{draft | column: column}
    |> put_attr(:needs_review, true)
    |> put_attr(:review_status, "pending")
  end

  defp set_column(draft, column) do
    %{draft | column: column, attrs: Map.drop(draft.attrs, [:needs_review, :review_status])}
  end

  defp put_text(draft, %Item{title: title, body: body}) do
    draft
    |> put_attr(:title, title)
    |> put_attr(:description, body)
  end

  defp put_choices(draft, %Item{} = item, %Mapping{} = mapping) do
    name = priority_name(item)

    draft
    |> put_attr(:type, type(item, lookup(mapping.types, item.source_type)))
    |> put_attr(:priority, lookup(mapping.priorities, name) || Defaults.priority_for(name))
    |> put_attr(:complexity, Defaults.complexity_for(item, mapping.complexity))
  end

  # Section 11.4 keeps the two levels: an epic is always a goal, and nothing
  # else is. A type mapped to goal has already given the issues that can be one
  # the kind of an epic (`Kanban.Imports.Mapping.Promotion`).
  defp type(%Item{kind: :epic} = item, _mapped), do: Defaults.type_for(item)
  defp type(%Item{} = item, mapped) when mapped in [nil, "goal"], do: Defaults.type_for(item)
  defp type(%Item{}, mapped), do: mapped

  defp priority_name(%Item{priority: %{name: name}}), do: name
  defp priority_name(%Item{}), do: nil

  defp lookup(table, key) when is_map(table) and is_binary(key) do
    case Map.get(table, key) do
      value when is_binary(value) -> value
      _ -> nil
    end
  end

  defp lookup(_table, _key), do: nil

  # A completed task needs completed_at (section 9.1); a time that is not
  # Jira's resolution date is reported.
  defp put_completed_at(%{attrs: %{status: "completed"}} = draft, %Item{} = item, mapping) do
    case Completion.completed_at(item, mapping) do
      {:resolved, at} ->
        put_attr(draft, :completed_at, at)

      {:repaired, at, message} ->
        draft
        |> put_attr(:completed_at, at)
        |> warn(:completed_at_repaired, "completed_at", message)

      nil ->
        draft
    end
  end

  defp put_completed_at(draft, _item, _mapping), do: draft

  # Section 9.2: a bug's environment becomes an Environment section of its
  # description; anyone else's is kept as unmapped data.
  defp put_environment(draft, %Item{fields: fields}) do
    case environment_text(fields) do
      "" -> draft
      text -> place_environment(draft, text)
    end
  end

  defp environment_text(%{"environment" => %{value: value}}),
    do: value |> Adf.to_text() |> String.trim()

  defp environment_text(_fields), do: ""

  defp place_environment(%{attrs: %{type: "defect"} = attrs} = draft, text),
    do: put_attr(draft, :description, add_section(attrs[:description], "Environment", text))

  defp place_environment(draft, text), do: put_unmapped(draft, "environment", safe(text))

  defp add_section(body, heading, text) when is_binary(body) and body != "",
    do: body <> "\n\n" <> add_section(nil, heading, text)

  defp add_section(_body, heading, text), do: "## #{heading}\n\n#{text}"

  defp put_labels(draft, %Item{} = item, %Mapping{labels: labels, label_rules: rules}) do
    {usable, refused} =
      item
      |> Defaults.label_names(rules, draft.column)
      |> Enum.reject(&blank?/1)
      |> Enum.split_with(&Defaults.usable_label?/1)

    draft
    |> Map.put(:labels, to_labels(usable, labels))
    |> refuse_labels(refused)
  end

  # Unique again once mapped: two Jira labels may be merged into one.
  defp to_labels(names, labels) do
    names
    |> Enum.uniq_by(&Mapping.label_key/1)
    |> Enum.map(&label(&1, labels))
    |> Enum.uniq_by(&Mapping.label_key(&1.name))
  end

  # Nothing to show, so nothing is lost: not reported as refused.
  defp blank?(name), do: String.valid?(name) and not ChangesetText.visible?(name)

  defp label(name, labels) do
    case labels do
      %{} -> labels |> Map.get(Mapping.label_key(name)) |> label_entry(name)
      _ -> label_entry(nil, name)
    end
  end

  defp label_entry(%{"name" => name, "color" => color}, _name)
       when is_binary(name) and is_binary(color),
       do: %{name: name, color: color}

  defp label_entry(_entry, name) do
    kept = name |> String.trim() |> Mapping.shorten_label()
    %{name: kept, color: Defaults.label_color(kept)}
  end

  defp refuse_labels(draft, []), do: draft

  defp refuse_labels(draft, names) do
    draft
    |> put_unmapped("refused_labels", Enum.map(names, &safe/1))
    |> warn(:refused, "labels", "a label holds characters that cannot be stored")
  end

  # Section 10.5 keeps the raw estimate; section 9.2 keeps the due date and a
  # closed sprint; section 13.2 reads the resolution.
  defp put_unmapped(draft, %Item{} = item) do
    [
      {"story_points", item.estimate},
      {"time_estimate_seconds", item.time_estimate_seconds},
      {"due_date", due_date(item.due_date)},
      {"closed_sprint", closed_sprint(item.sprint)},
      {"resolution", item.resolution}
    ]
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
    |> Enum.reduce(draft, fn {key, value}, acc -> put_unmapped(acc, key, safe(value)) end)
  end

  defp due_date(%Date{} = date), do: Date.to_iso8601(date)
  defp due_date(_date), do: nil

  defp closed_sprint(%{name: name, state: "closed"}), do: name
  defp closed_sprint(_sprint), do: nil

  # -- validating --------------------------------------------------------------

  defp validate(draft, %Item{} = item, mapping) do
    case check(draft.attrs) do
      {:ok, task} -> accept(draft, task)
      {:error, changeset} -> draft |> refuse_errors(changeset, item, mapping) |> revalidate()
    end
  end

  defp revalidate(draft) do
    case check(draft.attrs) do
      {:ok, task} -> accept(draft, task)
      {:error, changeset} -> reject(draft, changeset)
    end
  end

  defp check(attrs) do
    %Task{}
    |> Task.changeset(Map.put(attrs, :position, 0))
    |> Changeset.apply_action(:validate)
  end

  defp accept(draft, task), do: %{draft | valid?: true, attrs: Map.take(task, @attr_fields)}

  defp reject(draft, %Changeset{errors: errors}) do
    Enum.reduce(errors, draft, fn {field, error}, acc ->
      warn(acc, :invalid, Atom.to_string(field), error_text(error))
    end)
  end

  defp refuse_errors(draft, %Changeset{errors: errors}, item, mapping) do
    errors
    |> Enum.uniq_by(fn {field, _error} -> field end)
    |> Enum.reduce(draft, fn {field, error}, acc ->
      acc
      |> refuse(Atom.to_string(field), Map.get(acc.attrs, field), refusal(field, error))
      |> fallback(field, item, mapping)
    end)
  end

  # A refused status can become completed, whose date needs the mapping.
  defp fallback(draft, :status, %Item{status: status} = item, mapping) do
    default = status |> category() |> Defaults.status_target()

    draft
    |> set_column(default["column"])
    |> put_attr(:status, default["status"])
    |> put_completed_at(item, mapping)
  end

  defp fallback(draft, field, item, _mapping), do: fallback(draft, field, item)

  defp fallback(draft, :title, item), do: put_attr(draft, :title, title_fallback(draft, item))
  defp fallback(draft, :description, _item), do: put_attr(draft, :description, nil)
  defp fallback(draft, :type, item), do: put_attr(draft, :type, Defaults.type_for(item))

  defp fallback(draft, :priority, item),
    do: put_attr(draft, :priority, item |> priority_name() |> Defaults.priority_for())

  defp fallback(draft, :complexity, item),
    do: put_attr(draft, :complexity, Defaults.complexity_for(item, Mapping.default_complexity()))

  defp fallback(draft, field, _item), do: %{draft | attrs: Map.delete(draft.attrs, field)}

  # A storable title that is only too long is cut; any other refused title
  # (missing, blank, a NUL byte, invalid UTF-8) becomes the issue key.
  defp title_fallback(%{attrs: %{title: title}}, %Item{external_key: key}) do
    if is_binary(title) and ChangesetText.storable?(title) and String.trim(title) != "",
      do: title |> String.codepoints() |> Enum.take(@title_max_length) |> Enum.join(),
      else: key
  end

  defp title_fallback(_draft, %Item{external_key: key}), do: key

  # Only these fields have a default to fall back to; any other refused
  # value is dropped.
  defp refusal(field, error) when field in @defaulted_fields,
    do: "#{error_text(error)}; the default was used"

  defp refusal(_field, error), do: "#{error_text(error)}; the value was dropped"

  defp error_text({message, opts}) do
    Enum.reduce(opts, message, fn {key, value}, acc ->
      String.replace(acc, "%{#{key}}", opt_text(value))
    end)
  end

  defp opt_text(value) when is_binary(value) or is_number(value) or is_atom(value),
    do: to_string(value)

  defp opt_text(value), do: inspect(value)

  # -- result helpers ----------------------------------------------------------

  defp put_attr(draft, field, value), do: %{draft | attrs: Map.put(draft.attrs, field, value)}

  defp put_unmapped(draft, key, value),
    do: %{draft | unmapped: Map.put(draft.unmapped, key, value)}

  defp refuse(draft, field, value, reason) do
    draft
    |> record_refused(field, value)
    |> warn(:refused, field, "#{field} #{reason}")
  end

  defp record_refused(draft, _field, nil), do: draft

  defp record_refused(draft, field, value) do
    refused = draft.unmapped |> Map.get("refused", %{}) |> Map.put(field, safe(value))
    put_unmapped(draft, "refused", refused)
  end

  defp warn(draft, code, field, message),
    do: %{draft | warnings: [%{code: code, field: field, message: message} | draft.warnings]}

  defp finish(draft), do: %{draft | warnings: Enum.reverse(draft.warnings)}

  # Unmapped data is stored as jsonb, which refuses a NUL byte and invalid
  # UTF-8, so such a string is kept Base64-encoded rather than lost.
  defp safe(value) when is_binary(value) do
    if ChangesetText.storable?(value), do: value, else: %{"base64" => Base.encode64(value)}
  end

  defp safe(value), do: if(ChangesetText.storable?(value), do: value, else: inspect(value))
end
