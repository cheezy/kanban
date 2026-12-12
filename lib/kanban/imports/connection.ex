defmodule Kanban.Imports.Connection do
  @moduledoc """
  A workspace's connection to a Jira Cloud site
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 5.3).

  `api_token` is encrypted at rest with
  `Kanban.Encryption.TolerantEncryptedBinary`, and both it and the account
  `email` are redacted from inspection, so a crash report, an Oban error or
  `dbg` never prints them. A token written under a lost or replaced
  `ENCRYPTION_KEY` loads as `:unreadable` rather than failing the row;
  `token_unreadable?/1` says so, and the import treats it as a missing token.

  Only `Kanban.Imports.Queries` loads the token. Its list queries select named
  columns, leave `api_token` nil and set the virtual `token_saved` instead.

  `site_url` must be an `https://` address on a single-label
  `*.atlassian.net` host: no other host, no further subdomain, no IP address,
  port, user info, path, query or fragment. A trailing slash and letter case
  are normalised away, so the stored value is always
  `https://<name>.atlassian.net`.

  `workspace_id` and `created_by_id` are set by the caller, never cast from
  params. `created_by_id` is recorded only and grants nothing
  (`Kanban.Imports.Policy`).
  """

  use Ecto.Schema
  use Gettext, backend: KanbanWeb.Gettext

  import Ecto.Changeset

  alias Kanban.Accounts.User
  alias Kanban.ChangesetText
  alias Kanban.Encryption.TolerantEncryptedBinary
  alias Kanban.Workspaces.Workspace

  @type t :: %__MODULE__{}

  @sources [:jira_cloud]

  # A single DNS label (1 to 63 letters, digits or inner hyphens) under
  # atlassian.net, with an optional trailing slash and nothing else.
  @site ~r/\Ahttps:\/\/([a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)\.atlassian\.net\/?\z/i

  @email ~r/\A[^@,;\s]+@[^@,;\s]+\z/

  @max_email_length 160
  @max_token_length 1024

  schema "import_connections" do
    belongs_to :workspace, Workspace
    field :source, Ecto.Enum, values: @sources, default: :jira_cloud
    field :site_url, :string
    field :email, :string, redact: true
    field :api_token, TolerantEncryptedBinary, redact: true
    field :token_saved, :boolean, virtual: true
    belongs_to :created_by, User
    field :last_used_at, :utc_datetime

    timestamps(type: :utc_datetime)
  end

  @doc "The sources a connection can read from."
  @spec sources() :: [atom()]
  def sources, do: @sources

  @doc """
  The changeset for creating or editing a connection's source, site, email
  and token.

  The site is normalised to `https://<name>.atlassian.net`. The email and
  token are trimmed. A blank token on an existing connection keeps the stored
  one; a new connection must have one.
  """
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(%__MODULE__{} = connection, attrs) do
    connection
    |> cast(attrs, [:source, :site_url, :email])
    |> trim_change(:site_url)
    |> trim_change(:email)
    |> cast_token(attrs)
    |> validate_required([:source, :site_url, :email, :api_token])
    |> ChangesetText.validate_storable([:site_url, :email, :api_token])
    |> validate_site()
    |> validate_format(:email, @email)
    |> validate_length(:email, max: @max_email_length)
    |> validate_length(:api_token, max: @max_token_length)
  end

  @doc """
  Normalises a Jira Cloud site address to `https://<name>.atlassian.net`.

  Returns `{:ok, url}`, or `:error` for anything that is not an `https://`
  address on a single-label `*.atlassian.net` host with at most a trailing
  slash after it.

  ## Examples

      iex> normalize_site("https://Acme.atlassian.net/")
      {:ok, "https://acme.atlassian.net"}

      iex> normalize_site("http://acme.atlassian.net")
      :error

  """
  @spec normalize_site(term()) :: {:ok, String.t()} | :error
  def normalize_site(site) when is_binary(site) do
    case Regex.run(@site, site, capture: :all_but_first) do
      [label] -> {:ok, "https://" <> String.downcase(label) <> ".atlassian.net"}
      nil -> :error
    end
  end

  def normalize_site(_site), do: :error

  @doc """
  Whether the stored token could not be decrypted (it loaded as
  `:unreadable`). Such a token counts as missing.
  """
  @spec token_unreadable?(t()) :: boolean()
  def token_unreadable?(%__MODULE__{api_token: :unreadable}), do: true
  def token_unreadable?(%__MODULE__{}), do: false

  # Clearing a field makes its change nil (cast turns "" into nil), so only a
  # string is trimmed and a nil change reaches validate_required.
  defp trim_change(changeset, field), do: update_change(changeset, field, &trim_value/1)

  defp trim_value(value) when is_binary(value), do: String.trim(value)
  defp trim_value(value), do: value

  # The token is put only when a non-blank string is given, so a blank token
  # field on an edit keeps the stored token.
  defp cast_token(changeset, attrs) do
    case Map.get(attrs, "api_token", Map.get(attrs, :api_token)) do
      token when is_binary(token) -> put_trimmed_token(changeset, String.trim(token))
      _blank -> changeset
    end
  end

  defp put_trimmed_token(changeset, ""), do: changeset
  defp put_trimmed_token(changeset, token), do: put_change(changeset, :api_token, token)

  defp validate_site(changeset) do
    case get_change(changeset, :site_url) do
      site when is_binary(site) -> put_site(changeset, normalize_site(site))
      _unchanged -> changeset
    end
  end

  defp put_site(changeset, {:ok, url}), do: put_change(changeset, :site_url, url)

  defp put_site(changeset, :error) do
    add_error(
      changeset,
      :site_url,
      gettext("must be a Jira Cloud address such as https://your-site.atlassian.net")
    )
  end
end
