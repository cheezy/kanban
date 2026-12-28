defmodule Kanban.Imports.Rewrite do
  @moduledoc """
  The rewrite of one epic group of an import run and its state machine
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 4 and 17).

  `status` holds the MVP rewrite states of section 4: `preparing`,
  `pending`, `drafted`, `signed_off` and `left_in_jira`. A rewrite moves only
  along an edge of `transitions/0`, and only by a compare-and-set update on
  the status and the draft (`draft_sha256`) it was expected to have
  (`Kanban.Imports.Queries.transition_rewrite/3`), so of two requests that
  move the same rewrite, exactly one wins and the other gets
  `{:error, :stale}`; a redraft keeps the status `drafted` but changes the
  draft, so a sign-off of the draft before it is stale too. `signed_off` and
  `left_in_jira` are final.

  The edges are the section 4 moves up to Phase 1b: the bundle is ready
  (`preparing` to `pending`), an agent drafts or redrafts (`pending` or
  `drafted` to `drafted`), a reviewer sends the draft back or discards it
  (`drafted` to `pending`) or signs it off (`drafted` to `signed_off`), a
  reviewer leaves the epic in Jira (`pending` or `drafted` to
  `left_in_jira`), and a reviewer has the bundle built again (`pending` or
  `drafted` to `preparing`), after which a rewrite that was drafted returns
  to `drafted` with its draft (`preparing` to `drafted`). The re-sync moves
  (Phase 3) are added with that feature. A rewrite starts in `preparing`, or in
  `left_in_jira` when Leave in Jira was chosen before import
  (`create_changeset/2`, `left_in_jira_changeset/2`). Each edge names the
  `Kanban.Imports.Policy` action it is checked as.

  `transition_changes/4` builds what each move writes. Leave in Jira clears
  the bundle, the draft, the coverage and the note of a Send back in the same
  update and keeps the keys, the reason, who and when; the database refuses a
  `left_in_jira` row that still holds a bundle, a draft or coverage. The source
  files the rewrite holds are deleted by its caller,
  `Kanban.Imports.Rewrites.leave_rewrite_in_jira/5`, in the same transaction.

  `held_out_keys` has the keys a bundle held out that is no longer stored,
  replaced by Rebuild or cleared by Leave in Jira, because a downloaded report
  never names those issues (`Kanban.Imports.Report.Entries`).

  `bundle_json` is the exact bytes that were hashed into `bundle_sha256`
  (computed here, never taken from the caller). `bundle_mapping_version` is
  the run's `mapping_version` it was built with, so a bundle whose mapping
  has changed since is known (`rebuild_needed?/3`). A rewrite whose bundle is
  being built again keeps the bundle it had until the new one replaces it, so
  a rebuild that cannot finish can go back to it
  (`Kanban.Imports.Rewrite.Freeze.keep_bundle/1`). While it is `preparing`
  that old bundle is never served and never drafted against.

  `stale` says the draft was written from a bundle that has been built again
  since with other content. Rebuilding a drafted rewrite sets it, so while the
  rewrite is `preparing` it also says where the frozen bundle returns it to:
  `drafted` when set, `pending` when not. It is there to be shown. What it
  refuses is a sign-off that would write a task cited only to issues the new
  bundle no longer holds (`Kanban.Imports.Rewrite.Writer.Plan`); new source
  ids are refused by the coverage worked out against the new bundle, until
  every one is covered or dropped. A new draft clears it, and the note of an
  earlier Send back, which it answers. `bundle_json`, `draft`,
  `coverage`, `send_back_note` and `left_in_jira_reason` hold untrusted Jira
  data or free text and are redacted from inspect output. `run_id`,
  `board_id`, `goal_id` and the people are set by the caller, never cast
  from params.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Kanban.Accounts.User
  alias Kanban.Boards.Board
  alias Kanban.ChangesetText
  alias Kanban.Imports.Policy
  alias Kanban.Imports.Run
  alias Kanban.Tasks.Task

  @type status :: :preparing | :pending | :drafted | :signed_off | :left_in_jira

  @type t :: %__MODULE__{}

  @statuses [:preparing, :pending, :drafted, :signed_off, :left_in_jira]

  # {from, to} => the Policy action the move is authorized as.
  @edges %{
    {:preparing, :pending} => :import,
    {:preparing, :drafted} => :import,
    {:pending, :preparing} => :sign_off,
    {:drafted, :preparing} => :sign_off,
    {:pending, :drafted} => :rewrite_api,
    {:drafted, :drafted} => :rewrite_api,
    {:drafted, :pending} => :sign_off,
    {:drafted, :signed_off} => :sign_off,
    {:pending, :left_in_jira} => :sign_off,
    {:drafted, :left_in_jira} => :sign_off
  }

  @final [:signed_off, :left_in_jira]

  # What Leave in Jira clears, in the same update.
  @cleared_on_leave [
    :bundle_json,
    :bundle_sha256,
    :draft,
    :draft_sha256,
    :coverage,
    :send_back_note
  ]

  # What Discard draft clears: the draft, and all that was about it.
  @cleared_on_discard [
    :draft,
    :draft_sha256,
    :coverage,
    :drafted_by_agent,
    :drafted_with,
    :drafted_at,
    :send_back_note
  ]

  schema "import_rewrites" do
    belongs_to :run, Run
    belongs_to :board, Board
    belongs_to :goal, Task
    field :group_key, :string
    field :round, :integer, default: 1
    field :epic_external_id, :string
    field :epic_external_key, :string
    field :status, Ecto.Enum, values: @statuses, default: :preparing
    field :bundle_json, :string, redact: true
    field :bundle_sha256, :string
    field :bundle_ready_at, :utc_datetime
    field :bundle_mapping_version, :integer, default: 0
    field :draft, :map, redact: true
    field :draft_sha256, :string
    field :coverage, :map, redact: true
    field :stale, :boolean, default: false
    field :drafted_by_agent, :string
    field :drafted_with, :string
    field :drafted_at, :utc_datetime
    field :send_back_note, :string, redact: true
    belongs_to :signed_off_by, User
    field :signed_off_at, :utc_datetime
    field :left_in_jira_reason, :string, redact: true
    belongs_to :left_in_jira_by, User
    field :left_in_jira_at, :utc_datetime
    field :held_out_keys, {:array, :string}

    timestamps(type: :utc_datetime)
  end

  @doc "Every status a rewrite can have."
  @spec statuses() :: [status()]
  def statuses, do: @statuses

  @doc """
  The allowed moves as `{from, to, action}`, `action` being the
  `Kanban.Imports.Policy` action each is authorized as.
  """
  @spec transitions() :: [{status(), status(), Policy.action()}]
  def transitions do
    @edges
    |> Enum.map(fn {{from, to}, action} -> {from, to, action} end)
    |> Enum.sort()
  end

  @doc """
  The Policy action a move from `from` to `to` is authorized as, or `:error`
  when the move is not in the table.
  """
  @spec edge(status(), status()) :: {:ok, Policy.action()} | :error
  def edge(from, to), do: Map.fetch(@edges, {from, to})

  @doc "Whether a rewrite may move from `from` to `to`."
  @spec allowed?(status(), status()) :: boolean()
  def allowed?(from, to), do: Map.has_key?(@edges, {from, to})

  @doc "Whether `status` is final (`signed_off`, `left_in_jira`): no move leaves it."
  @spec final?(status()) :: boolean()
  def final?(status), do: status in @final

  @doc """
  Whether a rewrite in `status` may still be given source files: only while
  it is `preparing`. Its bundle lists the files it holds and does not change
  once frozen, so a file stored later would be held and listed nowhere.
  """
  @spec takes_files?(status()) :: boolean()
  def takes_files?(status), do: status == :preparing

  @doc """
  Whether a rewrite's bundle must be built again, because the mapping of its
  run has changed since: the run is at another `mapping_version` than the
  one the bundle was built with. Only a rewrite an agent can still draft has
  a bundle to rebuild: a `preparing` one gets its bundle later, and a final
  one is done with it.
  """
  @spec rebuild_needed?(status(), non_neg_integer(), non_neg_integer()) :: boolean()
  def rebuild_needed?(status, bundle_version, run_version) when status in [:pending, :drafted],
    do: bundle_version != run_version

  def rebuild_needed?(_status, _bundle_version, _run_version), do: false

  @doc "The lowercase hex SHA-256 of `bytes`, as `bundle_sha256` stores it."
  @spec sha256_hex(binary()) :: String.t()
  def sha256_hex(bytes) when is_binary(bytes),
    do: :sha256 |> :crypto.hash(bytes) |> Base.encode16(case: :lower)

  @doc """
  Whether a draft that names `named` as its `send_back_note_sha256` was
  written with the note `rewrite` holds: `named` is the SHA-256 of that note,
  or the rewrite holds none. An accepted draft clears the note, so one
  written before the note, or with an earlier one, must not be taken: it
  would delete words no agent has read.
  """
  @spec answers_note?(t(), term()) :: boolean()
  def answers_note?(%__MODULE__{send_back_note: nil}, _named), do: true
  def answers_note?(%__MODULE__{send_back_note: note}, named), do: named == sha256_hex(note)

  @doc """
  What a move from `from` to `to` writes besides `status`, as a keyword list
  for `Repo.update_all/2`, stamped with `now`. Only the keys the edge takes
  are read from `changes`; any other key is ignored.

    * `preparing` to `pending` needs `:bundle_json` and `:mapping_version`,
      the run's when the bundle was built, and stores the bundle's hash and
      `bundle_ready_at` too, with the `:held_out_keys` of earlier bundles.
      `:coverage` is that of a draft sent back before the bundle was built
      again, and nil without one.
    * `preparing` to `drafted` stores the bundle the same way, and needs
      `:coverage`, the kept draft's against the new bundle, and `:stale`.
    * to `preparing` (Rebuild bundle) takes nothing: it keeps the bundle, the
      draft, its coverage and the note, and sets `stale` when the rewrite was
      `drafted`.
    * `pending` or `drafted` to `drafted` needs `:draft` (a map) and
      `:draft_sha256`, and may set `:coverage`, `:drafted_by_agent` and
      `:drafted_with`; a redraft replaces all five. Stamps `drafted_at` and
      clears `stale` and the note, which the new draft answers.
    * `drafted` to `pending` with `discard_draft: true` (Discard draft)
      deletes the draft with its coverage, who drafted it and when, and the
      note, which was about that draft. Without it (Send back) it may set
      `:send_back_note`, and the draft is kept. Both clear `stale`.
    * to `signed_off` needs `by: %User{}`, stored as `signed_off_by_id`, and
      stamps `signed_off_at`.
    * to `left_in_jira` needs `by: %User{}` and a `:left_in_jira_reason` that
      shows, may set `:held_out_keys`, stamps `left_in_jira_at` and clears the
      bundle, the draft, the coverage and the note.

  Returns `{:error, :invalid_transition}` for a move not in the table
  (every move out of a final state), `{:error, :reason_required}` for a
  missing or blank Leave in Jira reason, and `{:error, :invalid_changes}`
  when a value is not storable text (invalid UTF-8 or a NUL byte). A missing
  required key raises: it is a bug in the caller.
  """
  @spec transition_changes(status(), status(), keyword(), DateTime.t()) ::
          {:ok, keyword()} | {:error, :invalid_transition | :reason_required | :invalid_changes}
  def transition_changes(from, to, changes, %DateTime{} = now) when is_list(changes) do
    if allowed?(from, to),
      do: build_changes(from, to, changes, now),
      else: {:error, :invalid_transition}
  end

  defp build_changes(from, to, changes, now) do
    with {:ok, set} <- edge_changes(from, to, changes, now) do
      if set |> Keyword.values() |> ChangesetText.storable?(),
        do: {:ok, set},
        else: {:error, :invalid_changes}
    end
  end

  defp edge_changes(from, :preparing, _changes, _now), do: {:ok, [stale: from == :drafted]}

  defp edge_changes(:preparing, :pending, changes, now),
    do: {:ok, frozen(changes, now) ++ [coverage: Keyword.get(changes, :coverage), stale: false]}

  defp edge_changes(:preparing, :drafted, changes, now) do
    kept = [coverage: fetch_map!(changes, :coverage), stale: Keyword.fetch!(changes, :stale)]
    {:ok, frozen(changes, now) ++ kept}
  end

  defp edge_changes(_from, :drafted, changes, now) do
    {:ok,
     [
       draft: fetch_map!(changes, :draft),
       draft_sha256: fetch_binary!(changes, :draft_sha256),
       coverage: Keyword.get(changes, :coverage),
       drafted_by_agent: Keyword.get(changes, :drafted_by_agent),
       drafted_with: Keyword.get(changes, :drafted_with),
       drafted_at: now,
       send_back_note: nil,
       stale: false
     ]}
  end

  defp edge_changes(:drafted, :pending, changes, _now) do
    if Keyword.get(changes, :discard_draft, false),
      do: {:ok, [stale: false] ++ cleared(@cleared_on_discard)},
      else: {:ok, [stale: false, send_back_note: Keyword.get(changes, :send_back_note)]}
  end

  defp edge_changes(:drafted, :signed_off, changes, now),
    do: {:ok, [signed_off_by_id: fetch_user_id!(changes), signed_off_at: now]}

  defp edge_changes(_from, :left_in_jira, changes, now) do
    with {:ok, reason} <- leave_reason(Keyword.get(changes, :left_in_jira_reason)) do
      {:ok,
       [
         left_in_jira_reason: reason,
         left_in_jira_by_id: fetch_user_id!(changes),
         left_in_jira_at: now,
         held_out_keys: Keyword.get(changes, :held_out_keys),
         stale: false
       ] ++ cleared(@cleared_on_leave)}
    end
  end

  defp frozen(changes, now) do
    bundle = fetch_binary!(changes, :bundle_json)

    [
      bundle_json: bundle,
      bundle_sha256: sha256_hex(bundle),
      bundle_ready_at: now,
      held_out_keys: Keyword.get(changes, :held_out_keys),
      bundle_mapping_version: fetch_integer!(changes, :mapping_version)
    ]
  end

  defp cleared(fields), do: Enum.map(fields, &{&1, nil})

  defp leave_reason(reason) when is_binary(reason) do
    cond do
      not ChangesetText.storable?(reason) -> {:error, :invalid_changes}
      ChangesetText.visible?(reason) -> {:ok, reason}
      true -> {:error, :reason_required}
    end
  end

  defp leave_reason(_reason), do: {:error, :reason_required}

  # A missing or mistyped required value is a bug in the caller: raise.
  defp fetch_binary!(changes, key) do
    case Keyword.fetch!(changes, key) do
      value when is_binary(value) -> value
    end
  end

  defp fetch_integer!(changes, key) do
    case Keyword.fetch!(changes, key) do
      value when is_integer(value) -> value
    end
  end

  defp fetch_map!(changes, key) do
    case Keyword.fetch!(changes, key) do
      value when is_map(value) -> value
    end
  end

  defp fetch_user_id!(changes) do
    %User{id: id} = Keyword.fetch!(changes, :by)
    id
  end

  @doc """
  The changeset for a new rewrite of a group, in `preparing`: its
  `group_key`, `round` and the epic's Jira id and key. `run_id`, `board_id`
  and `goal_id` are set on the struct by the caller.
  """
  @spec create_changeset(t(), map()) :: Ecto.Changeset.t()
  def create_changeset(%__MODULE__{} = rewrite, attrs) do
    rewrite
    |> cast(attrs, [:group_key, :round, :epic_external_id, :epic_external_key])
    |> put_change(:status, :preparing)
    |> validate_group()
  end

  @doc """
  The changeset for a group left in Jira before import: a new rewrite
  created in `left_in_jira`, with no bundle or draft, its reason (which must
  show) and `left_in_jira_at`. `run_id`, `board_id` and `left_in_jira_by_id`
  are set on the struct by the caller.
  """
  @spec left_in_jira_changeset(t(), map()) :: Ecto.Changeset.t()
  def left_in_jira_changeset(%__MODULE__{} = rewrite, attrs) do
    rewrite
    |> cast(attrs, [
      :group_key,
      :round,
      :epic_external_id,
      :epic_external_key,
      :left_in_jira_reason,
      :left_in_jira_at
    ])
    |> put_change(:status, :left_in_jira)
    |> validate_required([:left_in_jira_reason, :left_in_jira_at])
    |> ChangesetText.validate_storable([:left_in_jira_reason])
    |> ChangesetText.validate_visible([:left_in_jira_reason])
    |> check_constraint(:left_in_jira_reason, name: :import_rewrites_left_in_jira_reason_check)
    |> check_constraint(:status, name: :import_rewrites_left_in_jira_cleared_check)
    |> validate_group()
  end

  defp validate_group(changeset) do
    changeset
    |> validate_required([:run_id, :board_id, :group_key, :round])
    |> ChangesetText.validate_storable([:group_key, :epic_external_id, :epic_external_key])
    |> validate_number(:round, greater_than_or_equal_to: 1)
    |> unique_constraint(:group_key, name: :import_rewrites_run_id_group_key_round_index)
    |> unique_constraint(:group_key, name: :import_rewrites_open_group_index)
    |> check_constraint(:round, name: :import_rewrites_round_check)
    |> foreign_key_constraint(:run_id)
    |> foreign_key_constraint(:board_id)
    |> foreign_key_constraint(:goal_id)
  end
end
