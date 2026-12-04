defmodule KanbanWeb.UserLive.ConfirmationPendingTest do
  use KanbanWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Kanban.AccountsFixtures

  alias Kanban.Accounts.UserToken
  alias Kanban.Repo

  # UserSessionController puts the email and the time it was set in the signed
  # session on a registration or an unconfirmed log-in (W3019); the page never
  # reads the URL.
  defp with_session_email(conn, email, set_at \\ System.system_time(:second)) do
    init_test_session(conn, %{"confirmation_email" => email, "confirmation_email_at" => set_at})
  end

  defp assert_shown(conn, email) do
    {:ok, lv, html} = conn |> with_session_email(email) |> live(~p"/users/confirmation-pending")

    assert html =~ "Check your email"
    assert html =~ email
    refute has_element?(lv, "#resend_confirmation_form")
  end

  describe "page rendering" do
    test "confirmation pending shows the session email", %{conn: conn} do
      email = unique_user_email()
      conn = with_session_email(conn, email)

      {:ok, lv, html} = live(conn, ~p"/users/confirmation-pending")

      assert html =~ "Check your email"
      assert html =~ email
      assert html =~ "won&#39;t be able to sign in until your account is confirmed"
      assert has_element?(lv, "button", "Resend confirmation email")
      refute has_element?(lv, "#resend_confirmation_form")
    end

    test "a LiveView reconnect keeps showing the same email", %{conn: conn} do
      email = unique_user_email()
      conn = with_session_email(conn, email)

      {:ok, lv, _html} = live(conn, ~p"/users/confirmation-pending")
      assert render(lv) =~ email

      # A second mount over the same session cookie is what a reconnect does.
      {:ok, lv2, _html} = live(conn, ~p"/users/confirmation-pending")
      assert render(lv2) =~ email
    end

    test "links back to the landing page", %{conn: conn} do
      conn = with_session_email(conn, unique_user_email())
      {:ok, lv, html} = live(conn, ~p"/users/confirmation-pending")

      assert html =~ "Return to Stride"
      assert has_element?(lv, ~s{a[href="/"]}, "Return to Stride")
    end

    test "renders for a logged-in user as well", %{conn: conn} do
      user = unconfirmed_user_fixture()

      conn =
        conn
        |> log_in_user(user)
        |> Plug.Conn.put_session(:confirmation_email, user.email)
        |> Plug.Conn.put_session(:confirmation_email_at, System.system_time(:second))

      {:ok, _lv, html} = live(conn, ~p"/users/confirmation-pending")
      assert html =~ "Check your email"
      assert html =~ user.email
    end

    test "confirmation pending without a session email shows the resend form", %{conn: conn} do
      {:ok, lv, html} = live(conn, ~p"/users/confirmation-pending")

      assert html =~ "Resend confirmation email"
      assert has_element?(lv, "#resend_confirmation_form")
      refute html =~ "Check your email"
    end

    test "confirmation pending ignores an email query", %{conn: conn} do
      email = unique_user_email()

      {:ok, lv, html} = live(conn, ~p"/users/confirmation-pending?#{[email: email]}")

      assert has_element?(lv, "#resend_confirmation_form")
      refute html =~ "Check your email"
      refute html =~ email
    end

    @tag :capture_log
    test "a leftover email query never replaces the session email", %{conn: conn} do
      session_user = unconfirmed_user_fixture()
      query_user = unconfirmed_user_fixture()
      conn = with_session_email(conn, session_user.email)

      {:ok, lv, html} =
        live(conn, ~p"/users/confirmation-pending?#{[email: query_user.email]}")

      assert html =~ session_user.email
      refute html =~ query_user.email

      lv |> element("button", "Resend confirmation email") |> render_click()

      assert Repo.get_by(UserToken, user_id: session_user.id, context: "confirm")
      assert Repo.get_by(UserToken, user_id: query_user.id, context: "confirm") == nil
    end

    test "confirmation pending rejects a malformed session email", %{conn: conn} do
      oversized = String.duplicate("a", 170) <> "@example.com"

      for bad <- ["not an email", "two@@example.com", oversized, 12_345, nil] do
        {:ok, lv, html} =
          conn
          |> with_session_email(bad)
          |> live(~p"/users/confirmation-pending")

        assert has_element?(lv, "#resend_confirmation_form"),
               "expected the form for #{inspect(bad)}"

        refute html =~ "Check your email"
      end
    end

    test "an email over 160 bytes but within 160 characters is shown", %{conn: conn} do
      email = String.duplicate("é", 80) <> "@example.com"
      assert byte_size(email) > 160 and String.length(email) <= 160
      assert_shown(conn, email)

      # A base letter plus combining marks is one grapheme of many bytes; the
      # registration changeset counts graphemes, so the page must too.
      combining = String.duplicate("e" <> String.duplicate("\u0301", 8), 80) <> "@example.com"
      assert byte_size(combining) > 640 and String.length(combining) <= 160
      assert_shown(conn, combining)
    end

    test "a session email older than thirty minutes shows the resend form", %{conn: conn} do
      email = unique_user_email()
      stale = System.system_time(:second) - 31 * 60

      {:ok, lv, html} =
        conn |> with_session_email(email, stale) |> live(~p"/users/confirmation-pending")

      assert has_element?(lv, "#resend_confirmation_form")
      refute html =~ email
    end

    test "a session email without a valid set time shows the resend form", %{conn: conn} do
      email = unique_user_email()
      future = System.system_time(:second) + 10 * 60

      for set_at <- [nil, "1700000000", future] do
        {:ok, lv, html} =
          conn |> with_session_email(email, set_at) |> live(~p"/users/confirmation-pending")

        assert has_element?(lv, "#resend_confirmation_form"),
               "expected the form for #{inspect(set_at)}"

        refute html =~ email
      end

      {:ok, lv, _html} =
        conn
        |> init_test_session(%{"confirmation_email" => email})
        |> live(~p"/users/confirmation-pending")

      assert has_element?(lv, "#resend_confirmation_form")
    end

    test "a session email whose account is already confirmed shows the resend form",
         %{conn: conn} do
      user = user_fixture()

      {:ok, lv, html} =
        conn |> with_session_email(user.email) |> live(~p"/users/confirmation-pending")

      assert has_element?(lv, "#resend_confirmation_form")
      refute html =~ "Check your email"
      refute html =~ user.email
    end
  end

  describe "resend" do
    @tag :capture_log
    test "delivers confirmation instructions for an unconfirmed account", %{conn: conn} do
      user = unconfirmed_user_fixture()
      conn = with_session_email(conn, user.email)
      {:ok, lv, _html} = live(conn, ~p"/users/confirmation-pending")

      lv |> element("button", "Resend confirmation email") |> render_click()

      assert render(lv) =~ "If your email is in our system"
      assert Repo.get_by!(UserToken, user_id: user.id, context: "confirm")
    end

    test "gives the same neutral feedback for unknown emails and creates no token", %{conn: conn} do
      conn = with_session_email(conn, unique_user_email())
      {:ok, lv, _html} = live(conn, ~p"/users/confirmation-pending")

      lv |> element("button", "Resend confirmation email") |> render_click()

      assert render(lv) =~ "If your email is in our system"
      assert Repo.get_by(UserToken, context: "confirm") == nil
    end

    test "gives the same neutral feedback for an account confirmed after the page loads", %{
      conn: conn
    } do
      user = unconfirmed_user_fixture()
      conn = with_session_email(conn, user.email)
      {:ok, lv, _html} = live(conn, ~p"/users/confirmation-pending")

      user |> Ecto.Changeset.change(confirmed_at: DateTime.utc_now(:second)) |> Repo.update!()
      lv |> element("button", "Resend confirmation email") |> render_click()

      assert render(lv) =~ "If your email is in our system"
      assert Repo.get_by(UserToken, user_id: user.id, context: "confirm") == nil
    end

    test "an account deleted before the page loads still gets neutral feedback and no token",
         %{conn: conn} do
      user = unconfirmed_user_fixture()
      conn = with_session_email(conn, user.email)
      Repo.delete!(user)

      {:ok, lv, html} = live(conn, ~p"/users/confirmation-pending")
      assert html =~ "Check your email"

      lv |> element("button", "Resend confirmation email") |> render_click()

      assert render(lv) =~ "If your email is in our system"
      assert Repo.get_by(UserToken, context: "confirm") == nil
    end

    @tag :capture_log
    test "repeated resend clicks deliver each time when not throttled", %{conn: conn} do
      # Throttling now lives in the shared Kanban.RateLimit limiter (disabled in
      # the async suite; wiring covered by the async: false integration test).
      # Without an active throttle, each click delivers a fresh token.
      user = unconfirmed_user_fixture()
      conn = with_session_email(conn, user.email)
      {:ok, lv, _html} = live(conn, ~p"/users/confirmation-pending")

      lv |> element("button", "Resend confirmation email") |> render_click()
      lv |> element("button", "Resend confirmation email") |> render_click()

      assert render(lv) =~ "you will receive a new confirmation link shortly"

      tokens =
        UserToken
        |> Repo.all()
        |> Enum.filter(&(&1.user_id == user.id and &1.context == "confirm"))

      assert length(tokens) == 2
    end
  end

  describe "email-entry resend" do
    @tag :capture_log
    test "delivers instructions and flips to the pending state for a submitted email", %{
      conn: conn
    } do
      user = unconfirmed_user_fixture()
      {:ok, lv, _html} = live(conn, ~p"/users/confirmation-pending")

      lv
      |> form("#resend_confirmation_form", user: %{email: user.email})
      |> render_submit()

      html = render(lv)
      assert html =~ "If your email is in our system"
      assert html =~ "Check your email"
      assert html =~ user.email
      assert Repo.get_by!(UserToken, user_id: user.id, context: "confirm")
    end

    test "gives neutral feedback for an unknown submitted email and creates no token", %{
      conn: conn
    } do
      {:ok, lv, _html} = live(conn, ~p"/users/confirmation-pending")

      lv
      |> form("#resend_confirmation_form", user: %{email: unique_user_email()})
      |> render_submit()

      assert render(lv) =~ "If your email is in our system"
      assert Repo.get_by(UserToken, context: "confirm") == nil
    end

    test "gives neutral feedback for an already-confirmed submitted email", %{conn: conn} do
      user = user_fixture()
      {:ok, lv, _html} = live(conn, ~p"/users/confirmation-pending")

      lv
      |> form("#resend_confirmation_form", user: %{email: user.email})
      |> render_submit()

      assert render(lv) =~ "If your email is in our system"
      assert Repo.get_by(UserToken, user_id: user.id, context: "confirm") == nil
    end

    @tag :capture_log
    test "a resend without an active throttle sends another confirmation email",
         %{conn: conn} do
      # Per-request throttling now lives in the shared Kanban.RateLimit limiter
      # (disabled in the async suite; wiring covered by the async: false
      # rate-limit integration test). Without an active throttle, the resend
      # button issues another confirmation token.
      user = unconfirmed_user_fixture()
      {:ok, lv, _html} = live(conn, ~p"/users/confirmation-pending")

      lv
      |> form("#resend_confirmation_form", user: %{email: user.email})
      |> render_submit()

      lv |> element("button", "Resend confirmation email") |> render_click()

      assert render(lv) =~
               "you will receive a new confirmation link shortly"

      tokens =
        UserToken
        |> Repo.all()
        |> Enum.filter(&(&1.user_id == user.id and &1.context == "confirm"))

      assert length(tokens) == 2
    end

    @tag :capture_log
    test "accepts a submitted email over 160 bytes but within 160 characters", %{conn: conn} do
      user = unconfirmed_user_fixture(%{email: String.duplicate("é", 80) <> "@example.com"})
      {:ok, lv, _html} = live(conn, ~p"/users/confirmation-pending")

      lv
      |> form("#resend_confirmation_form", user: %{email: user.email})
      |> render_submit()

      html = render(lv)
      refute html =~ "Enter a valid email address"
      assert html =~ "Check your email"
      assert Repo.get_by!(UserToken, user_id: user.id, context: "confirm")
    end

    test "rejects a malformed submit without sending", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/confirmation-pending")

      lv
      |> form("#resend_confirmation_form", user: %{email: "not an email"})
      |> render_submit()

      html = render(lv)
      assert html =~ "Enter a valid email address"
      refute html =~ "Check your email"
      assert Repo.get_by(UserToken, context: "confirm") == nil
    end
  end
end
