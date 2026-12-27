defmodule KanbanWeb.ImportLive.RewriteReport do
  @moduledoc """
  The coverage report and the reviewer's findings on the Rewrite page
  (`KanbanWeb.ImportLive.Rewrite`, `docs/plans/IMPORT-FROM-JIRA-DESIGN.md`,
  section 6A.6): covered, uncovered (with **Mark dropped**), dropped with a
  reason, drops without one, unknown citations, files the model never saw,
  the computed warnings, merges and splits, and **Reported by the agent**;
  and, once signed off, the files still to be copied onto their tasks.
  Rendering only; the page handles the events. Every value is untrusted
  Jira or agent text and is rendered escaped.
  """
  use KanbanWeb, :html

  import KanbanWeb.ImportLive.RewriteParts,
    only: [
      section_style: 0,
      code_style: 0,
      flag_style: 0,
      citing_text: 1,
      task_name: 1,
      finding: 1
    ]

  alias KanbanWeb.ImportLive.Paths

  # -- files still to copy -----------------------------------------------------------

  @doc """
  The files of a signed-off rewrite that are not on all their tasks yet, with
  **Retry files** to copy them now, or nothing when there is none.
  """
  attr :files, :list, required: true

  def waiting_files(assigns) do
    ~H"""
    <section
      :if={@files != []}
      id="rewrite-waiting-files"
      aria-labelledby="rewrite-waiting-files-title"
      style={section_style() <> " max-width: 760px;"}
    >
      <h2
        id="rewrite-waiting-files-title"
        style="margin: 0; font-size: 15px; font-weight: 600; color: var(--ink);"
      >
        {gettext("Files not on their tasks yet")}
      </h2>
      <p style="margin: 6px 0 0; font-size: 13px; color: var(--ink-2); line-height: 1.55;">
        {gettext(
          "Stride copies files onto their tasks shortly after the sign-off. A file that the board's plan, the storage quota or a task's file limit refuses stays here, and Stride tries it again every day."
        )}
      </p>
      <ul style={list_style()}>
        <li :for={file <- @files} :key={file.id} style={item_style()} data-file-id={file.id}>
          <span style="font-weight: 600;">{file.filename}</span>
          {ngettext("%{count} task waits for it", "%{count} tasks wait for it", file.task_count)}
        </li>
      </ul>
      <div style="margin-top: 12px;">
        <.button
          id="retry-files"
          phx-click="retry_files"
          phx-disable-with={gettext("Retrying…")}
        >
          {gettext("Retry files")}
        </.button>
      </div>
    </section>
    """
  end

  # -- the coverage report ---------------------------------------------------------

  @doc """
  The coverage report: covered, uncovered (with **Mark dropped** when
  `editable`), dropped with a reason, drops without one, unknown citations,
  files the model never saw, warnings, and merges and splits. Without a draft
  (`drafted` false) it says only that. **Mark dropped** sends `version`, the
  draft and bundle shown.
  """
  attr :coverage, :map, required: true
  attr :held_out, :list, required: true
  attr :drafted, :boolean, default: true
  attr :editable, :boolean, default: false
  attr :version, :string, default: nil

  def coverage_report(%{drafted: false} = assigns) do
    ~H"""
    <section id="rewrite-coverage" aria-labelledby="rewrite-coverage-title" style={section_style()}>
      <h2
        id="rewrite-coverage-title"
        style="margin: 0; font-size: 15px; font-weight: 600; color: var(--ink);"
      >
        {gettext("Coverage")}
      </h2>
      <p style="margin: 8px 0 0; font-size: 13px; color: var(--ink);">
        {gettext("There is no draft, so there is no coverage to show.")}
      </p>
    </section>
    """
  end

  def coverage_report(assigns) do
    ~H"""
    <section id="rewrite-coverage" aria-labelledby="rewrite-coverage-title" style={section_style()}>
      <h2
        id="rewrite-coverage-title"
        style="margin: 0; font-size: 15px; font-weight: 600; color: var(--ink);"
      >
        {gettext("Coverage")}
      </h2>

      <h3 style={subhead()}>{gettext("Uncovered")}</h3>
      <ul id="rewrite-uncovered" style={list_style()}>
        <li
          :if={@coverage.uncovered["keys"] == [] and @coverage.uncovered["ids"] == []}
          style={item_style()}
        >
          {gettext("Nothing is uncovered.")}
        </li>
        <li :for={key <- @coverage.uncovered["keys"]} style={item_style()} data-key={key}>
          <span style="font-weight: 600;">{key}</span>
          <span :if={key in @held_out} style="color: var(--ink-2);">
            {gettext("held out of the bundle for credential-shaped text")}
          </span>
          <.button
            :if={@editable}
            type="button"
            id={"drop-#{Paths.dom_id(key)}"}
            phx-click="open_drop"
            phx-value-key={key}
            phx-value-version={@version}
          >
            {gettext("Mark dropped")}
          </.button>
        </li>
        <li
          :for={id <- @coverage.uncovered["ids"]}
          style={item_style()}
          data-key={id["key"]}
          data-id={id["id"]}
        >
          {gettext("%{key}: source %{id}", key: id["key"], id: id["id"])}
          <.button
            :if={@editable}
            type="button"
            id={"drop-#{Paths.dom_id("#{id["key"]}-#{id["id"]}")}"}
            phx-click="open_drop"
            phx-value-key={id["key"]}
            phx-value-id={id["id"]}
            phx-value-version={@version}
          >
            {gettext("Mark dropped")}
          </.button>
        </li>
      </ul>

      <h3 style={subhead()}>{gettext("Covered")}</h3>
      <ul id="rewrite-covered" style={list_style()}>
        <li :if={@coverage.covered == []} style={item_style()}>
          {gettext("No task cites an issue.")}
        </li>
        <li :for={entry <- @coverage.covered} style={item_style()}>
          <span style="font-weight: 600;">{entry["key"]}</span>
          {citing_text(List.wrap(entry["task_indexes"]))}
        </li>
      </ul>

      <h3 style={subhead()}>{gettext("Dropped with a reason")}</h3>
      <ul id="rewrite-dropped" style={list_style()}>
        <li :if={@coverage.dropped == []} style={item_style()}>{gettext("Nothing is dropped.")}</li>
        <li :for={drop <- @coverage.dropped} style={item_style()} data-by={drop["by"]}>
          <span style="font-weight: 600;">{drop_name(drop)}</span>
          {dropped_by(drop)}
        </li>
      </ul>

      <div :if={@coverage.dropped_without_reason != []}>
        <h3 style={subhead()}>
          {gettext("Dropped by the agent without a reason (still uncovered)")}
        </h3>
        <ul id="rewrite-dropped-without-reason" style={list_style()}>
          <li :for={drop <- @coverage.dropped_without_reason} style={item_style()}>
            {drop_name(drop)}
          </li>
        </ul>
      </div>

      <div :if={unknown?(@coverage.unknown)}>
        <h3 style={subhead()}>{gettext("Cited but not in the bundle")}</h3>
        <ul id="rewrite-unknown" style={list_style()}>
          <li :for={key <- List.wrap(@coverage.unknown["keys"])} style={item_style()}>{key}</li>
          <li :for={id <- maps(@coverage.unknown["ids"])} style={item_style()}>
            {gettext("%{key}: source %{id}", key: id["key"], id: id["id"])}
          </li>
        </ul>
      </div>

      <div :if={@coverage.not_downloaded != []}>
        <h3 style={subhead()}>{gettext("Not downloaded")}</h3>
        <ul id="rewrite-not-downloaded" style={list_style()}>
          <li :for={result <- @coverage.not_downloaded} style={item_style()}>
            {gettext("File %{file}: %{result}",
              file: file_name(result["file_id"], @coverage.file_names),
              result: result["result"]
            )}
          </li>
        </ul>
      </div>

      <h3 style={subhead()}>{gettext("Warnings")}</h3>
      <ul id="rewrite-warnings" style={list_style()}>
        <li :if={@coverage.warnings == []} style={item_style()}>{gettext("No warnings.")}</li>
        <li
          :for={warning <- @coverage.warnings}
          style={[item_style(), flag_style()]}
          data-type={warning["type"]}
        >
          {warning_text(warning, @coverage.file_names)}
        </li>
      </ul>

      <h3 style={subhead()}>{gettext("Merges and splits")}</h3>
      <ul id="rewrite-merges" style={list_style()}>
        <li :if={@coverage.merges == [] and @coverage.splits == []} style={item_style()}>
          {gettext("Each task cites one issue, and each issue is cited by one task.")}
        </li>
        <li :for={merge <- @coverage.merges} style={item_style()}>
          {gettext("%{task} merges %{keys}",
            task: task_name(merge["task_index"]),
            keys: Enum.join(List.wrap(merge["keys"]), ", ")
          )}
        </li>
        <li :for={split <- @coverage.splits} style={item_style()}>
          {gettext("%{key} is split across %{tasks}",
            key: split["key"],
            tasks: split["task_indexes"] |> List.wrap() |> Enum.map_join(", ", &task_name/1)
          )}
        </li>
      </ul>
    </section>
    """
  end

  defp subhead, do: "margin: 14px 0 0; font-size: 13px; font-weight: 600; color: var(--ink);"

  defp list_style,
    do:
      "list-style: none; margin: 6px 0 0; padding: 0; display: flex; flex-direction: column; gap: 6px;"

  defp item_style,
    do:
      "display: flex; flex-wrap: wrap; align-items: center; gap: 4px 10px; font-size: 13px; color: var(--ink); overflow-wrap: anywhere;"

  defp maps(value), do: value |> List.wrap() |> Enum.filter(&is_map/1)

  defp unknown?(unknown), do: List.wrap(unknown["keys"]) != [] or List.wrap(unknown["ids"]) != []

  defp drop_name(%{"id" => id, "key" => key}) when is_binary(id),
    do: gettext("%{key}: source %{id}", key: key, id: id)

  defp drop_name(drop), do: drop["key"]

  # The mark does not say which org-admin made it.
  defp dropped_by(%{"by" => "person", "reason" => reason}),
    do: gettext("by an org-admin: %{reason}", reason: reason)

  defp dropped_by(%{"reason" => reason}), do: gettext("by the agent: %{reason}", reason: reason)

  # The file as the reviewer knows it from Jira, then the id the agent used.
  defp file_name(id, names) when is_map_key(names, id), do: "#{names[id]} (#{id})"
  defp file_name(id, _names), do: id

  @doc """
  A computed warning as a sentence. `file_names` gives the Jira name of each
  file of the bundle by id.
  """
  @spec warning_text(map(), %{integer() => String.t()}) :: String.t()
  def warning_text(%{"type" => "thin_citation"} = warning, _file_names),
    do:
      gettext("%{key} is cited only by its key, with none of its paragraphs, by %{tasks}.",
        key: warning["key"],
        tasks: warning["task_indexes"] |> List.wrap() |> Enum.map_join(", ", &task_name/1)
      )

  def warning_text(%{"type" => "wide_task"} = warning, _file_names),
    do:
      gettext("%{task} cites %{count} Jira issues, more than %{limit}.",
        task: task_name(warning["task_index"]),
        count: warning["key_count"],
        limit: warning["limit"]
      )

  def warning_text(%{"type" => "no_shared_terms"} = warning, _file_names),
    do:
      gettext("%{task} shares no word with the issues it cites (%{keys}).",
        task: task_name(warning["task_index"]),
        keys: warning["keys"] |> List.wrap() |> Enum.join(", ")
      )

  def warning_text(%{"type" => "file_not_downloaded"} = warning, file_names),
    do:
      gettext(
        "File %{file} is cited by %{tasks}, but the agent downloaded no such file from the bundle, so it will not be copied.",
        file: file_name(warning["file_id"], file_names),
        tasks: warning["task_indexes"] |> List.wrap() |> Enum.map_join(", ", &task_name/1)
      )

  def warning_text(%{"type" => "file_not_cited"} = warning, file_names),
    do:
      gettext("No task cites file %{file}, so it will not be copied.",
        file: file_name(warning["file_id"], file_names)
      )

  def warning_text(%{"type" => "file_left_out"} = warning, file_names),
    do:
      gettext(
        "File %{file} is cited only by tasks left out (%{tasks}), so it will not be copied.",
        file: file_name(warning["file_id"], file_names),
        tasks: warning["task_indexes"] |> List.wrap() |> Enum.map_join(", ", &task_name/1)
      )

  def warning_text(warning, _file_names), do: Jason.encode!(warning)

  # -- the reviewer's findings -----------------------------------------------------

  @doc """
  The reviewer's findings, under **Reported by the agent**: the agent's own
  claim, which clears no warning and replaces no tick.
  """
  attr :findings, :any, required: true

  def findings_panel(assigns) do
    ~H"""
    <section id="rewrite-findings" aria-labelledby="rewrite-findings-title" style={section_style()}>
      <h2
        id="rewrite-findings-title"
        style="margin: 0; font-size: 15px; font-weight: 600; color: var(--ink);"
      >
        {gettext("Reported by the agent")}
      </h2>
      <p style="margin: 6px 0 0; font-size: 13px; color: var(--ink-2); line-height: 1.55;">
        {gettext(
          "These are the agent's own claims. Stride cannot check them: they clear no warning and replace no tick."
        )}
      </p>
      <p :if={is_nil(@findings)} style="margin: 8px 0 0; font-size: 13px; color: var(--ink);">
        {gettext("The agent sent no reviewer findings.")}
      </p>
      <div :if={@findings}>
        <p class="independent" style="margin: 8px 0 0; font-size: 13px; color: var(--ink);">
          {independent_text(@findings.independent)}
        </p>
        <p
          :if={@findings.items == [] and is_nil(@findings.raw)}
          style="margin: 8px 0 0; font-size: 13px; color: var(--ink);"
        >
          {gettext("The reviewer reported nothing.")}
        </p>
        <ul
          :if={@findings.items != []}
          style="list-style: none; margin: 8px 0 0; padding: 0; display: flex; flex-direction: column; gap: 6px;"
        >
          <li :for={finding <- @findings.items} style="font-size: 13px; color: var(--ink);">
            <.finding finding={finding} />
          </li>
        </ul>
        <pre :if={@findings.raw} style={["margin-top: 8px;", code_style()]}>{@findings.raw}</pre>
      </div>
    </section>
    """
  end

  defp independent_text(true),
    do: gettext("The agent says its reviewer was independent of the drafter.")

  defp independent_text(false),
    do: gettext("The agent says its reviewer was not independent of the drafter.")

  defp independent_text(nil),
    do: gettext("The agent did not say whether its reviewer was independent.")
end
