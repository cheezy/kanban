defmodule KanbanWeb.Plugs.PutGoogleAdsPromptTest do
  @moduledoc """
  The prompt-only opt-in (W2946): the non-landing pages of a live_session
  that holds a landing page render the hidden consent prompt, never with a
  widened CSP.

  Google Ads is configured with fake values through the application
  environment, so the module is not async; every test restores the
  environment it found.
  """
  use KanbanWeb.ConnCase, async: false

  alias Kanban.FeatureFlags
  alias KanbanWeb.Plugs.PutGoogleAdsPrompt

  @flag :google_ads_conversion
  @config [tag_id: "AW-123456789", signup_conversion_label: "AbC-12_xyz"]
  @prompt_routes [
    "/invitations/:token",
    "/resources/:id",
    "/users/confirm/:token",
    "/users/forgot-password",
    "/users/log-in",
    "/users/reset-password/:token",
    "/users/two-factor"
  ]

  setup do
    saved = Application.fetch_env(:kanban, :google_ads)

    on_exit(fn ->
      case saved do
        {:ok, value} -> Application.put_env(:kanban, :google_ads, value)
        :error -> Application.delete_env(:kanban, :google_ads)
      end
    end)

    Application.delete_env(:kanban, :google_ads)
    :ok
  end

  defp call(conn), do: PutGoogleAdsPrompt.call(conn, PutGoogleAdsPrompt.init([]))

  describe "call/2" do
    test "init/1 passes its options through" do
      assert PutGoogleAdsPrompt.init(foo: :bar) == [foo: :bar]
    end

    test "when enabled, assigns :google_ads_prompt and leaves :google_ads and the CSP alone",
         %{conn: conn} do
      Application.put_env(:kanban, :google_ads, @config)
      :ok = FeatureFlags.enable_for_everyone(@flag)

      conn = conn |> Plug.Conn.put_resp_header("content-security-policy", "default-src 'self'")
      result = call(conn)

      assert result.assigns[:google_ads_prompt] == true
      refute Map.has_key?(result.assigns, :google_ads)

      assert Plug.Conn.get_resp_header(result, "content-security-policy") == [
               "default-src 'self'"
             ]
    end

    test "with the flag off, no assign", %{conn: conn} do
      Application.put_env(:kanban, :google_ads, @config)
      :ok = FeatureFlags.disable_for_everyone(@flag)

      refute Map.has_key?(call(conn).assigns, :google_ads_prompt)
    end

    test "unconfigured, no assign even with the flag on", %{conn: conn} do
      :ok = FeatureFlags.enable_for_everyone(@flag)

      refute Map.has_key?(call(conn).assigns, :google_ads_prompt)
    end
  end

  describe "router" do
    test "only the non-landing routes of the landing pages' live_sessions pipe through it" do
      piped =
        for route <- Phoenix.Router.routes(KanbanWeb.Router),
            :put_google_ads_prompt in route_pipes(route),
            do: {route.verb, route.path}

      assert Enum.sort(piped) == Enum.map(@prompt_routes, &{:get, &1})
    end

    test "no route pipes through both it and :put_google_ads" do
      for route <- Phoenix.Router.routes(KanbanWeb.Router) do
        pipes = route_pipes(route)
        refute :put_google_ads in pipes and :put_google_ads_prompt in pipes, route.path
      end
    end
  end

  defp route_pipes(%{verb: verb, path: path}) do
    method = verb |> Atom.to_string() |> String.upcase()

    case Phoenix.Router.route_info(KanbanWeb.Router, method, path, "") do
      %{pipe_through: pipes} -> pipes
      _ -> []
    end
  end
end
