defmodule KanbanWeb.UserSessionControllerTest do
  use KanbanWeb.ConnCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.TelemetryHelpers

  alias Kanban.Accounts

  setup do
    %{unconfirmed_user: unconfirmed_user_fixture(), user: user_fixture()}
  end

  describe "POST /users/register" do
    test "registers the user, sends a confirmation email, and does not log them in", %{conn: conn} do
      email = unique_user_email()

      conn =
        post(conn, ~p"/users/register", %{
          "user" => %{"email" => email, "password" => valid_user_password()}
        })

      refute get_session(conn, :user_token)
      assert redirected_to(conn) == ~p"/users/confirmation-pending"
      assert get_session(conn, :confirmation_email) == email

      user = Kanban.Repo.get_by!(Kanban.Accounts.User, email: email)

      assert Kanban.Repo.get_by!(Kanban.Accounts.UserToken,
               user_id: user.id,
               context: "confirm"
             )
    end

    # W3019: the Meta Pixel sends the whole page address with every hit, so
    # the email travels in the signed session and never in the URL.
    test "register redirects to /users/confirmation-pending with no query", %{conn: conn} do
      email = unique_user_email()

      conn =
        post(conn, ~p"/users/register", %{
          "user" => %{"email" => email, "password" => valid_user_password()}
        })

      path = redirected_to(conn)
      assert path == "/users/confirmation-pending"
      assert URI.parse(path).query == nil
      refute path =~ email
      assert get_session(conn, :confirmation_email) == email
      set_at = get_session(conn, :confirmation_email_at)
      assert is_integer(set_at)
      assert abs(System.system_time(:second) - set_at) < 5

      page = conn |> recycle() |> get(path) |> html_response(200)
      assert page =~ "Check your email"
      assert page =~ email
    end

    test "a second sign-up in the same browser replaces the first email", %{conn: conn} do
      first = unique_user_email()
      second = unique_user_email()

      conn =
        post(conn, ~p"/users/register", %{
          "user" => %{"email" => first, "password" => valid_user_password()}
        })

      assert get_session(conn, :confirmation_email) == first

      conn =
        conn
        |> recycle()
        |> post(~p"/users/register", %{
          "user" => %{"email" => second, "password" => valid_user_password()}
        })

      assert get_session(conn, :confirmation_email) == second

      page = conn |> recycle() |> get(redirected_to(conn)) |> html_response(200)
      assert page =~ second
      refute page =~ first
    end

    test "a failed registration puts no email in the session", %{conn: conn} do
      conn =
        post(conn, ~p"/users/register", %{
          "user" => %{"email" => "invalid", "password" => "short"}
        })

      assert get_session(conn, :confirmation_email) == nil
    end

    test "returns error flash with invalid data", %{conn: conn} do
      conn =
        post(conn, ~p"/users/register", %{
          "user" => %{"email" => "invalid", "password" => "short"}
        })

      assert redirected_to(conn) == ~p"/users/register"

      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~
               "An error occurred during registration"
    end

    # W2897: the one-shot flag that makes confirmation-pending send the Umami
    # signup event.
    test "a successful registration marks the next page to send one signup event",
         %{conn: conn} do
      conn =
        post(conn, ~p"/users/register", %{
          "user" => %{"email" => unique_user_email(), "password" => valid_user_password()}
        })

      assert Phoenix.Flash.get(conn.assigns.flash, :analytics_signup) == true
    end

    test "a failed registration sends no signup event", %{conn: conn} do
      conn =
        post(conn, ~p"/users/register", %{
          "user" => %{"email" => "invalid", "password" => "short"}
        })

      assert redirected_to(conn) == ~p"/users/register"
      assert Phoenix.Flash.get(conn.assigns.flash, :analytics_signup) == nil
    end
  end

  describe "POST /users/log-in - email and password" do
    test "logs the user in", %{conn: conn, user: user} do
      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{"email" => user.email, "password" => valid_user_password()}
        })

      assert get_session(conn, :user_token)
      assert redirected_to(conn) == ~p"/boards"

      conn = get(conn, ~p"/boards")
      response = html_response(conn, 200)
      assert response =~ user.email
      assert response =~ ~p"/users/settings"
      assert response =~ ~p"/users/log-out"
    end

    test "logs the user in with remember me", %{conn: conn, user: user} do
      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{
            "email" => user.email,
            "password" => valid_user_password(),
            "remember_me" => "true"
          }
        })

      assert conn.resp_cookies["_kanban_web_user_remember_me"]
      assert redirected_to(conn) == ~p"/boards"
    end

    test "session cookie is not Secure in the test/dev env so http still works (D158)",
         %{conn: conn, user: user} do
      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{"email" => user.email, "password" => valid_user_password()}
        })

      # The session cookie is written on login; its Secure flag is config-gated
      # (config :kanban, :session_cookie_secure), true only in prod, so dev/test
      # over http keep a working (non-Secure) session cookie.
      session_cookie = conn.resp_cookies["_kanban_key"]
      assert session_cookie
      refute Map.get(session_cookie, :secure)
    end

    test "logs the user in with return to", %{conn: conn, user: user} do
      conn =
        conn
        |> init_test_session(user_return_to: "/foo/bar")
        |> post(~p"/users/log-in", %{
          "user" => %{
            "email" => user.email,
            "password" => valid_user_password()
          }
        })

      assert redirected_to(conn) == "/foo/bar"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "Welcome back!"
    end

    test "redirects to login page with invalid credentials", %{conn: conn, user: user} do
      conn =
        post(conn, ~p"/users/log-in?mode=password", %{
          "user" => %{"email" => user.email, "password" => "invalid_password"}
        })

      assert Phoenix.Flash.get(conn.assigns.flash, :error) == "Invalid email or password"
      assert redirected_to(conn) == ~p"/users/log-in"
    end

    test "refuses a disabled user holding valid credentials", %{conn: conn, user: user} do
      {:ok, _} = Accounts.disable_user(user, admin_fixture())

      conn =
        post(conn, ~p"/users/log-in?mode=password", %{
          "user" => %{"email" => user.email, "password" => valid_user_password()}
        })

      assert redirected_to(conn) == ~p"/users/log-in"
      refute get_session(conn, :user_token)
    end

    # The refusal must be indistinguishable from a wrong password, or it
    # discloses that the address belongs to a real, disabled account.
    test "refuses a disabled user with the same response as a wrong password", %{user: user} do
      {:ok, _} = Accounts.disable_user(user, admin_fixture())

      disabled_conn =
        post(build_conn(), ~p"/users/log-in?mode=password", %{
          "user" => %{"email" => user.email, "password" => valid_user_password()}
        })

      unknown_conn =
        post(build_conn(), ~p"/users/log-in?mode=password", %{
          "user" => %{
            "email" => "unknown#{System.unique_integer()}@example.com",
            "password" => valid_user_password()
          }
        })

      assert Phoenix.Flash.get(disabled_conn.assigns.flash, :error) ==
               Phoenix.Flash.get(unknown_conn.assigns.flash, :error)

      assert redirected_to(disabled_conn) == redirected_to(unknown_conn)
      refute get_session(disabled_conn, :user_token)
    end

    # Pins the precedence: the disabled refusal must win over the unconfirmed
    # branch, which redirects to a distinct page and so discloses the account.
    test "refuses a user who is both unconfirmed and disabled without disclosing them", %{
      conn: conn,
      unconfirmed_user: unconfirmed_user
    } do
      {:ok, _} = Accounts.disable_user(unconfirmed_user, admin_fixture())

      conn =
        post(conn, ~p"/users/log-in?mode=password", %{
          "user" => %{"email" => unconfirmed_user.email, "password" => valid_user_password()}
        })

      assert Phoenix.Flash.get(conn.assigns.flash, :error) == "Invalid email or password"
      assert redirected_to(conn) == ~p"/users/log-in"
      refute get_session(conn, :user_token)
    end

    test "logs in a user again once they are re-enabled", %{conn: conn, user: user} do
      {:ok, disabled} = Accounts.disable_user(user, admin_fixture())
      {:ok, _} = Accounts.enable_user(disabled, admin_fixture())

      conn =
        post(conn, ~p"/users/log-in?mode=password", %{
          "user" => %{"email" => user.email, "password" => valid_user_password()}
        })

      assert get_session(conn, :user_token)
      assert redirected_to(conn) == ~p"/boards"
    end

    test "redirects to login page with an unknown email", %{conn: conn} do
      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{
            "email" => "unknown#{System.unique_integer()}@example.com",
            "password" => valid_user_password()
          }
        })

      refute get_session(conn, :user_token)
      assert Phoenix.Flash.get(conn.assigns.flash, :error) == "Invalid email or password"
      assert redirected_to(conn) == ~p"/users/log-in"
    end

    test "redirects an unconfirmed user with valid credentials to the confirmation-pending page",
         %{
           conn: conn,
           unconfirmed_user: unconfirmed_user
         } do
      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{"email" => unconfirmed_user.email, "password" => valid_user_password()}
        })

      refute get_session(conn, :user_token)

      assert redirected_to(conn) == ~p"/users/confirmation-pending"
      assert get_session(conn, :confirmation_email) == unconfirmed_user.email

      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~
               "confirm your account before signing in"
    end

    test "unconfirmed log-in redirects to /users/confirmation-pending with no query", %{
      conn: conn,
      unconfirmed_user: unconfirmed_user
    } do
      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{"email" => unconfirmed_user.email, "password" => valid_user_password()}
        })

      path = redirected_to(conn)
      assert path == "/users/confirmation-pending"
      assert URI.parse(path).query == nil
      refute path =~ unconfirmed_user.email

      page = conn |> recycle() |> get(path) |> html_response(200)
      assert page =~ "Check your email"
      assert page =~ unconfirmed_user.email
    end

    test "an unconfirmed log-in replaces an earlier sign-up's session email", %{
      conn: conn,
      unconfirmed_user: unconfirmed_user
    } do
      conn =
        conn
        |> init_test_session(%{"confirmation_email" => unique_user_email()})
        |> post(~p"/users/log-in", %{
          "user" => %{"email" => unconfirmed_user.email, "password" => valid_user_password()}
        })

      assert get_session(conn, :confirmation_email) == unconfirmed_user.email
    end

    test "a wrong password puts no email in the session", %{
      conn: conn,
      unconfirmed_user: unconfirmed_user
    } do
      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{"email" => unconfirmed_user.email, "password" => "wrong password"}
        })

      assert redirected_to(conn) == ~p"/users/log-in"
      assert get_session(conn, :confirmation_email) == nil
    end

    test "carries an unconfirmed email containing a plus sign in the session", %{conn: conn} do
      email = "user+tag#{System.unique_integer()}@example.com"
      unconfirmed_user_fixture(email: email)

      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{"email" => email, "password" => valid_user_password()}
        })

      refute get_session(conn, :user_token)
      assert redirected_to(conn) == ~p"/users/confirmation-pending"
      assert get_session(conn, :confirmation_email) == email
    end

    test "renders the unconfirmed denial message on the confirmation-pending page", %{
      conn: conn,
      unconfirmed_user: unconfirmed_user
    } do
      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{"email" => unconfirmed_user.email, "password" => valid_user_password()}
        })

      conn = get(conn, redirected_to(conn))
      response = html_response(conn, 200)

      assert response =~ "You must confirm your account before signing in."
      assert response =~ "Resend confirmation email"
    end

    test "renders the invalid-credentials message on the login page", %{conn: conn, user: user} do
      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{"email" => user.email, "password" => "invalid_password"}
        })

      conn = get(conn, ~p"/users/log-in")
      assert html_response(conn, 200) =~ "Invalid email or password"
    end

    test "does not issue a remember-me cookie for an unconfirmed user", %{
      conn: conn,
      unconfirmed_user: unconfirmed_user
    } do
      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{
            "email" => unconfirmed_user.email,
            "password" => valid_user_password(),
            "remember_me" => "true"
          }
        })

      refute conn.resp_cookies["_kanban_web_user_remember_me"]
      refute get_session(conn, :user_token)
    end

    test "does not log in an unconfirmed user via the _action confirmed path", %{
      conn: conn,
      unconfirmed_user: unconfirmed_user
    } do
      conn =
        post(conn, ~p"/users/log-in", %{
          "_action" => "confirmed",
          "user" => %{"email" => unconfirmed_user.email, "password" => valid_user_password()}
        })

      refute get_session(conn, :user_token)

      assert redirected_to(conn) == ~p"/users/confirmation-pending"
      assert get_session(conn, :confirmation_email) == unconfirmed_user.email

      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~
               "confirm your account before signing in"
    end

    test "logs in a confirmed user via the _action confirmed path", %{conn: conn, user: user} do
      conn =
        post(conn, ~p"/users/log-in", %{
          "_action" => "confirmed",
          "user" => %{"email" => user.email, "password" => valid_user_password()}
        })

      assert get_session(conn, :user_token)
      assert redirected_to(conn) == ~p"/boards"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "User confirmed successfully."
    end
  end

  describe "POST /users/update-password — sudo gate (D155)" do
    test "a recently-authenticated (in-sudo) session can change the password", %{
      conn: conn,
      user: user
    } do
      new_password = "a new valid password"

      conn =
        conn
        |> log_in_user(user)
        |> post(~p"/users/update-password", %{
          "user" => %{
            "email" => user.email,
            "password" => new_password,
            "password_confirmation" => new_password
          }
        })

      assert redirected_to(conn) == ~p"/users/settings"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "Password updated successfully!"
      assert Accounts.get_user_by_email_and_password(user.email, new_password)
    end

    test "emits password_changed and sessions_revoked for the user", %{conn: conn, user: user} do
      new_password = "a new valid password"
      conn = log_in_user(conn, user)
      attach_telemetry([[:kanban, :user, :password_changed], [:kanban, :user, :sessions_revoked]])

      post(conn, ~p"/users/update-password", %{
        "user" => %{
          "email" => user.email,
          "password" => new_password,
          "password_confirmation" => new_password
        }
      })

      assert_received {:telemetry_event, [:kanban, :user, :password_changed], %{count: 1},
                       %{user_id: changed_id}}

      assert_received {:telemetry_event, [:kanban, :user, :sessions_revoked], %{count: count},
                       %{user_id: revoked_id}}

      assert changed_id == user.id
      assert revoked_id == user.id
      assert count >= 1
    end

    test "a session older than the sudo window is bounced to re-authenticate and does not change the password",
         %{conn: conn, user: user} do
      stale = DateTime.utc_now(:second) |> DateTime.add(-11, :minute)
      new_password = "a new valid password"

      conn =
        conn
        |> log_in_user(user, token_authenticated_at: stale)
        |> post(~p"/users/update-password", %{
          "user" => %{
            "email" => user.email,
            "password" => new_password,
            "password_confirmation" => new_password
          }
        })

      assert redirected_to(conn) == ~p"/users/log-in"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "re-authenticate"
      # The password was NOT changed — the old one still authenticates.
      assert Accounts.get_user_by_email_and_password(user.email, valid_user_password())
      refute Accounts.get_user_by_email_and_password(user.email, new_password)
    end
  end

  describe "DELETE /users/log-out" do
    test "logs the user out", %{conn: conn, user: user} do
      conn = conn |> log_in_user(user) |> delete(~p"/users/log-out")
      assert redirected_to(conn) == ~p"/"
      refute get_session(conn, :user_token)
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "Logged out successfully"
    end

    test "emits user.logged_out with the user's id", %{conn: conn, user: user} do
      conn = log_in_user(conn, user)
      attach_telemetry([:kanban, :user, :logged_out])

      delete(conn, ~p"/users/log-out")

      assert_received {:telemetry_event, [:kanban, :user, :logged_out], %{count: 1}, metadata}
      assert metadata == %{user_id: user.id}
    end

    test "succeeds even if the user is not logged in", %{conn: conn} do
      conn = delete(conn, ~p"/users/log-out")
      assert redirected_to(conn) == ~p"/"
      refute get_session(conn, :user_token)
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "Logged out successfully"
    end

    test "after a self-deletion it says the account was deleted", %{conn: conn} do
      conn = delete(conn, ~p"/users/log-out", %{"account_deleted" => "true"})

      assert redirected_to(conn) == ~p"/"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) == "Your account has been deleted."
    end

    test "a signed-in user cannot be shown the account-deleted message", %{
      conn: conn,
      user: user
    } do
      conn =
        conn |> log_in_user(user) |> delete(~p"/users/log-out", %{"account_deleted" => "true"})

      refute get_session(conn, :user_token)
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "Logged out successfully"
    end
  end
end
