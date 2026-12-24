defmodule KanbanWeb.ErrorTrackerFilterTest do
  use ExUnit.Case, async: true

  alias KanbanWeb.ErrorTrackerFilter

  test "is the configured ErrorTracker filter" do
    assert Application.get_env(:error_tracker, :filter) == ErrorTrackerFilter
  end

  test "redacts the query string and token param on unsubscribe routes" do
    context = %{
      "request.path" => "/notifications/unsubscribe/one-click",
      "request.query" => "token=secret",
      "request.params" => %{"token" => "secret", "List-Unsubscribe" => "One-Click"},
      "request.headers" => %{"user-agent" => "mail"}
    }

    sanitized = ErrorTrackerFilter.sanitize(context)

    assert sanitized["request.query"] == "[REDACTED]"

    assert sanitized["request.params"] == %{
             "token" => "[REDACTED]",
             "List-Unsubscribe" => "One-Click"
           }

    assert sanitized["request.headers"] == %{"user-agent" => "mail"}
  end

  test "redacts a referer pointing at an unsubscribe page on any route" do
    context = %{
      "request.path" => "/users/notifications",
      "request.query" => "",
      "request.params" => %{},
      "request.headers" => %{
        "referer" => "https://example.com/notifications/unsubscribe?token=secret",
        "accept" => "text/html"
      }
    }

    sanitized = ErrorTrackerFilter.sanitize(context)

    assert sanitized["request.headers"]["referer"] == "[REDACTED]"
    assert sanitized["request.headers"]["accept"] == "text/html"
    assert sanitized["request.query"] == ""
  end

  test "redacts the query string, token and email on release list routes" do
    for path <- ["/releases/confirm", "/releases/unsubscribe/one-click", "/releases/subscribe"] do
      context = %{
        "request.path" => path,
        "request.query" => "token=secret",
        "request.params" => %{
          "token" => "secret",
          "subscriber" => %{"email" => "someone@example.test"},
          "List-Unsubscribe" => "One-Click"
        }
      }

      sanitized = ErrorTrackerFilter.sanitize(context)

      assert sanitized["request.query"] == "[REDACTED]"

      assert sanitized["request.params"] == %{
               "token" => "[REDACTED]",
               "subscriber" => "[REDACTED]",
               "List-Unsubscribe" => "One-Click"
             }
    end
  end

  test "leaves release list params without a token or email as they are" do
    context = %{"request.path" => "/releases/subscribe", "request.params" => %{"a" => "b"}}

    assert ErrorTrackerFilter.sanitize(context)["request.params"] == %{"a" => "b"}
  end

  test "redacts a referer pointing at a release list page on any route" do
    context = %{
      "request.path" => "/changelog",
      "request.headers" => %{"referer" => "https://example.com/releases/confirm?token=secret"}
    }

    assert ErrorTrackerFilter.sanitize(context)["request.headers"]["referer"] == "[REDACTED]"
  end

  @token "YYHYRh-CDCDHBiQ10ok1WyGWd7CSEv1bArGfNI8wqIQ"

  test "redacts an invitation token from the request path, params and referer" do
    context = %{
      "request.path" => "/invitations/#{@token}",
      "request.query" => "",
      "request.params" => %{"token" => @token},
      "request.headers" => %{
        "referer" => "https://example.com/invitations/#{@token}?from=mail",
        "accept" => "text/html"
      }
    }

    sanitized = ErrorTrackerFilter.sanitize(context)

    refute inspect(sanitized) =~ @token
    assert sanitized["request.path"] == "/invitations/[REDACTED]"
    assert sanitized["request.params"] == %{"token" => "[REDACTED]"}

    assert sanitized["request.headers"] == %{
             "referer" => "https://example.com/invitations/[REDACTED]?from=mail",
             "accept" => "text/html"
           }
  end

  test "redacts an invitation token from a LiveView's URI and params" do
    context = %{
      "live_view.view" => KanbanWeb.WorkspaceLive.InvitationAccept,
      "live_view.uri" => "https://example.com/invitations/#{@token}",
      "live_view.params" => %{"token" => @token}
    }

    sanitized = ErrorTrackerFilter.sanitize(context)

    refute inspect(sanitized) =~ @token
    assert sanitized["live_view.uri"] == "https://example.com/invitations/[REDACTED]"
    assert sanitized["live_view.params"] == %{"token" => "[REDACTED]"}
    refute Map.has_key?(sanitized, "request.path")
    refute Map.has_key?(sanitized, "request.params")
  end

  test "redacts password reset and confirmation tokens in the path" do
    for path <- [
          "/users/reset-password/#{@token}",
          "/users/confirm/#{@token}",
          "/users/settings/confirm-email/#{@token}"
        ] do
      sanitized =
        ErrorTrackerFilter.sanitize(%{"request.path" => path, "request.params" => nil})

      refute sanitized["request.path"] =~ @token
      assert sanitized["request.params"] == nil
    end
  end

  test "redacts a referer pointing at an invitation page on any route" do
    context = %{
      "request.path" => "/users/log-in",
      "request.params" => %{"token" => "kept-not-a-path-token"},
      "request.headers" => %{"referer" => "https://example.com/invitations/#{@token}"}
    }

    sanitized = ErrorTrackerFilter.sanitize(context)

    assert sanitized["request.headers"]["referer"] == "https://example.com/invitations/[REDACTED]"
    assert sanitized["request.params"] == %{"token" => "kept-not-a-path-token"}
  end

  test "filters a failing LiveView event's params through :filter_parameters" do
    sanitized =
      ErrorTrackerFilter.sanitize(%{
        "live_view.view" => KanbanWeb.OrgLive.AuditStreamForm,
        "live_view.event_params" => %{
          "destination" => %{
            "name" => "SIEM",
            "secret_token" => %{"url" => "https://siem.example.org/x", "credential" => "Bearer s"}
          }
        }
      })

    assert sanitized["live_view.event_params"] == %{
             "destination" => %{"name" => "SIEM", "secret_token" => "[FILTERED]"}
           }
  end

  # D436: an SSO connection form event carries connection[client_secret].
  test "filters the SSO connection form's client_secret from a failing event's params" do
    sanitized =
      ErrorTrackerFilter.sanitize(%{
        "live_view.view" => KanbanWeb.OrgLive.SSO,
        "live_view.event_params" => %{
          "connection" => %{"client_id" => "", "client_secret" => "D436-probe-credential"}
        }
      })

    assert sanitized["live_view.event_params"] == %{
             "connection" => %{"client_id" => "", "client_secret" => "[FILTERED]"}
           }
  end

  # W3204: the Scope page's form carries the query an importer typed.
  test "filters typed JQL from a failing Scope page event's params" do
    sanitized =
      ErrorTrackerFilter.sanitize(%{
        "live_view.view" => KanbanWeb.ImportLive.Scope,
        "live_view.event_params" => %{
          "scope" => %{"by" => "jql", "jql" => "summary ~ W3204-probe-query"}
        }
      })

    assert sanitized["live_view.event_params"] == %{
             "scope" => %{"by" => "jql", "jql" => "[FILTERED]"}
           }
  end

  # W2882: the legal hold form and release form events carry the matter
  # name, the hold's reason and a release request's note.
  test "filters a legal hold's matter name, reason and release note from a failing event's params" do
    hold =
      ErrorTrackerFilter.sanitize(%{
        "live_view.view" => KanbanWeb.OrgLive.LegalHoldForm,
        "live_view.event_params" => %{
          "hold" => %{
            "scope" => "organization",
            "matter_name" => "W2882-probe-matter",
            "reason" => "W2882-probe-reason"
          }
        }
      })

    assert hold["live_view.event_params"] == %{
             "hold" => %{
               "scope" => "organization",
               "matter_name" => "[FILTERED]",
               "reason" => "[FILTERED]"
             }
           }

    release =
      ErrorTrackerFilter.sanitize(%{
        "live_view.view" => KanbanWeb.OrgLive.LegalHoldDetail,
        "live_view.event_params" => %{"release" => %{"note" => "W2882-probe-note"}}
      })

    assert release["live_view.event_params"] == %{"release" => %{"note" => "[FILTERED]"}}
  end

  # W2746: the device sign-in token endpoints take codes, verifiers and
  # refresh tokens as params.
  test "filters the params and redacts the query of a failing /oauth/token or /oauth/revoke" do
    for path <- ["/oauth/token", "/oauth/revoke"] do
      sanitized =
        ErrorTrackerFilter.sanitize(%{
          "request.path" => path,
          "request.query" => "refresh_token=W2746-probe-value",
          "request.params" => %{
            "grant_type" => "authorization_code",
            "client_id" => "stride-ios",
            "code" => "W2746-probe-code",
            "code_verifier" => "W2746-probe-verifier",
            "refresh_token" => "W2746-probe-refresh",
            "token" => "W2746-probe-revoke",
            "approval_public_key" => "W2746-probe-key"
          }
        })

      assert sanitized["request.query"] == "[REDACTED]"

      assert sanitized["request.params"] == %{
               "grant_type" => "authorization_code",
               "client_id" => "stride-ios",
               "code" => "[FILTERED]",
               "code_verifier" => "[FILTERED]",
               "refresh_token" => "[FILTERED]",
               "token" => "[FILTERED]",
               "approval_public_key" => "[FILTERED]"
             }
    end
  end

  # W2964: the callback page's query carries a live code and the app's state.
  test "redacts the query, the code and the state of a failing /oauth/callback" do
    sanitized =
      ErrorTrackerFilter.sanitize(%{
        "request.path" => "/oauth/callback",
        "request.query" => "code=W2964-probe-code&state=W2964-probe-state",
        "request.params" => %{
          "code" => "W2964-probe-code",
          "state" => "W2964-probe-state",
          "locale" => "de"
        }
      })

    assert sanitized["request.query"] == "[REDACTED]"

    assert sanitized["request.params"] == %{
             "code" => "[FILTERED]",
             "state" => "[REDACTED]",
             "locale" => "de"
           }

    refute inspect(sanitized) =~ "W2964-probe"
  end

  test "redacts every path the router sends to the callback page, as it matches it" do
    for path <-
          ~w(/oauth/callback/ //oauth/callback /oauth//callback /oauth/c%61llback /oauth/callback/x) do
      sanitized =
        ErrorTrackerFilter.sanitize(%{
          "request.path" => path,
          "request.query" => "code=W2964-probe-code&state=W2964-probe-state",
          "request.params" => %{"code" => "W2964-probe-code", "state" => "W2964-probe-state"}
        })

      refute inspect(sanitized) =~ "W2964-probe", path
    end

    for path <- ~w(/oauth/callbacks /oauth-callback /oauth/%ZZ /callback/oauth) do
      context = %{"request.path" => path, "request.query" => "state=kept"}
      assert ErrorTrackerFilter.sanitize(context) == context, path
    end
  end

  test "leaves a /oauth/callback context without params or state as it is" do
    assert ErrorTrackerFilter.sanitize(%{"request.path" => "/oauth/callback"}) ==
             %{"request.path" => "/oauth/callback"}

    sanitized =
      ErrorTrackerFilter.sanitize(%{
        "request.path" => "/oauth/callback",
        "request.query" => "",
        "request.params" => %{}
      })

    assert sanitized["request.params"] == %{}
    assert sanitized["request.query"] == "[REDACTED]"
  end

  test "filters a failing /api/me request's params, so an approval's nonce and signature are not stored" do
    sanitized =
      ErrorTrackerFilter.sanitize(%{
        "request.path" => "/api/me/reviews/42/approve",
        "request.query" => "",
        "request.params" => %{
          "task_id" => "42",
          "review_requested_at" => "2026-11-18T09:30:00Z",
          "nonce" => "sdan_W2754-probe-nonce",
          "signature" => "W2754-probe-signature"
        }
      })

    assert sanitized["request.params"] == %{
             "task_id" => "42",
             "review_requested_at" => "2026-11-18T09:30:00Z",
             "nonce" => "[FILTERED]",
             "signature" => "[FILTERED]"
           }

    assert sanitized["request.query"] == ""
  end

  test "filters a failing changed_files upload's diff, wrapped or as a bare array" do
    wrapped =
      ErrorTrackerFilter.sanitize(%{
        "request.path" => "/api/tasks/W2985/changed_files",
        "request.query" => "",
        "request.params" => %{
          "id" => "W2985",
          "changed_files" => [%{"path" => "lib/a.ex", "diff" => "W2985-probe-diff"}]
        }
      })

    assert wrapped["request.params"] == %{"id" => "W2985", "changed_files" => "[FILTERED]"}

    bare =
      ErrorTrackerFilter.sanitize(%{
        "request.path" => "//api/tasks/42/ch%61nged_files",
        "request.params" => %{
          "id" => "42",
          "_json" => [%{"path" => "lib/a.ex", "diff" => "W2985-probe-diff"}]
        }
      })

    assert bare["request.params"] == %{"id" => "42", "_json" => "[REDACTED]"}
  end

  test "leaves a _json param on another API route as it is" do
    params = %{"_json" => [%{"title" => "W2985 probe"}]}

    sanitized =
      ErrorTrackerFilter.sanitize(%{
        "request.path" => "/api/tasks/batch",
        "request.params" => params
      })

    assert sanitized["request.params"] == params
  end

  test "redacts an Idempotency-Key header on any route" do
    sanitized =
      ErrorTrackerFilter.sanitize(%{
        "request.path" => "/api/me/reviews/42/request_changes",
        "request.headers" => %{
          "idempotency-key" => "W2755-probe-key",
          "content-type" => "application/json"
        }
      })

    assert sanitized["request.headers"] == %{
             "idempotency-key" => "[REDACTED]",
             "content-type" => "application/json"
           }
  end

  test "leaves unrelated contexts unchanged" do
    context = %{
      "request.path" => "/boards",
      "request.query" => "page=2",
      "request.params" => %{"page" => "2"},
      "request.headers" => %{"referer" => "https://example.com/boards"}
    }

    assert ErrorTrackerFilter.sanitize(context) == context
  end

  test "tolerates contexts without request data or with unfetched params" do
    assert ErrorTrackerFilter.sanitize(%{}) == %{}
    assert ErrorTrackerFilter.sanitize(nil) == nil

    assert %{"request.params" => nil, "request.query" => "[REDACTED]"} =
             ErrorTrackerFilter.sanitize(%{
               "request.path" => "/notifications/unsubscribe",
               "request.params" => nil
             })
  end
end
