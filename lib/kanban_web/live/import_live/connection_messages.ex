defmodule KanbanWeb.ImportLive.ConnectionMessages do
  @moduledoc """
  The translated messages the Connect page (`KanbanWeb.ImportLive.New`)
  shows for a **Test connection** result.

  Each Jira client error (`Kanban.Imports.Sources.JiraCloud.Client.error/0`,
  plus `:not_cloud`) maps to a fixed message. Only the site title and account
  name Jira returned, an HTTP status or a wait in seconds are interpolated:
  never the token, the email or a response body.
  """
  use Gettext, backend: KanbanWeb.Gettext

  @doc "The message for a successful test: the site and the account it is connected as."
  @spec connected(String.t(), String.t()) :: String.t()
  def connected(site, account) when is_binary(site) and is_binary(account),
    do: gettext("Connected to %{site} as %{account}.", site: site, account: account)

  @doc "The message for a test whose task stopped before it answered."
  @spec test_failed() :: String.t()
  def test_failed, do: gettext("The connection could not be tested. Please try again.")

  @doc """
  The message for a test that Jira or the client refused, by the client's
  error.
  """
  @spec source_error(term()) :: String.t()
  def source_error(:unauthorized) do
    gettext(
      "Jira did not accept this email and API token. Check both, and use a classic API token: scoped API tokens are not supported yet."
    )
  end

  def source_error(:forbidden),
    do:
      gettext(
        "Jira refused access for this account. Use an account that can browse the work to import."
      )

  def source_error(:not_found),
    do: gettext("No Jira Cloud site answered at this address. Check the site URL.")

  def source_error({:redirect, _status}),
    do: gettext("The site answered with a redirect, which is not followed. Check the site URL.")

  def source_error(:unsafe_url),
    do: gettext("This address cannot be reached safely. Check the site URL.")

  def source_error({:transport, _reason}),
    do: gettext("The site could not be reached. Check the site URL and try again.")

  def source_error({:retry_after, seconds}) when is_integer(seconds) do
    ngettext(
      "Jira is limiting requests. Try again in %{count} second.",
      "Jira is limiting requests. Try again in %{count} seconds.",
      seconds
    )
  end

  def source_error({:http_status, status}) when is_integer(status),
    do: gettext("Jira answered with an unexpected status (%{status}).", status: status)

  def source_error(:invalid_response),
    do: gettext("The answer did not come from Jira. Check the site URL.")

  def source_error(:not_cloud),
    do: gettext("This is not a Jira Cloud site. Jira Data Center is not supported yet.")

  def source_error(:token_missing),
    do:
      gettext(
        "No usable API token is saved for this connection. Delete its stored credential and connect again."
      )

  def source_error(_other), do: test_failed()
end
