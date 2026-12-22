defmodule Kanban.AgentFollows.AgentFollow do
  @moduledoc """
  One user's follow of one agent. The agent is `{agent_name, owner_key}`, its
  identity in `Kanban.Agents.Agent`, never the name alone.

  Only `Kanban.AgentFollows` writes these rows: it sets the user from the
  scope and checks that the user can see the agent.
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias Kanban.ChangesetText

  @max_name_length 255
  # A user id as a string, or "none" for work with no owner.
  @owner_key ~r/\A(?:none|[1-9][0-9]{0,18})\z/

  @type t :: %__MODULE__{}

  schema "agent_follows" do
    belongs_to :user, Kanban.Accounts.User

    field :agent_name, :string
    field :owner_key, :string

    timestamps(type: :utc_datetime_usec, updated_at: false)
  end

  @doc """
  Casts the agent's identity. `user_id` is set on the struct by the context so
  a caller cannot follow on another user's behalf.
  """
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(follow, attrs) do
    follow
    |> cast(attrs, [:agent_name, :owner_key])
    |> ChangesetText.validate_storable([:agent_name, :owner_key])
    |> validate_required([:user_id, :agent_name, :owner_key])
    |> validate_length(:agent_name, max: @max_name_length, count: :codepoints)
    |> validate_format(:owner_key, @owner_key)
    |> foreign_key_constraint(:user_id)
    |> unique_constraint([:user_id, :agent_name, :owner_key])
  end
end
