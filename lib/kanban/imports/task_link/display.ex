defmodule Kanban.Imports.TaskLink.Display do
  @moduledoc """
  A task's import link as the task view shows it
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 12): the "Imported from
  PAY-88" line and the panel of the issue's data that has no Stride field.

  The writer already removes every `accountId` / `emailAddress` key before a
  link is stored (`Kanban.Imports.TaskLink.strip_personal_ids/1`). The
  unmapped data is still untrusted Jira text, so `scrub/1` runs again at
  display time and also removes what key-stripping cannot reach: an email
  address or a Jira account id inside a value or a key, an `[~accountid:…]`
  mention, and the `accountId=` parameter of a user's `self` URL. Each is
  replaced with `redacted/0`.

  Keys are kept as strings, never turned into atoms, and no value is fetched
  or built into a query. `browse_url/1` and `file_url/2` are the only URLs
  built from a link, and only from a site, a key and a file id that pass the
  same checks the import used.
  """

  alias Kanban.Accounts.Scope
  alias Kanban.Columns.Column
  alias Kanban.Imports.Connection
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Sources.JiraCloud
  alias Kanban.Imports.TaskLink
  alias Kanban.Tasks.Task

  @redacted "•••"

  # What Kanban.Imports.Sources.JiraCloud.Client.download/4 takes too.
  @attachment_id ~r/\A[0-9]{1,19}\z/

  # Keys whose name, lowercased with everything but letters and digits
  # removed, names an account id or an email address in any spelling.
  @personal_keys ~w(accountid emailaddress email)

  @uuid "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}"

  # Order matters: a mention is replaced whole before its inner
  # `accountid:` token, and the account id formats before an email address.
  # Jira account ids come as 24 hex digits, as `<prefix>:<uuid>` (a numeric
  # prefix for an Atlassian account, `qm` for a Service Management customer,
  # which adds a second `:<uuid>`), with `:` or its encoding `%3A`.
  #
  # Every repeat is bounded (an email to RFC 5321's part lengths) or
  # possessive, so a long run of Jira text costs linear time rather than
  # quadratic backtracking.
  # A byte list (`<<97, 110, …>>`, how the writer keeps a value it could not
  # store as text) is hidden whole, since its bytes can spell an address.
  @patterns [
    {~r/\[~accountid:[^\]]{0,200}\]/i, @redacted},
    {~r/accountid:[^\s\]]{1,200}/i, @redacted},
    {~r/(accountid=)[^&#\s"']{0,200}/i, "\\1" <> @redacted},
    {~r/\b[a-z0-9]{1,10}(?::|%3A)#{@uuid}(?:(?::|%3A)#{@uuid})?\b/i, @redacted},
    {~r/\b[0-9a-f]{24}\b/i, @redacted},
    {~r/<<\d{1,3}(?:,\s?\d{1,3})*+(?:,\s?\.\.\.)?>>/, @redacted},
    {~r/[\w.+-]{1,64}(?:@|%40)[\w-]{1,63}(?:\.[\w-]{1,63}){1,8}/u, @redacted}
  ]

  @doc "The text that replaces a removed email address or account id."
  @spec redacted() :: String.t()
  def redacted, do: @redacted

  @doc """
  The import link of `task`, with its unmapped data scrubbed (`scrub/1`), or
  nil when the task was not imported, its link belongs to another board, or
  its column is not loaded.

  The link is shown to anyone who can see the task (section 12), so this
  checks no import rights and writes no audit row: the caller has already
  decided the task may be seen. `scope` may be nil.
  """
  @spec task_link_for(Scope.t() | nil, Task.t() | term()) :: TaskLink.t() | nil
  def task_link_for(_scope, %Task{id: task_id, column: %Column{board_id: board_id}})
      when is_integer(task_id) and is_integer(board_id) do
    case Queries.get_task_link(task_id, board_id) do
      %TaskLink{} = link -> %{link | unmapped: scrub(link.unmapped)}
      nil -> nil
    end
  end

  def task_link_for(_scope, _task), do: nil

  @doc """
  Removes Jira email addresses and account ids from `value` at any depth.

  Drops each key that names an account id or an email address, in any case or
  spelling, and replaces an email address, an account id, an
  `[~accountid:…]` mention or an `accountId=` URL parameter inside any other
  key or string with `redacted/0`. Keys come back as strings. Lists are
  walked; numbers, booleans and nil are kept. A string the writer stored
  Base64-encoded (`%{"base64" => …}`) comes back decoded, without NUL bytes
  or invalid UTF-8, and redacted like any other.

  Two keys that redact to the same text (two email-address keys, say) become
  one key, and only one of their values is kept: the panel then shows fewer
  entries, never a personal id.
  """
  @spec scrub(term()) :: term()
  def scrub(value), do: value |> TaskLink.strip_personal_ids() |> scrub_value()

  @doc """
  Replaces every email address, Jira account id, `[~accountid:…]` mention and
  `accountId=` URL parameter in `text` with `redacted/0`.
  """
  @spec redact(String.t()) :: String.t()
  def redact(text) when is_binary(text) do
    Enum.reduce(@patterns, text, fn {pattern, replacement}, acc ->
      Regex.replace(pattern, acc, replacement)
    end)
  end

  @doc """
  The Jira issue page of `link`, or nil when its site is not a Jira Cloud
  site in the form the import stores (`https://<name>.atlassian.net`) or its
  key is not a Jira issue key.
  """
  @spec browse_url(TaskLink.t()) :: String.t() | nil
  def browse_url(%TaskLink{source_site: site, key: key}) when is_binary(site) do
    with {:ok, ^site} <- Connection.normalize_site(site),
         true <- JiraCloud.issue_key?(key) do
      site <> "/browse/" <> key
    else
      _invalid -> nil
    end
  end

  def browse_url(_link), do: nil

  @doc """
  Where Jira serves the attachment `external_id` of `link`'s issue to someone
  signed in there, or nil when the link's site is not one `browse_url/1`
  takes or the id is not a Jira attachment id. The address Jira gave for the
  file is never used.
  """
  @spec file_url(TaskLink.t(), String.t()) :: String.t() | nil
  def file_url(%TaskLink{source_site: site}, external_id)
      when is_binary(site) and is_binary(external_id) do
    with {:ok, ^site} <- Connection.normalize_site(site),
         true <- Regex.match?(@attachment_id, external_id) do
      site <> "/rest/api/3/attachment/content/" <> external_id
    else
      _invalid -> nil
    end
  end

  def file_url(_link, _external_id), do: nil

  defp scrub_value(%_{} = struct), do: struct

  # The writer keeps a string holding a NUL byte or invalid UTF-8 as
  # %{"base64" => …} (Kanban.Imports.Mapping.Apply). Decode it, drop what
  # cannot be shown, and redact the text, so encoding never hides an email.
  defp scrub_value(%{"base64" => encoded} = map) when map_size(map) == 1 and is_binary(encoded) do
    case Base.decode64(encoded) do
      {:ok, raw} -> raw |> String.replace_invalid("") |> String.replace(<<0>>, "") |> redact()
      :error -> @redacted
    end
  end

  defp scrub_value(map) when is_map(map) do
    for {key, value} <- map, text = key_text(key), not personal_key?(text), into: %{} do
      {redact(text), scrub_value(value)}
    end
  end

  defp scrub_value(list) when is_list(list), do: Enum.map(list, &scrub_value/1)
  defp scrub_value(text) when is_binary(text), do: redact(text)
  defp scrub_value(value), do: value

  defp key_text(key) when is_binary(key), do: key
  defp key_text(key) when is_atom(key) or is_number(key), do: to_string(key)
  defp key_text(key), do: inspect(key)

  defp personal_key?(key) do
    String.downcase(key) |> String.replace(~r/[^a-z0-9]/, "") |> then(&(&1 in @personal_keys))
  end
end
