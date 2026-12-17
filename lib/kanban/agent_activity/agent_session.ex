defmodule Kanban.AgentActivity.AgentSession do
  @moduledoc """
  One live agent session between tasks (`agent_sessions`).

  A row is keyed by the API token and the 64-character lowercase hex
  `session_key` the plugin sends; the raw runtime session id is never stored.
  The token, its board and its user are set by `Kanban.AgentActivity.Sessions`
  from the authenticated token, never from the signal's fields, so one token
  can never write another token's rows. `agent_name` is display text, stored
  sanitized through `Kanban.Tasks.AgentName.sanitize/1`.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Kanban.Tasks.AgentName

  @type t :: %__MODULE__{}

  @activities ~w(after_review after_goal)
  @client_max 100

  schema "agent_sessions" do
    belongs_to :api_token, Kanban.ApiTokens.ApiToken
    belongs_to :board, Kanban.Boards.Board
    belongs_to :owner, Kanban.Accounts.User

    field :session_key, :string
    field :agent_name, :string
    field :activity, :string
    field :client_plugin, :string
    field :client_version, :string
    field :last_signal_at, :utc_datetime_usec

    timestamps(type: :utc_datetime_usec)
  end

  @doc "The activities a session may report between tasks."
  @spec activities() :: [String.t()]
  def activities, do: @activities

  @doc """
  Casts a signal's fields onto a session.

  `api_token_id`, `board_id` and `owner_id` are never cast: the caller sets
  them on the struct from the authenticated token.
  """
  @spec changeset(%__MODULE__{}, map()) :: Ecto.Changeset.t()
  def changeset(session, attrs) do
    session
    |> cast(attrs, [
      :session_key,
      :agent_name,
      :activity,
      :client_plugin,
      :client_version,
      :last_signal_at
    ])
    |> validate_required([:session_key, :last_signal_at, :api_token_id, :board_id, :owner_id])
    |> validate_format(:session_key, ~r/\A[0-9a-f]{64}\z/)
    |> validate_inclusion(:activity, @activities)
    |> validate_length(:client_plugin, max: @client_max)
    |> validate_length(:client_version, max: @client_max)
    |> update_change(:agent_name, &sanitize_name/1)
    |> unique_constraint([:api_token_id, :session_key])
    |> check_constraint(:session_key, name: :agent_sessions_session_key_hex)
    |> foreign_key_constraint(:api_token_id)
    |> foreign_key_constraint(:board_id)
    |> foreign_key_constraint(:owner_id)
  end

  # A missing name stays missing; AgentName.sanitize/1 would turn it into
  # "Unknown", which the roster would then show as a real name.
  defp sanitize_name(nil), do: nil
  defp sanitize_name(name), do: AgentName.sanitize(name)
end
