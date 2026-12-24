defmodule Kanban.Imports.Item.Decoder do
  @moduledoc """
  Turns a staged item's `data` back into a `Kanban.Imports.Item`.

  Staging stores each item as JSON (`Kanban.Imports.Staging.item_row/1`),
  so its `data` comes back with string keys, its atoms as strings and its
  times as ISO 8601 text. `decode/1` rebuilds the struct the mapping, graph
  and planner read.

  The data is untrusted Jira text, so nothing here makes an atom from it:
  keys are read by literal strings, and the few atoms an item holds (its
  kind, its statuses' categories, a link's type and direction) come from fixed
  maps. A value of the wrong shape becomes `nil` (or `[]` for a list), a
  link with no known direction is dropped, and a link type the model does
  not name stays a string, as it was fetched. An attachment that does not
  say it is not restricted (one staged before that was recorded) is
  restricted: the comments that would tell are no longer in hand, and a new
  fetch marks it. Only an item with no `external_id` or `external_key`
  cannot be decoded.
  """

  alias Kanban.Imports.Item

  @kinds %{
    "issue" => :issue,
    "epic" => :epic,
    "subtask" => :subtask,
    "initiative" => :initiative
  }

  @categories %{
    "todo" => :todo,
    "in_progress" => :in_progress,
    "review" => :review,
    "done" => :done
  }

  @link_types %{
    "blocks" => :blocks,
    "duplicates" => :duplicates,
    "relates" => :relates,
    "clones" => :clones
  }

  @directions %{"inward" => :inward, "outward" => :outward}

  @doc """
  Decodes `data`, a staged item's JSON, into an `Kanban.Imports.Item`.
  Returns `:error` when `data` is not a map or has no string
  `external_id` and `external_key`.
  """
  @spec decode(term()) :: {:ok, Item.t()} | :error
  # One flat line per field of the struct, with no branching: splitting it
  # would only scatter the field list.
  # credo:disable-for-next-line Credo.Check.Refactor.ABCSize
  def decode(%{"external_id" => id, "external_key" => key} = data)
      when is_binary(id) and is_binary(key) do
    {:ok,
     %Item{
       external_id: id,
       external_key: key,
       external_url: string(data["external_url"]),
       container_ref: string(data["container_ref"]),
       kind: Map.get(@kinds, data["kind"]),
       source_type: string(data["source_type"]),
       title: string(data["title"]),
       body: string(data["body"]),
       status: status(data["status"]),
       resolution: string(data["resolution"]),
       priority: priority(data["priority"]),
       estimate: number(data["estimate"]),
       time_estimate_seconds: count(data["time_estimate_seconds"]),
       labels: data["labels"] |> list() |> Enum.filter(&is_binary/1),
       components: list_of(data["components"], &release/1),
       fix_versions: list_of(data["fix_versions"], &release/1),
       assignee: person(data["assignee"]),
       reporter: person(data["reporter"]),
       creator: person(data["creator"]),
       parent_external_id: string(data["parent_external_id"]),
       parent_external_key: string(data["parent_external_key"]),
       parent_kind: Map.get(@kinds, data["parent_kind"]),
       initiative: initiative(data["initiative"]),
       links: list_of(data["links"], &link/1),
       created_at: datetime(data["created_at"]),
       updated_at: datetime(data["updated_at"]),
       resolved_at: datetime(data["resolved_at"]),
       due_date: date(data["due_date"]),
       sprint: sprint(data["sprint"]),
       comments: list_of(data["comments"], &comment/1),
       attachments: list_of(data["attachments"], &attachment/1),
       transitions: list_of(data["transitions"], &transition/1),
       hidden_file_ids: data["hidden_file_ids"] |> list() |> Enum.filter(&is_binary/1),
       hidden_file_marks: data["hidden_file_marks"] |> list() |> Enum.filter(&is_binary/1),
       restricted?: data["restricted?"] === true,
       fields: fields(data["fields"])
     }}
  end

  def decode(_data), do: :error

  # -- nested shapes ----------------------------------------------------------

  defp status(%{} = status) do
    %{
      id: string(status["id"]),
      name: string(status["name"]),
      category: Map.get(@categories, status["category"])
    }
  end

  defp status(_status), do: nil

  defp priority(%{} = priority) do
    %{id: string(priority["id"]), name: string(priority["name"]), rank: count(priority["rank"])}
  end

  defp priority(_priority), do: nil

  defp release(%{} = release),
    do: %{name: string(release["name"]), release_date: date(release["release_date"])}

  defp release(_release), do: nil

  defp person(%{} = person) do
    %{
      account_id: string(person["account_id"]),
      name: string(person["name"]),
      email: string(person["email"])
    }
  end

  defp person(_person), do: nil

  defp initiative(%{} = data) do
    case decode(data) do
      {:ok, item} -> item
      :error -> nil
    end
  end

  defp initiative(_data), do: nil

  defp link(%{"external_id" => id} = link) when is_binary(id) do
    case Map.fetch(@directions, link["direction"]) do
      {:ok, direction} ->
        %{
          type: link_type(link["type"]),
          direction: direction,
          external_id: id,
          external_key: string(link["external_key"])
        }

      :error ->
        nil
    end
  end

  defp link(_link), do: nil

  defp link_type(type) when is_binary(type), do: Map.get(@link_types, type, type)
  defp link_type(_type), do: nil

  defp sprint(%{} = sprint) do
    %{
      name: string(sprint["name"]),
      state: string(sprint["state"]),
      start_date: datetime(sprint["start_date"]),
      end_date: datetime(sprint["end_date"])
    }
  end

  defp sprint(_sprint), do: nil

  defp comment(%{} = comment) do
    %{
      external_id: string(comment["external_id"]),
      author: person(comment["author"]),
      body: string(comment["body"]),
      created_at: datetime(comment["created_at"]),
      restricted?: comment["restricted?"] === true
    }
  end

  defp comment(_comment), do: nil

  defp attachment(attachment) do
    with %{} = file <- file(attachment), do: Map.merge(file, comment_mark(attachment))
  end

  defp file(%{"external_id" => id, "url" => url} = attachment)
       when is_binary(id) and is_binary(url) do
    %{
      external_id: id,
      filename: string(attachment["filename"]),
      url: url,
      size: count(attachment["size"]),
      mime_type: string(attachment["mime_type"]),
      author: person(attachment["author"]),
      created_at: datetime(attachment["created_at"])
    }
  end

  defp file(_attachment), do: nil

  # Only a file marked visible is.
  defp comment_mark(attachment) do
    %{
      restricted?: attachment["restricted?"] !== false,
      comment_external_id: string(attachment["comment_external_id"])
    }
  end

  defp transition(%{} = transition) do
    transition
    |> transition_values()
    |> Map.merge(%{
      # Nil on an issue staged before the fetch wrote them.
      from_category: Map.get(@categories, transition["from_category"]),
      to_category: Map.get(@categories, transition["to_category"]),
      at: datetime(transition["at"]),
      actor: person(transition["actor"])
    })
  end

  defp transition(_transition), do: nil

  defp transition_values(transition) do
    %{
      field: string(transition["field"]),
      from: string(transition["from"]),
      to: string(transition["to"]),
      from_id: string(transition["from_id"]),
      to_id: string(transition["to_id"])
    }
  end

  # A custom field keeps its value as JSON gave it.
  defp fields(%{} = fields) do
    for {id, %{} = field} <- fields, is_binary(id), into: %{} do
      {id, %{name: string(field["name"]), type: string(field["type"]), value: field["value"]}}
    end
  end

  defp fields(_fields), do: %{}

  # -- scalars ----------------------------------------------------------------

  defp list_of(values, decode_one) do
    values
    |> list()
    |> Enum.map(decode_one)
    |> Enum.reject(&is_nil/1)
  end

  defp list(values) when is_list(values), do: values
  defp list(_values), do: []

  defp string(value) when is_binary(value), do: value
  defp string(_value), do: nil

  defp number(value) when is_number(value), do: value
  defp number(_value), do: nil

  defp count(value) when is_integer(value) and value >= 0, do: value
  defp count(_value), do: nil

  defp datetime(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, at, _offset} -> at
      {:error, _reason} -> nil
    end
  end

  defp datetime(_value), do: nil

  defp date(value) when is_binary(value) do
    case Date.from_iso8601(value) do
      {:ok, date} -> date
      {:error, _reason} -> nil
    end
  end

  defp date(_value), do: nil
end
