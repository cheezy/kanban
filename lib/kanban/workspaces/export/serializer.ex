defmodule Kanban.Workspaces.Export.Serializer do
  @moduledoc """
  The versioned JSON format of a workspace export archive, shared by the
  export (`Kanban.Workspaces.Export.Writer`) and the self-host import
  (`Kanban.Workspaces.Export.Importer`).

  An archive is a zip holding `manifest.json` and one JSON array per entity in
  `entities/0`. Each row is built from an explicit field allow-list
  (`fields/1`), never from a whole struct, so a column added to a schema later
  stays out of the archive until it is listed here. Nothing that authenticates
  anyone is listed: no password or token hashes, no session or invitation
  tokens, no API tokens, no webhook secrets, and nothing from the
  Organization — not even its name — so its address and contact details can
  never appear. Users appear only as `{id, email, name}`, and only when
  something in the archive refers to them.

  An archive holds only the workspace's boards and what is on them, plus its
  member and guest rows. It leaves out, besides the secrets above:

    * delivery targets, which belong to the user who made them rather than to
      a workspace — a goal's `target_id` is not listed, so an imported goal
      has no target;
    * webhook endpoints, notifications, workspace invitations, claim-expiry
      reports, metrics and audit events, and earlier exports.

  Each attachment's bytes travel as their own zip entry,
  `attachments/<archive attachment id>` (`blob_entry_name/1`), beside the
  `attachments.json` rows that describe them. A row never holds the blob's
  storage key: the importer stores every blob under a key of its own.

  Rows keep their source ids so the importer can remap every reference; the
  importer never reuses one. `format_version/0` changes whenever a field is
  removed or changes meaning, or an entity is added. Version 2 added
  attachments; the importer still reads version 1 archives, which have no
  `attachments.json` and no blob entries, and refuses any version it does
  not know.

  Version 3 is a legal hold's export (W2883, design section 8): the same
  files limited to the hold's boards, plus `legal_hold.json` (this hold and
  its release requests, never its reason) and `legal_hold_revisions.json`
  (the earlier versions kept for this hold on those boards, without
  `hold_ids`, so no other hold is named). An ordinary export stays version 2,
  byte for byte, so older instances still import it; `format_version/0` is
  what it writes and `hold_format_version/0` what a hold's export writes. The
  importer reads both hold files' counts and ignores their rows.

  A field added to a row does not change the version: an importer that does
  not list it drops it (`decode_rows/2`), and a row written before it was
  listed imports without it. A task's `created_via` (W2760, `"mobile"` for a
  task captured in the Stride app) was added this way, so a task from an
  older archive imports with none.

  A task's `changed_files` diff is never exported, even for a task still
  awaiting review: a diff exists only to support that review, and an export
  leaves the company (W2988). Dropping it did not change the version, since
  a row without it imports with the field's default `[]`, exactly as a task
  with no diff, and this importer drops it from older archives that still
  carry it (`decode_rows/2`). So the import reads every archive as before.

  A goal's `after_goal_result` and `after_goal_attempts` are exported without
  the hook's output, which can hold secrets or internal paths and which no page
  shows: of each attempt only the keys `Kanban.Tasks.AfterGoalAttempt.exported/1`
  names leave (D596). The earlier values of both that a legal hold's revisions
  keep in `before` go through the same rule. This importer drops the output from
  older archives that carry it (`decode_rows/2`), so the version did not change.

  A task's `claimed_by_agent`, `last_signal_at` (W3167), `user_wait_kind` and
  `user_wait_started_at` (W3374) are never exported either: they record which
  agent is working a task on this instance, when it last showed signs of life
  and whether it waits for its user, not content a user edits. They are left off
  `@fields`, so no export carries them and the importer drops them from any
  archive that does (`decode_rows/2`).
  """

  alias Kanban.Tasks.AfterGoalAttempt

  @format "stride-workspace-export"
  @format_version 2
  @hold_format_version 3
  @versions [1, 2, 3]
  @blob_prefix "attachments/"
  @blob_entry_name ~r/\Aattachments\/([1-9][0-9]{0,17})\z/

  @entities [
    :boards,
    :columns,
    :labels,
    :tasks,
    :task_labels,
    :comments,
    :task_history,
    :attachments,
    :board_users,
    :workspace_members,
    :users,
    :legal_hold,
    :legal_hold_revisions
  ]

  @added_in %{attachments: 2, legal_hold: 3, legal_hold_revisions: 3}

  @fields %{
    boards: [
      :id,
      :name,
      :description,
      :ai_optimized_board,
      :read_only,
      :field_visibility,
      :inserted_at,
      :updated_at
    ],
    columns: [:id, :board_id, :name, :position, :wip_limit, :inserted_at, :updated_at],
    labels: [:id, :board_id, :name, :color, :inserted_at, :updated_at],
    task_labels: [:task_id, :label_id],
    tasks: [
      :id,
      :column_id,
      :parent_id,
      :duplicate_of_id,
      :identifier,
      :title,
      :description,
      :acceptance_criteria,
      :position,
      :type,
      :priority,
      :status,
      :complexity,
      :estimated_files,
      :why,
      :what,
      :where_context,
      :patterns_to_follow,
      :database_changes,
      :validation_rules,
      :telemetry_event,
      :metrics_to_track,
      :logging_requirements,
      :error_user_message,
      :error_on_failure,
      :key_files,
      :verification_steps,
      :behaviour_test_matrix,
      :technology_requirements,
      :pitfalls,
      :out_of_scope,
      :security_considerations,
      :testing_strategy,
      :integration_points,
      :technical_details,
      :dependencies,
      :required_capabilities,
      :assigned_to_id,
      :created_by_id,
      :created_by_agent,
      :created_via,
      :completed_at,
      :completed_by_id,
      :completed_by_agent,
      :completion_summary,
      :completion_notes,
      :claimed_at,
      :claim_expires_at,
      :actual_complexity,
      :actual_files_changed,
      :time_spent_minutes,
      :human_task,
      :needs_review,
      :review_status,
      :review_notes,
      :review_report,
      :workflow_steps,
      :explorer_result,
      :reviewer_result,
      :reviewed_by_id,
      :reviewed_at,
      :review_requested_at,
      :after_goal_status,
      :after_goal_result,
      :after_goal_attempts,
      :archived_at,
      :archive_reason,
      :archive_note,
      :archived_by_id,
      :inserted_at,
      :updated_at
    ],
    comments: [
      :id,
      :task_id,
      :author_user_id,
      :author_agent_name,
      :content,
      :edited_at,
      :mentioned_user_ids,
      :inserted_at,
      :updated_at
    ],
    task_history: [
      :id,
      :task_id,
      :type,
      :from_column,
      :to_column,
      :from_priority,
      :to_priority,
      :agent_name,
      :review_status,
      :from_user_id,
      :to_user_id,
      :inserted_at
    ],
    attachments: [
      :id,
      :task_id,
      :comment_id,
      :uploaded_by_id,
      :filename,
      :content_type,
      :byte_size,
      :sha256,
      :inserted_at
    ],
    board_users: [:board_id, :user_id, :access, :inserted_at, :updated_at],
    workspace_members: [:user_id, :role, :inserted_at, :updated_at],
    users: [:id, :email, :name],
    legal_hold: [
      :id,
      :matter_name,
      :scope_type,
      :scope_id,
      :pauses_audit_retention,
      :placed_at,
      :placed_by_id,
      :released_at,
      :release_requests
    ],
    legal_hold_revisions: [
      :id,
      :board_id,
      :entity_type,
      :entity_id,
      :task_id,
      :before,
      :changed_by_id,
      :inserted_at
    ]
  }

  @embed_fields %{
    key_files: [:file_path, :note, :position],
    verification_steps: [:step_type, :step_text, :expected_result, :position],
    behaviour_test_matrix: [
      :category,
      :behaviour,
      :test_name,
      :type,
      :status,
      :na_reason,
      :position
    ],
    release_requests: [
      :id,
      :note,
      :requested_by_id,
      :requested_at,
      :effective_at,
      :cancelled_at,
      :cancelled_by_id,
      :applied_at
    ]
  }

  @doc "The archive's format name, written to and checked in the manifest."
  @spec format() :: String.t()
  def format, do: @format

  @doc "The archive format version an ordinary export writes."
  @spec format_version() :: pos_integer()
  def format_version, do: @format_version

  @doc "The archive format version a legal hold's export writes."
  @spec hold_format_version() :: pos_integer()
  def hold_format_version, do: @hold_format_version

  @doc "Every archive format version this code reads."
  @spec format_versions() :: [pos_integer()]
  def format_versions, do: @versions

  @doc """
  The entities in an ordinary export's archive (`format_version/0`), in the
  order they are written and imported.
  """
  @spec entities() :: [atom()]
  def entities, do: entities(@format_version)

  @doc "The entities an archive of format `version` holds, in import order."
  @spec entities(pos_integer()) :: [atom()]
  def entities(version) when version in @versions,
    do: Enum.filter(@entities, &(Map.get(@added_in, &1, 1) <= version))

  @doc "The archive file name of `entity`, or of the manifest."
  @spec file_name(atom()) :: String.t()
  def file_name(:manifest), do: "manifest.json"
  def file_name(entity) when entity in @entities, do: "#{entity}.json"

  @doc """
  The JSON file names an ordinary export's archive holds: the manifest and
  one per entity. Blob entries (`blob_entry_name/1`) come on top.
  """
  @spec file_names() :: [String.t()]
  def file_names, do: file_names(@format_version)

  @doc "The JSON file names an archive of format `version` holds."
  @spec file_names(pos_integer()) :: [String.t()]
  def file_names(version) when version in @versions,
    do: [file_name(:manifest) | version |> entities() |> Enum.map(&file_name/1)]

  @doc """
  The zip entry name of the blob of the attachment with archive id `id`:
  `attachments/<id>`, the id in decimal with no leading zero.
  """
  @spec blob_entry_name(pos_integer()) :: String.t()
  def blob_entry_name(id) when is_integer(id) and id > 0,
    do: @blob_prefix <> Integer.to_string(id)

  @doc "True when the zip entry `name` lies under the blob prefix, valid or not."
  @spec blob_entry?(String.t()) :: boolean()
  def blob_entry?(name) when is_binary(name), do: String.starts_with?(name, @blob_prefix)

  @doc """
  The attachment id a blob entry `name` stands for, or `:error` unless the
  name is exactly `attachments/` and a positive decimal integer with no
  leading zero — so a directory, a nested path, `..` or an absolute path is
  never a blob entry.
  """
  @spec parse_blob_entry_name(String.t()) :: {:ok, pos_integer()} | :error
  def parse_blob_entry_name(name) when is_binary(name) do
    case Regex.run(@blob_entry_name, name, capture: :all_but_first) do
      [digits] -> {:ok, String.to_integer(digits)}
      nil -> :error
    end
  end

  @doc "The allow-listed fields of `entity`, in archive order."
  @spec fields(atom()) :: [atom()]
  def fields(entity) when entity in @entities, do: Map.fetch!(@fields, entity)

  @doc "The allow-listed fields of one of a task's embedded lists."
  @spec embed_fields(atom()) :: [atom()]
  def embed_fields(embed), do: Map.fetch!(@embed_fields, embed)

  @doc """
  Encodes one struct or map as an archive row: a map with a string key for
  every allow-listed field of `entity` and nothing else. Atoms become strings,
  timestamps ISO 8601, and a task's embedded lists their own allow-listed maps.
  """
  @spec encode_row(atom(), map()) :: map()
  def encode_row(entity, row) do
    entity
    |> fields()
    |> Map.new(fn field -> {Atom.to_string(field), dump(field, Map.fetch!(row, field))} end)
  end

  defp entity_counts(entities, counts),
    do: Map.new(entities, &{Atom.to_string(&1), Map.get(counts, &1, 0)})

  @doc """
  Encodes the manifest of a format `version` archive (default
  `format_version/0`) for `workspace_name`, with a count and a file for each
  of that version's entities. When the export left attachments out
  (`skipped`, `%{id, reason}` maps from
  `Kanban.Workspaces.Export.AttachmentBlobs.copy/2`), it lists them under
  `"skipped_attachments"`; otherwise the key is absent.
  """
  @spec encode_manifest(
          String.t(),
          %{atom() => non_neg_integer()},
          DateTime.t(),
          [%{id: pos_integer(), reason: :missing | :changed}],
          pos_integer()
        ) :: iodata()
  def encode_manifest(
        workspace_name,
        counts,
        %DateTime{} = exported_at,
        skipped \\ [],
        version \\ @format_version
      )
      when version in @versions do
    entities = entities(version)

    %{
      "format" => @format,
      "format_version" => version,
      "exported_at" => DateTime.to_iso8601(exported_at),
      "app_version" => app_version(),
      "workspace" => %{"name" => workspace_name},
      "counts" => entity_counts(entities, counts),
      "files" => Enum.map(entities, &file_name/1)
    }
    |> put_skipped(skipped)
    |> Jason.encode_to_iodata!()
  end

  # Only an export that left attachments out carries the key.
  defp put_skipped(manifest, []), do: manifest

  defp put_skipped(manifest, skipped) do
    Map.put(
      manifest,
      "skipped_attachments",
      Enum.map(skipped, &%{"id" => &1.id, "reason" => Atom.to_string(&1.reason)})
    )
  end

  @skip_reasons %{"missing" => :missing, "changed" => :changed}

  @doc """
  The attachments a manifest says its export left out
  (`"skipped_attachments"`), as `%{id, reason}` maps with `reason`
  `:missing` or `:changed`. The manifest is untrusted, so an entry of any
  other shape is ignored, and a manifest without the key has none.
  """
  @spec skipped_attachments(map()) :: [%{id: pos_integer(), reason: :missing | :changed}]
  def skipped_attachments(%{"skipped_attachments" => entries}) when is_list(entries) do
    for %{"id" => id, "reason" => reason} <- entries,
        is_integer(id) and id > 0,
        Map.has_key?(@skip_reasons, reason),
        uniq: true,
        do: %{id: id, reason: Map.fetch!(@skip_reasons, reason)}
  end

  def skipped_attachments(_manifest), do: []

  @doc """
  Decodes and checks a manifest. The format must be this one and the version
  one this code knows (`format_versions/0`), before any other file is read;
  the counts must cover that version's entities.
  """
  @spec decode_manifest(binary()) ::
          {:ok, map()} | {:error, :invalid_manifest | {:unsupported_format_version, term()}}
  def decode_manifest(binary) when is_binary(binary) do
    case Jason.decode(binary) do
      {:ok, %{"format" => @format, "format_version" => version} = manifest}
      when version in @versions ->
        validate_manifest(manifest, version)

      {:ok, %{"format" => @format, "format_version" => version}} ->
        {:error, {:unsupported_format_version, version}}

      _other ->
        {:error, :invalid_manifest}
    end
  end

  defp validate_manifest(
         %{"counts" => counts, "workspace" => %{"name" => name}} = manifest,
         version
       )
       when is_map(counts) and is_binary(name) do
    if version |> entities() |> Enum.all?(&non_neg_integer?(Map.get(counts, Atom.to_string(&1)))),
      do: {:ok, manifest},
      else: {:error, :invalid_manifest}
  end

  defp validate_manifest(_manifest, _version), do: {:error, :invalid_manifest}

  defp non_neg_integer?(value), do: is_integer(value) and value >= 0

  @doc """
  Decodes one entity file into rows. The file must be a JSON array of objects;
  each row keeps only the allow-listed keys of `entity`, so anything else in
  the archive is dropped before it reaches a changeset, and so is the output of
  a goal's after_goal attempts. Values are left for the importer's changesets
  to cast.
  """
  @spec decode_rows(atom(), binary()) :: {:ok, [map()]} | {:error, {:invalid_file, atom()}}
  def decode_rows(entity, binary) when entity in @entities and is_binary(binary) do
    keys = entity |> fields() |> Enum.map(&Atom.to_string/1)

    case decode_objects(binary) do
      {:ok, rows} -> {:ok, Enum.map(rows, &decode_row(&1, keys))}
      :error -> {:error, {:invalid_file, entity}}
    end
  end

  defp decode_row(row, keys) do
    row
    |> Map.take(keys)
    |> Map.replace_lazy("after_goal_result", &decode_attempt/1)
    |> Map.replace_lazy("after_goal_attempts", &decode_attempts/1)
  end

  # Anything but a map or a list of them is left for the cast to refuse.
  defp decode_attempts(attempts) when is_list(attempts), do: Enum.map(attempts, &decode_attempt/1)
  defp decode_attempts(attempts), do: attempts

  defp decode_attempt(%{} = attempt), do: AfterGoalAttempt.exported(attempt)
  defp decode_attempt(attempt), do: attempt

  # A JSON array of objects, or :error.
  defp decode_objects(binary) do
    with {:ok, rows} when is_list(rows) <- Jason.decode(binary),
         true <- Enum.all?(rows, &is_map/1) do
      {:ok, rows}
    else
      _invalid -> :error
    end
  end

  defp dump(embed, rows) when is_map_key(@embed_fields, embed) and is_list(rows) do
    keys = embed_fields(embed)
    Enum.map(rows, fn row -> Map.new(keys, &{Atom.to_string(&1), dump(&1, Map.get(row, &1))}) end)
  end

  defp dump(:after_goal_result, %{} = attempt), do: AfterGoalAttempt.exported(attempt)

  defp dump(:after_goal_attempts, attempts) when is_list(attempts),
    do: Enum.map(attempts, &AfterGoalAttempt.exported/1)

  # A legal hold's revision: the earlier values of a row, by column name.
  defp dump(:before, %{} = before) do
    before
    |> Map.replace_lazy("after_goal_result", &dump(:after_goal_result, &1))
    |> Map.replace_lazy("after_goal_attempts", &dump(:after_goal_attempts, &1))
  end

  defp dump(field, _value) when field in [:after_goal_result, :after_goal_attempts], do: nil

  defp dump(_field, value), do: dump_value(value)

  defp dump_value(nil), do: nil
  defp dump_value(value) when is_boolean(value), do: value
  defp dump_value(value) when is_atom(value), do: Atom.to_string(value)
  defp dump_value(%DateTime{} = value), do: DateTime.to_iso8601(value)
  defp dump_value(%NaiveDateTime{} = value), do: NaiveDateTime.to_iso8601(value)
  defp dump_value(value), do: value

  @doc false
  # Also Kanban.Workspaces.Export.Writer.HoldManifest's app_version.
  def app_version do
    case Application.spec(:kanban, :vsn) do
      nil -> nil
      vsn -> to_string(vsn)
    end
  end
end
