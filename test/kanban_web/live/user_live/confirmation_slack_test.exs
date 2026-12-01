defmodule KanbanWeb.UserLive.ConfirmationSlackTest do
  @moduledoc """
  The "Join the Stride community" step on the confirmation page (W2973). It
  needs a valid invite link in the application environment and the
  `:slack_community` flag, both global, so this module is not async (the
  rest of the page's tests are, in `confirmation_test.exs`).
  """
  use KanbanWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Kanban.AccountsFixtures

  alias Kanban.Accounts
  alias Kanban.FeatureFlags

  @flag :slack_community
  @url "https://join.slack.com/t/example/shared_invite/zt-test"
  @link ~s{a#slack-community-link[href="#{@url}"][target="_blank"][rel="noopener noreferrer"]}

  setup do
    saved = Application.fetch_env(:kanban, :slack_community)

    on_exit(fn ->
      case saved do
        {:ok, value} -> Application.put_env(:kanban, :slack_community, value)
        :error -> Application.delete_env(:kanban, :slack_community)
      end
    end)

    Application.delete_env(:kanban, :slack_community)
    %{user: unconfirmed_user_fixture()}
  end

  defp configure(url), do: Application.put_env(:kanban, :slack_community, invite_url: url)

  defp confirmation_path(user) do
    token =
      extract_user_token(fn url -> Accounts.deliver_user_confirmation_instructions(user, url) end)

    ~p"/users/confirm/#{token}"
  end

  defp confirmed_view(conn, user) do
    {:ok, lv, _html} = live(conn, confirmation_path(user))
    assert render(lv) =~ "Your account is confirmed"
    lv
  end

  defp confirmed_view_with_locale(conn, user) do
    {:ok, lv, _html} = live(conn, confirmation_path(user))
    assert render(lv) =~ "Ihr Konto ist bestätigt"
    lv
  end

  test "confirmed page renders the Slack call to action with the configured href, target=_blank and rel=noopener noreferrer when configured and flagged on",
       %{conn: conn, user: user} do
    configure(@url)
    FeatureFlags.enable_for_everyone(@flag)

    lv = confirmed_view(conn, user)

    assert has_element?(lv, @link, "Join the Stride community on Slack")
    assert has_element?(lv, "li", "Join the Stride community")

    html = render(lv)

    assert :binary.match(html, "Add your team") < :binary.match(html, "Join the Stride community"),
           "the Slack step comes after Add your team"
  end

  test "the call to action is translated", %{conn: conn, user: user} do
    configure(@url)
    FeatureFlags.enable_for_everyone(@flag)

    conn = conn |> init_test_session(%{}) |> Plug.Conn.put_session(:locale, "de")
    lv = confirmed_view_with_locale(conn, user)

    assert has_element?(lv, @link, "Der Stride-Community auf Slack beitreten")
    assert has_element?(lv, "li", "Treten Sie der Stride-Community bei")
  end

  # A viewport cannot be measured here, so this pins the CSS that lets the
  # longest labels wrap inside a 320px phone instead of overflowing it: the
  # link sizes to its text and may break lines, and the step body may shrink.
  # The Tidewave browser check measured no overflow at 320 and 375px.
  for {locale, heading, label} <- [
        {"de", "Ihr Konto ist bestätigt", "Der Stride-Community auf Slack beitreten"},
        {"ja", "アカウントが確認されました", "Slack の Stride コミュニティに参加する"}
      ] do
    test "the #{locale} call to action can wrap on a phone-width screen", %{conn: conn} do
      configure(@url)
      FeatureFlags.enable_for_everyone(@flag)

      conn = conn |> init_test_session(%{}) |> Plug.Conn.put_session(:locale, unquote(locale))
      {:ok, lv, _html} = live(conn, confirmation_path(unconfirmed_user_fixture()))
      assert render(lv) =~ unquote(heading)

      assert has_element?(
               lv,
               ~s{a#slack-community-link[style*="width: fit-content"]},
               unquote(label)
             )

      refute has_element?(lv, ~s{a#slack-community-link[style*="nowrap"]})
      assert has_element?(lv, ~s{li div[style*="min-width: 0"]}, unquote(label))
    end
  end

  test "confirmed page omits the call to action when the URL is unset", %{conn: conn, user: user} do
    FeatureFlags.enable_for_everyone(@flag)

    lv = confirmed_view(conn, user)

    refute has_element?(lv, "#slack-community-link")
    refute render(lv) =~ "Join the Stride community"
  end

  test "confirmed page omits the call to action when the URL is not a valid Slack link", %{
    conn: conn,
    user: user
  } do
    configure("http://join.slack.com/t/example/shared_invite/zt-test")
    FeatureFlags.enable_for_everyone(@flag)

    lv = confirmed_view(conn, user)

    refute has_element?(lv, "#slack-community-link")
  end

  test "confirmed page omits the call to action when the flag is off", %{conn: conn, user: user} do
    configure(@url)

    lv = confirmed_view(conn, user)

    refute has_element?(lv, "#slack-community-link")
    refute render(lv) =~ "Join the Stride community"
  end

  test "the unconfirmed state never shows the call to action", %{conn: conn, user: user} do
    configure(@url)
    FeatureFlags.enable_for_everyone(@flag)

    # The disconnected render is the "Confirming your account…" state.
    html = conn |> get(confirmation_path(user)) |> html_response(200)

    assert html =~ "Confirming your account"
    refute html =~ "slack-community-link"
    refute html =~ "Join the Stride community"
  end
end
