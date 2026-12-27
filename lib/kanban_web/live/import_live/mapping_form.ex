defmodule KanbanWeb.ImportLive.MappingForm do
  @moduledoc """
  Turns what the Mapping page's forms send (`KanbanWeb.ImportLive.Mapping`)
  into a change `Kanban.Imports.save_mapping/5` takes. Pure.

  A form names its rows by the ids of `Kanban.Imports.Mapping.Overview`, never by
  Jira's text. The params come from the browser, so any shape can arrive: what is
  not a row of the page is refused, and nothing here becomes an atom.
  """

  alias Kanban.Imports.Mapping
  alias Kanban.Imports.Mapping.Overview
  alias Kanban.Imports.Mapping.Validation

  @tabs %{
    "status" => :status,
    "types" => :types,
    "priority" => :priority,
    "labels" => :labels,
    "people" => :people
  }

  @type tab :: :status | :types | :priority | :labels | :people

  @typedoc "What was picked and not saved yet, by row id, and `\"stories\"` for the checkbox."
  @type drafts :: %{String.t() => String.t()}

  @doc "The tab named in the address, the status tab for anything else."
  @spec tab(term()) :: tab()
  def tab(name), do: Map.get(@tabs, name, :status)

  @doc "The rows a tab's table shows. The People tab has no table and is not an edit of the mapping."
  @spec rows(tab(), Overview.t()) :: [map()]
  def rows(:status, overview), do: overview.statuses
  def rows(:types, overview), do: overview.types
  def rows(:priority, overview), do: overview.priorities
  def rows(:labels, overview), do: overview.labels

  @doc "The values a row of a table can take."
  @spec values(tab(), map()) :: [String.t()]
  def values(:status, _row), do: Mapping.columns()
  def values(:types, row), do: row.allowed
  def values(:priority, _row), do: Mapping.priorities()

  @doc "The mapping version a form was rendered for, or nil when it is not a number."
  @spec version(map()) :: integer() | nil
  def version(%{"version" => version}) when is_binary(version) do
    case Integer.parse(version) do
      {version, ""} -> version
      _other -> nil
    end
  end

  def version(_params), do: nil

  @doc """
  What `params` picks that differs from what is saved, so the page can show it
  again. A value the row does not offer is left out.
  """
  @spec drafts(tab(), map(), Overview.t()) :: drafts()
  def drafts(tab, params, overview) do
    picked = submitted_rows(params)

    for row <- rows(tab, overview),
        value = picked[row.id],
        value != row.value and value in values(tab, row),
        into: stories_draft(tab, stories?(params, overview), overview.stories.on?),
        do: {row.id, value}
  end

  defp stories_draft(:types, on?, saved?) when on? != saved?, do: %{"stories" => to_string(on?)}
  defp stories_draft(_tab, _on?, _saved?), do: %{}

  @doc """
  The change the submitted `params` of a table ask for, with only the rows that
  differ from what is saved. `:error` when they name a row the page does not
  have.
  """
  @spec change(tab(), map(), Overview.t()) :: {:ok, Validation.change()} | :error
  def change(tab, params, overview) do
    rows = rows(tab, overview)

    with {:ok, values} <- params |> submitted_rows() |> changed(rows) |> Overview.keys(rows),
         do: {:ok, table_change(tab, values, stories?(params, overview))}
  end

  defp changed(submitted, rows) do
    saved = Map.new(rows, &{&1.id, &1.value})
    Map.reject(submitted, fn {id, value} -> saved[id] == value end)
  end

  defp table_change(:status, values, _stories?), do: {:statuses, values}
  defp table_change(:types, values, stories?), do: {:types, values, stories?}
  defp table_change(:priority, values, _stories?), do: {:priorities, values}

  defp submitted_rows(%{"rows" => %{} = rows}), do: rows
  defp submitted_rows(_params), do: %{}

  defp stories?(%{"stories" => "true"}, _overview), do: true
  defp stories?(%{"stories" => "false"}, _overview), do: false
  defp stories?(_params, overview), do: overview.stories.on?

  @doc "The label row with `id`, or nil."
  @spec label(term(), Overview.t()) :: Overview.label_row() | nil
  def label(id, overview), do: Enum.find(overview.labels, &(&1.id == id))

  @doc """
  The name and colour a label's editor opens with. A hidden name is not filled
  in, so its label is given a new one.
  """
  @spec label_values(Overview.label_row()) :: %{name: String.t(), color: String.t()}
  def label_values(%{secret?: true, color: color}), do: %{name: "", color: color}
  def label_values(%{name: name, color: color}), do: %{name: name, color: color}

  @doc "The label names of `overview` that the page hides, for its messages."
  @spec hidden_names(Overview.t()) :: [String.t()]
  def hidden_names(overview) do
    for label <- overview.labels,
        {name, true} <- [{label.name, label.secret?}, {label.jira_name, label.secret_jira?}],
        uniq: true,
        do: name
  end

  @doc "The name and colour a label form sent, with an empty string for any other shape."
  @spec label_params(term()) :: %{name: String.t(), color: String.t()}
  def label_params(%{} = params),
    do: %{name: string(params["name"]), color: string(params["color"])}

  def label_params(_params), do: %{name: "", color: ""}

  defp string(value) when is_binary(value), do: value
  defp string(_value), do: ""

  @doc """
  Whether a label form's `params` differ from what the editor of the label with
  `id` opens with (`label_values/1`). A label that is gone counts as edited.
  """
  @spec label_edited?(term(), map(), Overview.t()) :: boolean()
  def label_edited?(id, params, overview) do
    case label(id, overview) do
      nil -> true
      label -> label_params(params) != label_values(label)
    end
  end

  @doc "What a search form named `form` sent, with an empty string for any other shape."
  @spec query(term(), String.t()) :: String.t()
  def query(params, form) do
    case params do
      %{^form => %{"query" => query}} -> string(query)
      _other -> ""
    end
  end

  @doc """
  The labels whose Jira name or new name holds `query`, at most `limit` of them,
  and how many there are.
  """
  @spec search([Overview.label_row()], String.t(), pos_integer()) ::
          {[Overview.label_row()], non_neg_integer()}
  def search(labels, query, limit) do
    query = query |> String.trim() |> String.downcase()

    found =
      Enum.filter(labels, fn label ->
        String.contains?(String.downcase(label.jira_name), query) or
          String.contains?(String.downcase(label.name), query)
      end)

    {Enum.take(found, limit), length(found)}
  end
end
