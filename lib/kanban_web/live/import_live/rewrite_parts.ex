defmodule KanbanWeb.ImportLive.RewriteParts do
  @moduledoc """
  The parts of the Rewrite page (`KanbanWeb.ImportLive.Rewrite`): a draft
  task as its card with every agent-facing field in full, a Jira issue with
  its text and **Reviewed** tick, and one reviewer finding. The coverage
  report and the findings panel are `KanbanWeb.ImportLive.RewriteReport`.
  Rendering only; the page handles the events. Every value comes
  from untrusted Jira or agent text and is rendered escaped, never as HTML.
  """
  use KanbanWeb, :html

  alias Kanban.Imports.Review.View
  alias KanbanWeb.ImportLive.Paths

  @section_style "margin-top: 16px; background: var(--surface); border: 1px solid var(--line); border-radius: 10px; padding: 16px 18px;"
  @text_style "margin: 0; font-size: 13px; line-height: 1.55; color: var(--ink); white-space: pre-wrap; overflow-wrap: anywhere;"
  @code_style "display: block; margin: 0; padding: 6px 8px; border-radius: 6px; background: var(--surface-2); border: 1px solid var(--line); font-size: 12.5px; line-height: 1.5; color: var(--ink); white-space: pre-wrap; overflow-wrap: anywhere;"
  @flag_style "border-left: 3px solid var(--st-blocked); padding-left: 8px;"

  @doc "The style of a page section."
  @spec section_style() :: String.t()
  def section_style, do: @section_style

  @doc "The style of a block of code or command-shaped text."
  @spec code_style() :: String.t()
  def code_style, do: @code_style

  @doc "The left border that flags text needing the reader's attention."
  @spec flag_style() :: String.t()
  def flag_style, do: @flag_style

  defp text_style, do: @text_style

  # -- a draft task ----------------------------------------------------------------

  @doc """
  A draft task (or the goal, `index` nil) as its card, then every
  agent-facing field in full, the issues it cites and the reviewer's
  findings on it. `editable` shows the **Leave out** toggle, which sends
  `version`, the draft and bundle shown.
  """
  attr :task, :map, required: true
  attr :task_count, :integer, required: true
  attr :editable, :boolean, default: false
  attr :version, :string, default: nil

  def task_block(assigns) do
    ~H"""
    <article
      id={block_id(@task)}
      data-left-out={to_string(@task.left_out?)}
      aria-label={block_label(@task)}
      style={[
        "margin-top: 14px; padding: 12px 14px; border: 1px solid var(--line); border-radius: 8px; background: var(--surface);",
        if(@task.aimed?, do: flag_style(), else: "")
      ]}
    >
      <div style="display: flex; flex-wrap: wrap; align-items: flex-start; gap: 10px 14px;">
        <div style="flex: 1 1 260px; min-width: 0; max-width: 360px;">
          <KanbanWeb.TaskCard.task_card task={card(@task, @task_count)} read_only />
        </div>
        <div style="flex: 1 1 220px; min-width: 0; display: flex; flex-direction: column; gap: 6px;">
          <p
            :if={@task.left_out?}
            class="left-out-note"
            style="margin: 0; font-size: 13px; font-weight: 600; color: var(--st-blocked);"
          >
            {gettext("Left out: sign-off will not write this task.")}
          </p>
          <p
            :if={@task.aimed?}
            class="aimed-note"
            style="margin: 0; font-size: 13px; font-weight: 600; color: var(--st-blocked);"
          >
            {gettext("The agent's reviewer reported text in this task that is aimed at an agent.")}
          </p>
          <p
            :if={@task.covers != []}
            style="margin: 0; font-size: 13px; color: var(--ink-2); overflow-wrap: anywhere;"
          >
            {gettext("Cites %{keys}", keys: Enum.map_join(@task.covers, ", ", & &1["key"]))}
          </p>
          <p
            :if={@task.missing != []}
            class="missing-note"
            style="margin: 0; font-size: 13px; font-weight: 600; color: var(--st-blocked); overflow-wrap: anywhere;"
          >
            {gettext("Written from issues that are not in the bundle: %{keys}",
              keys: Enum.join(@task.missing, ", ")
            )}
          </p>
          <div :if={@editable and @task.index}>
            <.button
              :if={!@task.left_out?}
              type="button"
              id={"leave-out-#{@task.index}"}
              phx-click="leave_out"
              phx-value-index={@task.index}
              phx-value-left_out="true"
              phx-value-version={@version}
            >
              {gettext("Leave out")}
            </.button>
            <.button
              :if={@task.left_out?}
              type="button"
              id={"put-back-#{@task.index}"}
              phx-click="leave_out"
              phx-value-index={@task.index}
              phx-value-left_out="false"
              phx-value-version={@version}
            >
              {gettext("Put back")}
            </.button>
          </div>
        </div>
      </div>

      <dl style="margin: 12px 0 0; display: flex; flex-direction: column; gap: 10px;">
        <div :for={{name, value} <- @task.fields} :key={name} class="task-field" data-field={name}>
          <dt style="margin: 0 0 3px; font-size: 12px; font-weight: 600; color: var(--ink-2);">
            {field_label(name)}
            <code style="margin-left: 6px; font-size: 11.5px; font-weight: 400; color: var(--ink-2);">
              {name}
            </code>
          </dt>
          <dd style="margin: 0;"><.field_value name={name} value={value} /></dd>
        </div>
      </dl>

      <ul
        :if={@task.findings != []}
        class="task-findings"
        aria-label={gettext("Reported by the agent")}
        style="list-style: none; margin: 12px 0 0; padding: 0; display: flex; flex-direction: column; gap: 6px;"
      >
        <li
          :for={finding <- @task.findings}
          style={["font-size: 13px; color: var(--ink);", flag_style()]}
        >
          <.finding finding={finding} />
        </li>
      </ul>
    </article>
    """
  end

  @doc """
  The card map `KanbanWeb.TaskCard.task_card/1` renders for a draft task or
  goal. The type and priority come from fixed lists, never from the text
  itself; anything else is a work task of medium priority.
  """
  @spec card(map(), non_neg_integer()) :: map()
  def card(%{index: nil, task: goal}, task_count) do
    %{
      identifier: gettext("Goal"),
      type: :goal,
      priority: priority(goal["priority"]),
      title: text(goal["title"]),
      description: text(goal["description"]),
      children: %{total: task_count},
      promoted: true
    }
  end

  def card(%{index: index, task: task}, _task_count) do
    task
    |> card_meta()
    |> Map.merge(%{
      identifier: task_name(index),
      type: type(task["type"]),
      priority: priority(task["priority"]),
      title: text(task["title"])
    })
  end

  defp card_meta(task) do
    %{
      key_files_count: count(task["key_files"]),
      deps_count: count(task["dependencies"]),
      acceptance_count: lines(task["acceptance_criteria"])
    }
  end

  defp type("defect"), do: :defect
  defp type(_type), do: :work

  defp priority("low"), do: :low
  defp priority("high"), do: :high
  defp priority("critical"), do: :critical
  defp priority(_priority), do: :medium

  defp text(value) when is_binary(value), do: value
  defp text(_value), do: ""

  defp count(value) when is_list(value) and value != [], do: length(value)
  defp count(_value), do: nil

  defp lines(value) when is_binary(value) do
    case value |> String.split("\n", trim: true) |> length() do
      0 -> nil
      n -> n
    end
  end

  defp lines(_value), do: nil

  defp block_id(%{index: nil}), do: "rewrite-goal"
  defp block_id(%{index: index}), do: "rewrite-task-#{index}"

  defp block_label(%{index: nil}), do: gettext("Goal")
  defp block_label(%{index: index}), do: gettext("Task %{number}", number: index + 1)

  @doc "One field's value in full: text, a list, the steps or files, or the JSON."
  attr :name, :string, required: true
  attr :value, :any, required: true

  def field_value(%{name: "verification_steps", value: steps} = assigns) when is_list(steps) do
    ~H"""
    <ol style="margin: 0; padding-left: 20px; display: flex; flex-direction: column; gap: 6px;">
      <li :for={step <- @value} style="font-size: 13px; color: var(--ink);">
        <.step step={step} />
      </li>
    </ol>
    """
  end

  def field_value(%{name: "key_files", value: files} = assigns) when is_list(files) do
    ~H"""
    <ul style="margin: 0; padding-left: 20px; display: flex; flex-direction: column; gap: 4px;">
      <li :for={file <- @value} style="font-size: 13px; color: var(--ink); overflow-wrap: anywhere;">
        <.key_file file={file} />
      </li>
    </ul>
    """
  end

  def field_value(%{value: value} = assigns) when is_binary(value) do
    assigns = assign(assigns, :command?, View.command_line?(value))

    ~H"""
    <pre :if={@command?} class="command-text" style={[code_style(), flag_style()]}><code>{@value}</code></pre>
    <p :if={!@command?} style={text_style()}>{@value}</p>
    """
  end

  def field_value(%{value: value} = assigns) when is_list(value) do
    if Enum.all?(value, &is_binary/1) do
      ~H"""
      <ul style="margin: 0; padding-left: 20px; display: flex; flex-direction: column; gap: 4px;">
        <li :for={item <- @value}><.field_value name="" value={item} /></li>
      </ul>
      """
    else
      json(assigns)
    end
  end

  def field_value(%{value: value} = assigns) when is_boolean(value) or is_number(value) do
    ~H"""
    <p style={text_style()}>{to_string(@value)}</p>
    """
  end

  def field_value(assigns), do: json(assigns)

  defp json(assigns) do
    assigns = assign(assigns, :json, Jason.encode!(assigns.value, pretty: true))

    ~H"""
    <pre style={code_style()}>{@json}</pre>
    """
  end

  attr :step, :any, required: true

  defp step(%{step: %{} = step} = assigns) do
    command? = step["step_type"] == "command" or View.command_line?(step["step_text"])

    assigns =
      assign(assigns,
        command?: command?,
        text: step["step_text"],
        expected: step["expected_result"]
      )

    ~H"""
    <pre :if={@command?} class="command-text" style={[code_style(), flag_style()]}><code>{@text}</code></pre>
    <p :if={!@command?} style={text_style()}>{@text}</p>
    <p
      :if={is_binary(@expected)}
      style="margin: 3px 0 0; font-size: 12.5px; color: var(--ink-2); white-space: pre-wrap; overflow-wrap: anywhere;"
    >
      {gettext("Expected: %{result}", result: @expected)}
    </p>
    """
  end

  defp step(assigns), do: json(assign(assigns, :value, assigns.step))

  attr :file, :any, required: true

  defp key_file(%{file: %{} = file} = assigns) do
    assigns = assign(assigns, path: file["file_path"], note: file["note"])

    ~H"""
    <code style="font-size: 12.5px; color: var(--ink);">{@path}</code>
    <span :if={is_binary(@note)} style="color: var(--ink-2);">{" — " <> @note}</span>
    """
  end

  defp key_file(assigns), do: json(assign(assigns, :value, assigns.file))

  @doc "A field's label: the translated name of a known field, else its API name."
  @spec field_label(String.t()) :: String.t()
  def field_label("description"), do: gettext("Description")
  def field_label("why"), do: gettext("Why")
  def field_label("what"), do: gettext("What")
  def field_label("where_context"), do: gettext("Where")
  def field_label("acceptance_criteria"), do: gettext("Acceptance criteria")
  def field_label("verification_steps"), do: gettext("Verification steps")
  def field_label("testing_strategy"), do: gettext("Testing strategy")
  def field_label("key_files"), do: gettext("Key files")
  def field_label("patterns_to_follow"), do: gettext("Patterns to follow")
  def field_label("pitfalls"), do: gettext("Pitfalls")
  def field_label("out_of_scope"), do: gettext("Out of scope")
  def field_label("security_considerations"), do: gettext("Security considerations")
  def field_label("behaviour_test_matrix"), do: gettext("Behaviour test matrix")
  def field_label("technical_details"), do: gettext("Technical details")
  def field_label("database_changes"), do: gettext("Database changes")
  def field_label("validation_rules"), do: gettext("Validation rules")
  def field_label("integration_points"), do: gettext("Integration points")
  def field_label("technology_requirements"), do: gettext("Technology requirements")
  def field_label("required_capabilities"), do: gettext("Required capabilities")
  def field_label("telemetry_event"), do: gettext("Telemetry event")
  def field_label("metrics_to_track"), do: gettext("Metrics to track")
  def field_label("logging_requirements"), do: gettext("Logging requirements")
  def field_label("error_user_message"), do: gettext("Error user message")
  def field_label("error_on_failure"), do: gettext("Error on failure")
  def field_label("dependencies"), do: gettext("Dependencies")
  def field_label("estimated_files"), do: gettext("Estimated files")
  def field_label("complexity"), do: gettext("Complexity")
  def field_label("type"), do: gettext("Type")
  def field_label("priority"), do: gettext("Priority")
  def field_label("needs_review"), do: gettext("Needs review")
  def field_label("human_task"), do: gettext("Human task")
  def field_label(name), do: name

  # -- a Jira issue ----------------------------------------------------------------

  @doc """
  A Jira issue of the bundle with its text, the tasks that cite it, its
  assignee and, when `editable`, its **Reviewed** tick, which sends
  `version`, the draft and bundle shown.
  """
  attr :issue, :map, required: true
  attr :editable, :boolean, default: false
  attr :version, :string, default: nil

  def issue_block(assigns) do
    assigns = assign(assigns, :dom_id, Paths.dom_id(assigns.issue.key || ""))

    ~H"""
    <article
      id={"rewrite-issue-#{@dom_id}"}
      data-ticked={to_string(@issue.ticked?)}
      style={[
        "margin-top: 12px; padding: 12px 14px; border: 1px solid var(--line); border-radius: 8px; background: var(--surface);",
        if(@issue.uncovered?, do: flag_style(), else: "")
      ]}
    >
      <h3 style="margin: 0; font-size: 14px; font-weight: 600; color: var(--ink); overflow-wrap: anywhere;">
        <span style="font-variant-numeric: tabular-nums;">{@issue.key}</span>
        <span :if={@issue.title}>{" " <> @issue.title}</span>
      </h3>
      <p style="margin: 4px 0 0; font-size: 12.5px; color: var(--ink-2); overflow-wrap: anywhere;">
        {issue_meta(@issue)}
      </p>
      <p style="margin: 4px 0 0; font-size: 12.5px; color: var(--ink-2);" class="issue-citing">
        {citing_text(@issue.citing)}
      </p>
      <p :if={@issue.truncated?} style="margin: 4px 0 0; font-size: 12.5px; color: var(--st-blocked);">
        {gettext("Some of this issue's history did not fit in the bundle the agent read.")}
      </p>

      <div
        :if={@issue.description != []}
        style="margin-top: 8px; display: flex; flex-direction: column; gap: 6px;"
      >
        <p :for={paragraph <- @issue.description} style={text_style()}>{paragraph["text"]}</p>
      </div>

      <div
        :for={comment <- @issue.comments}
        style="margin-top: 8px; padding-left: 10px; border-left: 2px solid var(--line);"
      >
        <p style="margin: 0 0 3px; font-size: 12px; font-weight: 600; color: var(--ink-2);">
          {comment_author(comment["author"])}
        </p>
        <p :for={paragraph <- maps(comment["paragraphs"])} style={text_style()}>
          {paragraph["text"]}
        </p>
      </div>

      <ul :if={@issue.dropped != []} style="list-style: none; margin: 8px 0 0; padding: 0;">
        <li
          :for={drop <- @issue.dropped}
          style="font-size: 12.5px; color: var(--ink-2); overflow-wrap: anywhere;"
        >
          {drop_text(drop)}
        </li>
      </ul>

      <label
        :if={@editable}
        for={"tick-#{@dom_id}"}
        style="margin-top: 10px; display: inline-flex; align-items: center; gap: 8px; font-size: 13px; font-weight: 600; color: var(--ink); cursor: pointer;"
      >
        <input
          type="checkbox"
          id={"tick-#{@dom_id}"}
          class="checkbox checkbox-sm"
          checked={@issue.ticked?}
          phx-click="tick"
          phx-value-key={@issue.key}
          phx-value-reviewed={to_string(!@issue.ticked?)}
          phx-value-version={@version}
          style="border-color: var(--line-input);"
        />
        {gettext("Reviewed")}
      </label>
      <p
        :if={!@editable and @issue.ticked?}
        style="margin: 10px 0 0; font-size: 13px; color: var(--ink);"
      >
        {gettext("Reviewed")}
      </p>
    </article>
    """
  end

  defp issue_meta(issue) do
    [issue.type, issue.status, assignee_text(issue.assignee)]
    |> Enum.filter(&is_binary/1)
    |> Enum.join(" · ")
  end

  defp assignee_text(nil), do: gettext("Unassigned")
  defp assignee_text(name), do: gettext("Assignee: %{name}", name: name)

  defp comment_author(name) when is_binary(name), do: gettext("Comment by %{name}", name: name)
  defp comment_author(_name), do: gettext("Comment")

  @doc "Which tasks cite an issue, by their names, or that none does."
  @spec citing_text([integer()]) :: String.t()
  def citing_text([]), do: gettext("No task cites this issue.")

  def citing_text(indexes),
    do: gettext("Cited by %{tasks}", tasks: Enum.map_join(indexes, ", ", &task_name/1))

  @doc "A draft task's name from its index: `Task 1` for index 0."
  @spec task_name(term()) :: String.t()
  def task_name(index) when is_integer(index), do: gettext("Task %{number}", number: index + 1)
  def task_name(_index), do: "?"

  defp maps(value), do: value |> List.wrap() |> Enum.filter(&is_map/1)

  defp drop_text(%{"id" => nil, "reason" => reason}),
    do: gettext("An org-admin marked it dropped: %{reason}", reason: reason)

  defp drop_text(%{"id" => id, "reason" => reason}),
    do: gettext("An org-admin marked %{id} dropped: %{reason}", id: id, reason: reason)

  @doc "One of the reviewer's findings: its kind, the task and key it names, and its detail."
  attr :finding, :map, required: true

  def finding(assigns) do
    ~H"""
    <span style="font-weight: 600;">{finding_kind(@finding["kind"])}</span>
    <span :if={is_integer(@finding["task_index"])}>{" · " <> task_name(@finding["task_index"])}</span>
    <span :if={is_binary(@finding["key"])}>{" · " <> @finding["key"]}</span>
    <span
      :if={is_binary(@finding["detail"])}
      style="display: block; white-space: pre-wrap; overflow-wrap: anywhere;"
    >
      {@finding["detail"]}
    </span>
    """
  end

  defp finding_kind("citation_not_covered"), do: gettext("Citation not covered")
  defp finding_kind("unsupported_claim"), do: gettext("Not supported by any issue")
  defp finding_kind("later_comment_not_honoured"), do: gettext("Later comment not honoured")
  defp finding_kind("instruction_aimed_at_agent"), do: gettext("Text aimed at an agent")
  defp finding_kind(kind) when is_binary(kind), do: kind
  defp finding_kind(_kind), do: gettext("Finding")
end
