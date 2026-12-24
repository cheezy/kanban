defmodule Kanban.Imports.Item do
  @moduledoc """
  One work item from an import source, in the common model the mapping,
  preview and writing steps read (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`,
  section 8). Each source turns its own shape into this struct, so Jira's raw
  JSON never leaves `Kanban.Imports.Sources.JiraCloud`.

  Every time is a UTC `DateTime`, with the source's offset already applied,
  and `due_date` and release dates are `Date`s. The struct encodes to JSON
  (staging stores it as `jsonb`), so it holds no tuples, and every atom in it
  comes from a fixed list: a link type the model does not name stays a string.

  Four fields go beyond section 8: `parent_external_key` and `parent_kind`,
  the parent's key and kind, which the fetch step (still to be written) is
  meant to fill staging's `epic_key` and `parent_key` columns from, and
  `hidden_file_ids` and `hidden_file_marks`, what the restricted comments of
  this issue may point at on another one (`Kanban.Imports.HiddenFiles`). A
  restricted comment keeps its id, author and time
  but never its text (section 20), and a file a restricted comment points
  at, or may point at, is itself `restricted?`
  (`Kanban.Imports.Sources.JiraCloud.Normalize.Files`): it is not copied,
  and its name is not sent on.

  Every string in an item is untrusted source text: show it escaped, and
  never turn it into an atom, a fetched URL or a query fragment.
  """

  @typedoc "Where an item sits in the source's hierarchy."
  @type kind :: :issue | :epic | :subtask | :initiative

  @typedoc "A status's category; `:review` comes from the section 10.3 name rule."
  @type category :: :todo | :in_progress | :review | :done

  @typedoc "A person as the source names them. `email` is often nil."
  @type person :: %{account_id: String.t() | nil, name: String.t() | nil, email: String.t() | nil}

  @type status :: %{id: String.t() | nil, name: String.t() | nil, category: category() | nil}

  @typedoc "`rank` is the place in the site's priority order: 0 for none, then 1, 2, …"
  @type priority :: %{id: String.t() | nil, name: String.t() | nil, rank: non_neg_integer() | nil}

  @type release :: %{name: String.t() | nil, release_date: Date.t() | nil}

  @type link :: %{
          type: :blocks | :duplicates | :relates | :clones | String.t() | nil,
          direction: :inward | :outward,
          external_id: String.t(),
          external_key: String.t() | nil
        }

  @type comment :: %{
          external_id: String.t() | nil,
          author: person() | nil,
          body: String.t() | nil,
          created_at: DateTime.t() | nil,
          restricted?: boolean()
        }

  @typedoc "`comment_external_id` is the one visible comment that shows the file, when one does."
  @type attachment :: %{
          external_id: String.t(),
          filename: String.t() | nil,
          url: String.t(),
          size: non_neg_integer() | nil,
          mime_type: String.t() | nil,
          author: person() | nil,
          created_at: DateTime.t() | nil,
          restricted?: boolean(),
          comment_external_id: String.t() | nil
        }

  @typedoc """
  One changed field. `from_category` and `to_category` are the categories of a
  status change's two statuses, nil for another field and for a status the
  source no longer lists.
  """
  @type transition :: %{
          field: String.t() | nil,
          from: String.t() | nil,
          to: String.t() | nil,
          from_id: String.t() | nil,
          to_id: String.t() | nil,
          from_category: category() | nil,
          to_category: category() | nil,
          at: DateTime.t() | nil,
          actor: person() | nil
        }

  @type sprint :: %{
          name: String.t() | nil,
          state: String.t() | nil,
          start_date: DateTime.t() | nil,
          end_date: DateTime.t() | nil
        }

  @type t :: %__MODULE__{
          external_id: String.t(),
          external_key: String.t(),
          external_url: String.t() | nil,
          container_ref: String.t() | nil,
          kind: kind() | nil,
          source_type: String.t() | nil,
          title: String.t() | nil,
          body: String.t() | nil,
          status: status() | nil,
          resolution: String.t() | nil,
          priority: priority() | nil,
          estimate: number() | nil,
          time_estimate_seconds: non_neg_integer() | nil,
          labels: [String.t()],
          components: [release()],
          fix_versions: [release()],
          assignee: person() | nil,
          reporter: person() | nil,
          creator: person() | nil,
          parent_external_id: String.t() | nil,
          parent_external_key: String.t() | nil,
          parent_kind: kind() | nil,
          initiative: t() | nil,
          links: [link()],
          created_at: DateTime.t() | nil,
          updated_at: DateTime.t() | nil,
          resolved_at: DateTime.t() | nil,
          due_date: Date.t() | nil,
          sprint: sprint() | nil,
          comments: [comment()],
          attachments: [attachment()],
          transitions: [transition()],
          hidden_file_ids: [String.t()],
          hidden_file_marks: [String.t()],
          restricted?: boolean(),
          fields: %{
            optional(String.t()) => %{
              name: String.t() | nil,
              type: String.t() | nil,
              value: term()
            }
          }
        }

  @derive Jason.Encoder
  @enforce_keys [:external_id, :external_key]
  # Section 8 names every field here, and the item is built once per issue
  # and staged as JSON, so a struct past the 32-key small-map size costs
  # nothing that matters.
  # credo:disable-for-next-line Credo.Check.Warning.StructFieldAmount
  defstruct [
    :external_id,
    :external_key,
    :external_url,
    :container_ref,
    :kind,
    :source_type,
    :title,
    :body,
    :status,
    :resolution,
    :priority,
    :estimate,
    :time_estimate_seconds,
    :assignee,
    :reporter,
    :creator,
    :parent_external_id,
    :parent_external_key,
    :parent_kind,
    :initiative,
    :created_at,
    :updated_at,
    :resolved_at,
    :due_date,
    :sprint,
    labels: [],
    components: [],
    fix_versions: [],
    links: [],
    comments: [],
    attachments: [],
    transitions: [],
    hidden_file_ids: [],
    hidden_file_marks: [],
    restricted?: false,
    fields: %{}
  ]
end
