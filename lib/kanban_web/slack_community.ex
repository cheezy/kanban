defmodule KanbanWeb.SlackCommunity do
  @moduledoc """
  The Stride community on Slack (W2973): the invite link for the "Join the
  Stride community" step on the account confirmation page.

  The link is Slack's shareable invite link for the workspace. It is
  configured by `config :kanban, :slack_community, invite_url: ...`, which
  `config/runtime.exs` sets to the Stride workspace's link, or to
  `STRIDE_SLACK_INVITE_URL` when that is set, so it can be rotated
  (deactivated and regenerated in Slack) without a code change. Stride
  never sends an invite itself: Slack's invite API needs Enterprise Grid, so
  the person enters their email on Slack's own page.

  The step shows whenever the link is valid. `docs/slack-community.md` has
  the rotation steps.
  """

  # The link is rendered into an href, so it admits no whitespace, quote,
  # angle bracket or backslash.
  @unsafe ~r/[\s"'<>`\\]/

  # slack.com or a subdomain, built only of DNS labels. URI.parse keeps a
  # backslash, an escape or an empty label inside the host, which a browser
  # would read differently ("evil.example\.slack.com" goes to evil.example),
  # so the whole host is matched rather than only its ending.
  @slack_host ~r/\A(?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.)*slack\.com\z/

  @doc """
  The configured invite link, or `nil` when it is unset or not an `https`
  link on `slack.com` or one of its subdomains.

  It re-checks the application environment, so a malformed value hides the
  step rather than rendering a broken or unsafe link.
  """
  @spec invite_url() :: String.t() | nil
  def invite_url do
    case Application.get_env(:kanban, :slack_community) do
      settings when is_list(settings) -> settings |> Keyword.get(:invite_url) |> validated()
      _settings -> nil
    end
  end

  defp validated(url) when is_binary(url) do
    url = String.trim(url)

    if url != "" and not Regex.match?(@unsafe, url) and slack_link?(URI.parse(url)),
      do: url,
      else: nil
  end

  defp validated(_url), do: nil

  defp slack_link?(%URI{scheme: "https", host: host, userinfo: nil, port: 443})
       when is_binary(host),
       do: Regex.match?(@slack_host, String.downcase(host))

  defp slack_link?(_uri), do: false
end
