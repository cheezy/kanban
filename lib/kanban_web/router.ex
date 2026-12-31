defmodule KanbanWeb.Router do
  use KanbanWeb, :router
  use ErrorTracker.Web, :router

  import KanbanWeb.UserAuth
  import Phoenix.LiveDashboard.Router

  # Browser security headers (D467). Framework-default headers
  # (X-Content-Type-Options, Referrer-Policy, etc.; Phoenix 1.8 sends no
  # X-Frame-Options) plus a placeholder Content-Security-Policy so static
  # analyzers (Sobelow Config.CSP) see a policy declared here. The placeholder
  # is intentionally restrictive — `default-src 'self'` plus the
  # `frame-ancestors 'self'` it replaces from Phoenix's default — so even if
  # CspNonce somehow fails to fire, the response still ships a defense-grade
  # CSP rather than no policy at all. CspNonce overwrites this header with the
  # per-request nonce'd policy via Plug.Conn.put_resp_header (single-value
  # semantics: last write wins).
  #
  # It must be its own pipeline, piped through BEFORE :browser, rather than
  # plugs inside it, for the same reason as :api_json below: when
  # :protect_from_forgery in :browser raises
  # Plug.CSRFProtection.InvalidCSRFTokenError, the router re-raises with the
  # conn as it ENTERED the failing pipeline, so headers set earlier in that
  # same pipeline are lost and the 403 page went out with no CSP,
  # Referrer-Policy or X-Content-Type-Options. Piped first, the headers and
  # the csp_nonce assign the error page's inline script needs are already on
  # that conn. Every route that pipes through :browser pipes through this
  # first; test/kanban_web/browser_headers_pipeline_test.exs enforces it.
  pipeline :browser_headers do
    plug :put_secure_browser_headers, %{
      "content-security-policy" => "default-src 'self'; frame-ancestors 'self'"
    }

    plug KanbanWeb.Plugs.CspNonce
  end

  # Sobelow's Config.Headers flags any html-accepting pipeline without
  # put_secure_browser_headers. :browser no longer carries it on purpose: the
  # headers come from :browser_headers above, piped through first on every
  # :browser route (D467), so the finding is a false positive here.
  # sobelow_skip ["Config.Headers"]
  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    # Resolve the real client IP behind the Fly proxy before anything reads
    # conn.remote_ip (rate limiting) — after :fetch_session so it can also stash
    # the IP for LiveView.
    plug KanbanWeb.Plugs.RemoteClientIp
    plug :fetch_live_flash
    plug :put_root_layout, html: {KanbanWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :fetch_current_scope_for_user
    plug KanbanWeb.Plugs.Locale, "en"
    plug KanbanWeb.Plugs.Timezone
  end

  # Marks a response noindex (W2890): the robots meta tag through the
  # :noindex assign seo_head reads, and an X-Robots-Tag header for crawlers
  # that never parse the HTML and for bodiless redirects. Piped right after
  # :browser, so a later plug that halts (the log-in redirect, the
  # OAuth refusal) still carries it. Never added to :browser itself: public
  # pages stay indexable because noindex is opt-in. A request to crawlers,
  # not access control.
  pipeline :put_noindex do
    plug KanbanWeb.Plugs.PutNoindex
  end

  # Opts a page in to Umami analytics (W2897) through the :analytics assign
  # the root layouts read. Only the public page routes pipe through it; the
  # tracker still renders only when Umami is configured. Never added to
  # :browser itself, so a new signed-in page never loads the tracker.
  pipeline :put_analytics do
    plug KanbanWeb.Plugs.PutAnalytics
  end

  # Widens the CSP for the Google Ads tag (W2945) when
  # KanbanWeb.GoogleAds.enabled?/1 and for the Meta Pixel (W3021) when
  # KanbanWeb.MetaPixel.enabled?/1, in one merged header. Only the landing
  # pages pipe through it: /, /pricing, /resources (the index only),
  # /users/register and /users/confirmation-pending, each in a nested scope.
  # Never added to :browser or to a whole scope, so no other page can load
  # Google or Meta code.
  pipeline :put_google_ads do
    plug KanbanWeb.Plugs.PutGoogleAds
  end

  # Marks the other pages of a live_session that holds a landing page for
  # the hidden consent prompt of each enabled vendor (Google Ads W2946, Meta
  # Pixel W3021; one shared prompt since W3022), without widening the CSP, so a
  # live navigation from one of them
  # to a landing page still finds it.
  pipeline :put_google_ads_prompt do
    plug KanbanWeb.Plugs.PutGoogleAdsPrompt
  end

  # Pins the response format to json for every /api route (D351). It must be
  # its own pipeline, piped through BEFORE :api / :api_public, rather than a
  # plug inside them: when `plug :accepts, ["json"]` rejects an unsupported
  # Accept header (e.g. text/html) it raises Phoenix.NotAcceptableError, and
  # the router re-raises with the conn as it ENTERED the failing pipeline, so
  # anything set earlier in that same pipeline is lost. Phoenix.Endpoint.
  # RenderErrors then renders the 406 in the format already on the conn, and
  # falls back to the first render_errors format (html) when none is set —
  # which crashed in KanbanWeb.ErrorHTML. With the pin, the 406 renders through
  # KanbanWeb.ErrorJSON. Never add this to :browser.
  pipeline :api_json do
    plug :put_format, "json"
  end

  pipeline :api do
    plug :accepts, ["json"]
    # Resolve the real client IP behind the Fly proxy before the token plug
    # reads conn.remote_ip for failure-based rate limiting.
    plug KanbanWeb.Plugs.RemoteClientIp
    plug KanbanWeb.Plugs.ApiTelemetry
    plug KanbanWeb.Plugs.AuthenticateApiToken
  end

  # Enforces an Organization's two-factor requirement on authenticated browser
  # requests (W2244). Piped after :require_authenticated_user and never added
  # to :browser, so log-in, log-out and the two-factor sign-in step are never
  # redirected; the settings scope below leaves it out, because that is where
  # an overdue member is sent to enroll.
  pipeline :enforce_organization_two_factor do
    plug KanbanWeb.UserAuth.OrganizationTwoFactorGate
  end

  pipeline :api_public do
    plug :accepts, ["json"]
    plug KanbanWeb.Plugs.ApiTelemetry
  end

  # SCIM 2.0 provisioning (W2247). No :accepts: identity providers vary their
  # Accept header, and every response is application/scim+json. The scim
  # format renders raised errors through KanbanWeb.SCIM.ErrorJSON.
  pipeline :scim do
    plug :put_format, "scim"
    plug KanbanWeb.Plugs.RemoteClientIp
    plug KanbanWeb.Plugs.AuthenticateScimToken
  end

  scope "/scim/v2", KanbanWeb.SCIM do
    pipe_through :scim

    get "/ServiceProviderConfig", DiscoveryController, :service_provider_config
    get "/ResourceTypes", DiscoveryController, :resource_types
    get "/ResourceTypes/:id", DiscoveryController, :resource_type
    get "/Schemas", DiscoveryController, :schemas
    get "/Schemas/:id", DiscoveryController, :schema

    get "/Users", UserController, :index
    post "/Users", UserController, :create
    get "/Users/:id", UserController, :show
    put "/Users/:id", UserController, :update
    patch "/Users/:id", UserController, :patch
    delete "/Users/:id", UserController, :delete

    get "/Groups", GroupController, :index
    get "/Groups/:id", GroupController, :show
    patch "/Groups/:id", GroupController, :patch
    post "/Groups", GroupController, :unsupported
    put "/Groups/:id", GroupController, :unsupported
    delete "/Groups/:id", GroupController, :unsupported
  end

  # The audit signing public keys (W2697): a public address an auditor or a
  # batch receiver fetches with curl or a verifier library. So this pipeline
  # fetches no session and checks no CSRF token (no cookie is ever set), has
  # no :accepts (any Accept header works) and no authentication (the keys are
  # public). It keeps the secure headers for nosniff on the JSON and PEM
  # bodies; neither is a page, so the policy allows nothing at all.
  pipeline :well_known do
    plug :put_secure_browser_headers, %{
      "content-security-policy" => "default-src 'none'; frame-ancestors 'none'"
    }
  end

  scope "/.well-known", KanbanWeb do
    pipe_through :well_known

    get "/stride-audit-signing-keys", AuditSigningKeysController, :show

    # Universal links and App Links (W2764): Apple and Google refuse a file
    # behind a redirect or a session, which is why these live here and not in
    # :browser. The Apple file has no extension.
    get "/apple-app-site-association", AppLinksController, :apple
    get "/assetlinks.json", AppLinksController, :assetlinks
  end

  # robots.txt and sitemap.xml (W2891) are fetched by crawlers, so like
  # :well_known this fetches no session, sets no cookie and never redirects.
  # robots.txt is not in KanbanWeb.static_paths/0, so Plug.Static leaves it
  # to the router.
  pipeline :seo do
    plug :put_secure_browser_headers, %{
      "content-security-policy" => "default-src 'none'; frame-ancestors 'none'"
    }
  end

  scope "/", KanbanWeb do
    pipe_through :seo

    get "/robots.txt", SeoController, :robots
    get "/sitemap.xml", SeoController, :sitemap
    # The Atom feed of releases (W2896). Under :seo, not :browser, whose
    # accepts plug would refuse an Accept of application/atom+xml.
    get "/changelog/feed.xml", SeoController, :changelog_feed
    # The llms.txt summary for AI assistants (W2900).
    get "/llms.txt", SeoController, :llms_txt
  end

  scope "/", KanbanWeb do
    pipe_through [:browser_headers, :browser, :put_analytics]

    # The two Google Ads landing pages in this scope (W2945).
    scope "/" do
      pipe_through :put_google_ads

      get "/", PageController, :home
      get "/pricing", PageController, :pricing
    end

    get "/about", PageController, :about
    get "/acceptable-use", PageController, :acceptable_use
    get "/HitMe", PageController, :hit_me
    get "/privacy", PageController, :privacy
    get "/product", PageController, :product
    get "/security", PageController, :security
    get "/tango", PageController, :tango
    get "/terms", PageController, :terms
    get "/workflows", PageController, :workflows
    get "/changelog", PageController, :changelog
    # The published guides (W2898); the slug is only looked up in the
    # KanbanWeb.Docs allow-list.
    get "/docs", DocsController, :index
    get "/docs/:slug", DocsController, :show
    # One page per agent runtime (W2899); the runtime is only looked up in
    # the KanbanWeb.Integrations list.
    get "/integrations", IntegrationsController, :index
    get "/integrations/:runtime", IntegrationsController, :show
    # The comparisons index and one page per comparison (W2901); the
    # competitor is only looked up in the KanbanWeb.Comparisons list.
    get "/compare", CompareController, :index
    get "/compare/:competitor", CompareController, :show
  end

  # The blog's RSS feed (W2959). Under :seo rather than :browser, whose
  # accepts plug would refuse an Accept of application/rss+xml, so it fetches
  # no session and keeps :seo's restrictive content-security-policy. Declared
  # before /blog/:slug, which would otherwise take feed.xml as a slug.
  scope "/", KanbanWeb do
    pipe_through :seo

    get "/blog/feed.xml", BlogController, :feed
  end

  # The public blog (W2951, made public by W3017). Its pages are indexable and
  # listed in the sitemap through KanbanWeb.Blog.sitemap_paths/0. The slug is
  # only looked up through KanbanWeb.Blog.fetch/1 and an author id through
  # KanbanWeb.Blog.author/1. The author pages (W2960) are routed before
  # /blog/:slug.
  scope "/", KanbanWeb do
    pipe_through [:browser_headers, :browser, :put_analytics]

    get "/blog", BlogController, :index
    get "/blog/authors/:id", BlogController, :author
    get "/blog/:slug", BlogController, :show
  end

  scope "/", KanbanWeb do
    pipe_through [:browser_headers, :browser]

    post "/locale/:locale", PageController, :set_locale
  end

  # Notification email unsubscribe (W2202). These sit outside the
  # authenticated scopes on purpose: the signed token in the ?token= query
  # parameter is the only credential, and it can only turn one category of
  # email off for one user. GET only renders a confirmation (mail scanners
  # prefetch links); the confirmation form POSTs through :browser, so it keeps
  # session, flash and CSRF protection.
  scope "/notifications", KanbanWeb do
    pipe_through [:browser_headers, :browser]

    get "/unsubscribe", NotificationUnsubscribeController, :show
    post "/unsubscribe", NotificationUnsubscribeController, :update
    # The List-Unsubscribe header carries the one-click URL. Mail clients
    # without RFC 8058 support open it with GET (RFC 2369), so a GET there
    # shows the same no-change confirmation page.
    get "/unsubscribe/one-click", NotificationUnsubscribeController, :show
  end

  # RFC 8058 one-click unsubscribe: mail providers POST
  # "List-Unsubscribe=One-Click" to the List-Unsubscribe URL with no session
  # and no CSRF token, so this pipeline fetches neither. The controller
  # accepts only a valid signed token and only ever turns email off. Its
  # responses have empty bodies, so the policy allows nothing at all.
  pipeline :one_click_unsubscribe do
    plug :put_secure_browser_headers, %{
      "content-security-policy" => "default-src 'none'; frame-ancestors 'none'"
    }
  end

  scope "/notifications", KanbanWeb do
    pipe_through :one_click_unsubscribe

    post "/unsubscribe/one-click", NotificationUnsubscribeController, :one_click
  end

  # The release announcement list (W2905). Like the notification unsubscribe
  # routes these are public, and the ?token= query parameter is the only
  # credential. The signup is POST-only, so a GET subscribes no one. Confirm
  # and unsubscribe GETs only render a confirmation (mail scanners prefetch
  # links); their forms POST through :browser, keeping CSRF protection.
  scope "/releases", KanbanWeb do
    pipe_through [:browser_headers, :browser]

    post "/subscribe", SubscriberController, :create
    get "/confirm", SubscriberController, :confirm_show
    post "/confirm", SubscriberController, :confirm
    get "/unsubscribe", SubscriberController, :unsubscribe_show
    post "/unsubscribe", SubscriberController, :unsubscribe
    get "/unsubscribe/one-click", SubscriberController, :one_click_show
  end

  scope "/releases", KanbanWeb do
    pipe_through :one_click_unsubscribe

    post "/unsubscribe/one-click", SubscriberController, :one_click
  end

  # SAML assertion consumer service (W2246). The identity provider's browser
  # POST is cross-site and carries no CSRF token, and a SameSite=Lax session
  # cookie is not sent with it, so this pipeline skips protect_from_forgery
  # and the controller finds the sign-in by its RelayState in the database.
  # It fetches the session and flash only to write the signed-in session and
  # the result message. Only the ACS route uses it; every other SSO route
  # stays in :browser.
  # sobelow_skip ["Config.CSRF"]
  pipeline :saml do
    plug :fetch_session
    plug KanbanWeb.Plugs.RemoteClientIp
    plug :fetch_flash

    plug :put_secure_browser_headers, %{
      "content-security-policy" => "default-src 'none'; frame-ancestors 'none'"
    }
  end

  scope "/users/sso/saml", KanbanWeb do
    pipe_through :saml

    post "/:organization_id/acs", SAMLController, :acs
  end

  # Public API routes (no authentication required)
  scope "/api", KanbanWeb.API, as: :api do
    pipe_through [:api_json, :api_public]

    get "/agent/onboarding", AgentController, :onboarding
    get "/openapi.json", OpenApiController, :show
  end

  # The device sign-in token endpoints (W2746,
  # docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md §7.1, §9.2). They
  # authenticate nothing: the code and PKCE verifier, or the refresh token,
  # in the body are the proof. Never add AuthenticateApiToken or the device
  # plug here. RemoteClientIp comes first so the per-IP rate limits see the
  # real client. GET on either path matches no route and answers 404.
  pipeline :oauth do
    plug :accepts, ["json"]
    plug KanbanWeb.Plugs.RemoteClientIp
    plug KanbanWeb.Plugs.ApiTelemetry
  end

  scope "/oauth", KanbanWeb do
    pipe_through [:api_json, :oauth]

    post "/token", OAuthTokenController, :token
    post "/revoke", OAuthTokenController, :revoke
  end

  # The person API the mobile apps call (W2747,
  # docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md §7.1-§7.3, §9.2). It
  # authenticates a device access token, never an agent API token, so never
  # add AuthenticateApiToken here and never mount /api/me routes under :api.
  # AppVersion runs before the token plug so an outdated app is sent to its
  # update screen even when its token has expired. DeviceApiCacheControl
  # comes first so every response, the plugs' refusals included, is
  # no-store unless it carries an etag.
  pipeline :device_api do
    plug KanbanWeb.Plugs.DeviceApiCacheControl
    plug :accepts, ["json"]
    plug KanbanWeb.Plugs.RemoteClientIp
    plug KanbanWeb.Plugs.ApiTelemetry
    plug KanbanWeb.Plugs.AppVersion
    plug KanbanWeb.Plugs.AuthenticateDeviceToken
  end

  scope "/api/me", KanbanWeb.API.Me, as: :api_me do
    pipe_through [:api_json, :device_api]

    get "/", MeController, :show

    # Not plan-gated (design §10): a free user must still be able to sign
    # out, and to prove the app is genuine (W3449). The literal /current
    # routes come before /:id.
    get "/devices", DeviceController, :index
    put "/devices/current", DeviceController, :update_current
    delete "/devices/current", DeviceController, :delete_current
    post "/devices/current/attestation_challenge", DeviceController, :attestation_challenge
    post "/devices/current/attestation", DeviceController, :attest
    delete "/devices/:id", DeviceController, :delete

    # Plan-gated (design §10): check_user only; a single-use, 60-second
    # token for the /api/socket connect (W2765).
    post "/socket_token", SocketTokenController, :create

    # Plan-gated (design §10): check_user only; the person's own settings.
    get "/notification_settings", NotificationSettingsController, :show
    put "/notification_settings", NotificationSettingsController, :update

    # Plan-gated (design §10): check_user only; a board the plan does not
    # unlock never contributes an item in Kanban.Decisions (design §7.4, §7.5).
    get "/decisions", DecisionController, :index
    get "/reviews", ReviewController, :index

    # Plan-gated (design §10): check_user, then check_board for the task's
    # board.
    get "/reviews/:task_id", ReviewController, :show
    get "/reviews/:task_id/files/:index", ReviewController, :file
    post "/reviews/:task_id/approval_challenge", ReviewController, :approval_challenge
    post "/reviews/:task_id/approve", ReviewController, :approve
    post "/reviews/:task_id/request_changes", ReviewController, :request_changes

    # Plan-gated (design §10): check_user; the list leaves out boards outside
    # the plan, and the column read and promote check_board for their board.
    get "/boards", BoardController, :index
    get "/boards/:id/columns/:name", BoardController, :column
    post "/boards/:id/promote", BoardController, :promote

    # Plan-gated (design §10): check_user, then check_board for the task's
    # board, or for the capture's board (W2760).
    get "/tasks/:id", TaskController, :show
    post "/tasks/:id/comments", TaskController, :comment
    post "/tasks/:id/move_to_backlog", TaskController, :move_to_backlog
    post "/tasks", TaskController, :create

    # Plan-gated (design §10): check_user, then the attachments plan and
    # check_board for the task's board, all before the body is read (W3444).
    post "/tasks/:id/attachments", AttachmentController, :create

    # Plan-gated (design §10): check_user; the roster leaves out boards
    # outside the plan, and the after_goal read checks the goal's board
    # (W2761).
    get "/agents", AgentController, :index
    get "/goals/:id/after_goal", AgentController, :after_goal

    # Plan-gated (design §10): check_user; the goals list leaves out boards
    # outside the plan, and the goal read checks the goal's board (W2762).
    get "/goals", GoalController, :index
    get "/goals/:id", GoalController, :show

    # Plan-gated (design §10): check_user, then the goal's board to follow it or
    # replace its token; stopping reads no goal, so it checks no board (W3446).
    post "/goals/:id/follow", GoalController, :follow
    put "/goals/:id/follow", GoalController, :replace_follow_token
    delete "/goals/:id/follow", GoalController, :stop_following

    # Plan-gated (design §10): check_user; the targets list leaves out goals on
    # boards outside the plan, and a target is owner only, 404 to anyone else (W2763).
    get "/targets", TargetController, :index
    get "/targets/:id", TargetController, :show

    # Plan-gated (design §10): check_user; the programs list leaves out member
    # targets with no goal on a board inside the plan, and a program is owner
    # only, 404 to anyone else (W2941).
    get "/programs", ProgramController, :index
    get "/programs/:id", ProgramController, :show
  end

  # API routes with token authentication
  scope "/api", KanbanWeb.API, as: :api do
    pipe_through [:api_json, :api]

    get "/tasks/next", TaskController, :next
    post "/tasks/claim", TaskController, :claim
    post "/tasks/batch", TaskController, :batch_create
    post "/tasks/:id/unclaim", TaskController, :unclaim
    patch "/tasks/:id/complete", TaskController, :complete
    put "/tasks/:id/changed_files", TaskController, :put_changed_files
    patch "/tasks/:id/mark_reviewed", TaskController, :mark_reviewed
    patch "/tasks/:id/mark_done", TaskController, :mark_done
    patch "/tasks/:id/after_goal", TaskController, :after_goal
    get "/tasks/:id/dependencies", TaskController, :dependencies
    get "/tasks/:id/dependents", TaskController, :dependents
    get "/tasks/:id/tree", TaskController, :tree
    get "/tasks/:id/after_goal_status", TaskController, :after_goal_status
    get "/tasks/:id/comments", TaskCommentController, :index
    post "/tasks/:id/comments", TaskCommentController, :create
    post "/tasks/:id/activity", AgentActivityController, :create
    post "/agent_sessions/signal", AgentActivityController, :signal
    resources "/tasks", TaskController, only: [:index, :show, :create, :update]
  end

  # The attachment download serves the file's own bytes, so it answers any
  # Accept header rather than :api's JSON-only negotiation, while its errors
  # stay JSON. Authentication is the same :api pipeline, which must come after.
  pipeline :attachment_download_accept do
    plug KanbanWeb.Plugs.AttachmentDownloadAccept
  end

  scope "/api", KanbanWeb.API, as: :api do
    pipe_through [:api_json, :attachment_download_accept, :api]

    get "/tasks/:id/attachments/:attachment_id", TaskAttachmentController, :download
  end

  # The app's download of the same bytes (W3445), with a device's token and any
  # Accept header. Plan-gated (design §10): check_user, then check_board for the
  # task's board and the attachments plan.
  scope "/api/me", KanbanWeb.API.Me, as: :api_me do
    pipe_through [:api_json, :attachment_download_accept, :device_api]

    get "/tasks/:id/attachments/:attachment_id", AttachmentController, :download
  end

  # Lets a workspace token's MCP discovery request (initialize, ping,
  # tools/list, notifications) through without naming a board. It reads the
  # parsed body, so the :api pipeline must come after it.
  pipeline :mcp_discovery do
    plug KanbanWeb.Plugs.McpDiscoverySelector
  end

  # Model Context Protocol over Streamable HTTP (W2231), behind the same
  # Bearer-token pipeline as the task API.
  scope "/api", KanbanWeb.API, as: :api do
    pipe_through [:api_json, :mcp_discovery, :api]

    post "/mcp", McpController, :handle
  end

  # Marks a route that does not act on one board, so a workspace token reaches
  # it without naming a board (W2220). Authentication is the same :api
  # pipeline, which must come after it.
  pipeline :api_board_optional do
    plug KanbanWeb.Plugs.BoardSelectorOptional
  end

  # The Jira import rewrite API (W3084) is board-optional too: it finds the
  # destination board from the rewrite, and Kanban.Imports.RewriteApi checks
  # the token's reach before anything else can answer (review finding M14).
  scope "/api", KanbanWeb.API, as: :api do
    pipe_through [:api_json, :api_board_optional, :api]

    get "/boards", BoardController, :index
    get "/import_rewrites/:id", ImportRewriteController, :show
    get "/import_rewrites/:id/bundle", ImportRewriteController, :bundle
    post "/import_rewrites/:id/draft", ImportRewriteController, :draft
  end

  # The rewrite's source files (W3193) are board-optional like the rest of the
  # rewrite API, and serve the file's own bytes, so any Accept header is
  # answered, as on the attachment download.
  scope "/api", KanbanWeb.API, as: :api do
    pipe_through [:api_json, :attachment_download_accept, :api_board_optional, :api]

    get "/import_rewrites/:id/files/:file_id", ImportRewriteController, :file
  end

  pipeline :mcp_event_stream_accept do
    plug KanbanWeb.Plugs.McpEventStreamAccept
  end

  # GET and DELETE /api/mcp answer 405: the MCP server opens no SSE stream and
  # keeps no session. A client probing for the stream sends
  # Accept: text/event-stream, which :api's accepts plug would refuse with 406
  # before the 405, so this scope lets that one Accept value through first
  # (W2231). Authentication is the same :api pipeline. Neither verb acts on a
  # board, so a workspace token gets the 405 without naming one (W2220).
  scope "/api", KanbanWeb.API, as: :api do
    pipe_through [:api_json, :mcp_event_stream_accept, :api_board_optional, :api]

    get "/mcp", McpController, :get_not_allowed
    delete "/mcp", McpController, :delete_not_allowed
  end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:kanban, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).

    scope "/dev" do
      pipe_through [:browser_headers, :browser]

      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end

  scope "/admin" do
    pipe_through [
      :browser_headers,
      :browser,
      :put_noindex,
      :require_authenticated_user,
      :require_admin_user,
      :enforce_organization_two_factor
    ]

    live_dashboard "/dashboard",
      metrics: KanbanWeb.Telemetry,
      metrics_history: {KanbanWeb.Telemetry.MetricsStorage, :metrics_history, []},
      ecto_repos: [Kanban.Repo],
      ecto_psql_extras_options: [long_running_queries_threshold: [threshold: "200 milliseconds"]],
      on_mount: [{KanbanWeb.TimezoneOnMount, :default}]

    # csp_nonce_assign_key lets ErrorTracker stamp our per-request CSP nonce
    # (KanbanWeb.Plugs.CspNonce) onto its inline <script>/<style> tags —
    # without it the browser blocks the dashboard's inlined JS and buttons
    # like "Mark as resolved" silently do nothing.
    error_tracker_dashboard("/errors",
      csp_nonce_assign_key: :csp_nonce,
      on_mount: [{KanbanWeb.LocaleOnMount, :set_locale}, {KanbanWeb.TimezoneOnMount, :default}]
    )
  end

  scope "/admin", KanbanWeb.Admin do
    pipe_through [
      :browser_headers,
      :browser,
      :put_noindex,
      :require_authenticated_user,
      :require_admin_user,
      :enforce_organization_two_factor
    ]

    live_session :admin,
      on_mount: [
        {KanbanWeb.SandboxOnMount, :default},
        {KanbanWeb.LocaleOnMount, :set_locale},
        {KanbanWeb.TimezoneOnMount, :default},
        {KanbanWeb.UserAuth, :require_admin},
        {KanbanWeb.UserAuth.OrganizationTwoFactorGate, :enforce},
        {KanbanWeb.NotificationsOnMount, :default},
        {KanbanWeb.OrganizationRoleOnMount, :default},
        {KanbanWeb.TwoFactorReminderOnMount, :default},
        {KanbanWeb.SeoOnMount, :noindex}
      ],
      root_layout: {KanbanWeb.Layouts, :app_chrome} do
      live "/messages", MessageLive.Index, :index
      live "/users", UserLive.Index, :index
      # Unlinked, like /messages, until the admin sidebar exists.
      live "/feature-flags", FeatureFlagLive.Index, :index
      live "/audit-log", AuditLogLive.Index, :index
      # Only site admins create Organizations and edit their details (D1).
      live "/organizations", OrganizationLive.Index, :index
      live "/organizations/new", OrganizationLive.Form, :new
      # Only site admins appoint or remove org-admins (D2).
      live "/organizations/:id", OrganizationLive.Show, :show
      live "/organizations/:id/edit", OrganizationLive.Form, :edit
    end

    # Same admin-only pipeline as the live_session above. `alias: false` keeps
    # the controller's real module name (it is not under KanbanWeb.Admin).
    get "/audit-log/export", KanbanWeb.AuditLogExportController, :export, alias: false
  end

  ## Authentication routes

  # Account settings and the password update are left out of the
  # Organization two-factor enforcement: an overdue member is redirected to the
  # settings page to enroll, so enforcing it here would loop. The banner hook
  # still shows them the requirement.
  scope "/", KanbanWeb do
    pipe_through [:browser_headers, :browser, :put_noindex, :require_authenticated_user]

    # Account settings mutate the credentials themselves (password, email), so
    # they sit behind a re-authentication (sudo) gate rather than a plain
    # authenticated session — a borrowed/hijacked session or the long-lived
    # remember-me cookie must not be enough to change the password or email
    # (D155). The re-auth surface is the existing /users/log-in page.
    live_session :require_sudo_mode,
      on_mount: [
        {KanbanWeb.SandboxOnMount, :default},
        {KanbanWeb.LocaleOnMount, :set_locale},
        {KanbanWeb.TimezoneOnMount, :default},
        {KanbanWeb.UserAuth, :require_sudo_mode},
        {KanbanWeb.UserAuth.OrganizationTwoFactorGate, :banner},
        {KanbanWeb.NotificationsOnMount, :default},
        {KanbanWeb.OrganizationRoleOnMount, :default},
        {KanbanWeb.TwoFactorReminderOnMount, :default},
        {KanbanWeb.SeoOnMount, :noindex}
      ],
      root_layout: {KanbanWeb.Layouts, :app_chrome} do
      live "/users/settings", UserLive.Settings, :edit
      live "/users/settings/confirm-email/:token", UserLive.Settings, :confirm_email
    end

    post "/users/update-password", UserSessionController, :update_password
  end

  scope "/", KanbanWeb do
    pipe_through [
      :browser_headers,
      :browser,
      :put_noindex,
      :require_authenticated_user,
      :enforce_organization_two_factor
    ]

    live_session :require_authenticated_user,
      on_mount: [
        {KanbanWeb.SandboxOnMount, :default},
        {KanbanWeb.LocaleOnMount, :set_locale},
        {KanbanWeb.TimezoneOnMount, :default},
        {KanbanWeb.UserAuth, :require_authenticated},
        {KanbanWeb.UserAuth.OrganizationTwoFactorGate, :enforce},
        {KanbanWeb.NotificationsOnMount, :default},
        {KanbanWeb.OrganizationRoleOnMount, :default},
        {KanbanWeb.TwoFactorReminderOnMount, :default},
        {KanbanWeb.SeoOnMount, :noindex}
      ],
      root_layout: {KanbanWeb.Layouts, :app_chrome} do
      live "/boards", BoardLive.Index, :index
      live "/boards/new", BoardLive.Form, :new

      live "/targets/new", TargetLive.Form, :new
      live "/targets/:id/edit", TargetLive.Form, :edit
      # /targets/archived must precede /targets/:id or "archived" is captured as an id
      live "/targets/archived", TargetLive.Archived, :index
      live "/targets/:id", TargetLive.Show, :show

      live "/programs/new", ProgramLive.Form, :new
      live "/programs/:id/edit", ProgramLive.Form, :edit
      # /programs/archived must precede /programs/:id or "archived" is captured as an id
      live "/programs/archived", ProgramLive.Archived, :index
      live "/programs/:id", ProgramLive.Show, :show

      live "/agents", AgentsLive, :index
      live "/agents/live/:agent_key", AgentsLive.Live, :show
      live "/agents/live/:agent_key/tasks/:task_id", AgentsLive.Live, :replay
      live "/review", ReviewLive, :index
      live "/my-work", MyWorkLive, :index
      live "/notifications", NotificationLive.Index, :index
      # Notification preferences live here rather than in the sudo-gated
      # settings session: they are not credentials, and the unsubscribe pages
      # and email footers link straight to them, so a stale session must not
      # force a password prompt first.
      live "/users/notifications", UserLive.NotificationPreferences, :edit
      live "/metrics", MetricsLive.Workspace, :index
      # Org-admins are ordinary signed-in users, so the org console lives here;
      # OrgLive.Console re-declares the :require_org_admin on_mount gate.
      live "/org", OrgLive.Console, :index
      # The org-admin audit log; OrgLive.AuditLog re-declares the same gate and
      # forces the Organization filter from the membership.
      live "/org/audit", OrgLive.AuditLog, :index
      # The org-admin audit streaming destination list (W2716);
      # OrgLive.AuditStreaming re-declares the same gate and re-checks the role
      # on every event.
      live "/org/audit/streaming", OrgLive.AuditStreaming, :index
      # The add and edit destination form (W2717). OrgLive.AuditStreamForm
      # re-declares the same gate and re-checks the role on every event;
      # /new comes before /:id so it is never read as an id.
      live "/org/audit/streaming/new", OrgLive.AuditStreamForm, :new
      # One destination's page (W2718): attempts, gaps, secret rotation and the
      # Retry now / Skip this batch decision. OrgLive.AuditStreamDestination
      # re-declares the same gate, re-checks the role on every event and loads
      # the destination scoped to the caller's Organization. Any literal
      # /org/audit/streaming/<word> route (such as /new) must come before it.
      live "/org/audit/streaming/:id", OrgLive.AuditStreamDestination, :show
      live "/org/audit/streaming/:id/edit", OrgLive.AuditStreamForm, :edit
      # The org-admin security policy page (W2244); OrgLive.Security re-declares
      # the same gate and re-checks the role on every event.
      live "/org/security", OrgLive.Security, :index
      # The org-admin legal hold list (W2882); OrgLive.LegalHolds re-declares
      # the same gate and re-checks the role on every event.
      live "/org/legal-holds", OrgLive.LegalHolds, :index
      # The Place a hold form (W2882). OrgLive.LegalHoldForm re-declares the
      # same gate and re-checks the role on every event; /new comes before /:id
      # so it is never read as an id.
      live "/org/legal-holds/new", OrgLive.LegalHoldForm, :new
      # One hold's page (W2882): its details, reason, release requests and
      # Release / Cancel release. OrgLive.LegalHoldDetail re-declares the same
      # gate, re-checks the role on every event and loads the hold scoped to
      # the caller's Organization.
      live "/org/legal-holds/:id", OrgLive.LegalHoldDetail, :show
      # The org-admin single sign-on page (W2245): verified domains and the
      # OIDC connection. OrgLive.SSO re-declares the same gate and re-checks
      # the role and paid access on every event.
      live "/org/sso", OrgLive.SSO, :index
      # The org-admin SCIM token page (W2247); OrgLive.SCIM re-declares the
      # same gate and re-checks the role on every event that changes or
      # validates a token.
      live "/org/scim", OrgLive.SCIM, :index
      # Workspace settings for the current workspace; the LiveView checks paid
      # access and reach on mount and re-checks the org-admin role on every
      # event.
      live "/workspace/settings", WorkspaceLive.Settings, :index
      # Jira import (MVP, behind the :jira_import flag); the LiveView refuses
      # with the flag off and re-checks flag, plan and role on every event
      # through Kanban.Imports. The Connect page (W3060) redirects anyone but
      # an org-admin, and Kanban.Imports re-checks the role on every action.
      # The Scope page (W3063) does the same, and loads the run through
      # Kanban.Imports.get_run/2, scoped to the destination workspace.
      # The Rewrite or import page (W3069) does the same, and Leave in Jira
      # re-reads the role when it is confirmed. The Preview page (W3072)
      # redirects the same way and builds its plan through
      # Kanban.Imports.preview/2, which loads the run with get_run/2.
      # The Rewrite page (W3091) redirects the same way, loads the rewrite
      # through Kanban.Imports.rewrite_page/3 (get_run/2 first), and every
      # tick, drop, leave-out and Send back re-reads the org-admin role.
      # The Mapping page (W3205) redirects the same way, loads the run with
      # get_run/2, and every save re-reads the org-admin role through
      # Kanban.Imports.save_mapping/5.
      live "/imports", ImportLive.Index, :index
      live "/imports/new", ImportLive.New, :new
      live "/imports/:id/scope", ImportLive.Scope, :scope
      live "/imports/:id/paths", ImportLive.Paths, :paths
      live "/imports/:id/mapping", ImportLive.Mapping, :mapping
      live "/imports/:id/preview", ImportLive.Preview, :preview
      live "/imports/:id/rewrites/:rewrite_id", ImportLive.Rewrite, :rewrite
      live "/imports/:id", ImportLive.Show, :show
      live "/boards/:id/edit", BoardLive.Form, :edit

      live "/boards/:id", BoardLive.Show, :show
      live "/boards/:id/metrics", MetricsLive.Dashboard, :dashboard
      live "/boards/:id/metrics/throughput", MetricsLive.Throughput, :throughput
      live "/boards/:id/metrics/cycle-time", MetricsLive.CycleTime, :cycle_time
      live "/boards/:id/metrics/lead-time", MetricsLive.LeadTime, :lead_time
      live "/boards/:id/metrics/wait-time", MetricsLive.WaitTime, :wait_time
      live "/boards/:id/metrics/compliance", MetricsLive.Compliance, :compliance
      live "/boards/:id/archive", ArchiveLive.Index, :index
      live "/boards/:id/api_tokens", BoardLive.Show, :api_tokens
      live "/boards/:id/members", BoardLive.Show, :manage_members
      live "/boards/:id/settings", BoardLive.Show, :board_settings
      live "/boards/:id/integrations", BoardLive.Show, :integrations
      live "/boards/:id/columns/new", BoardLive.Show, :new_column
      live "/boards/:id/columns/:column_id/edit", BoardLive.Show, :edit_column
      live "/boards/:id/columns/:column_id/tasks/new", BoardLive.Show, :new_task

      live "/boards/:id/tasks/:task_id/edit", BoardLive.Show, :edit_task

      # /goals/new must precede /goals/:goal_id or "new" is captured as a goal_id
      live "/boards/:id/goals/new", BoardLive.Show, :new_goal
      live "/boards/:id/goals/:goal_id", GoalLive.Show, :show
    end

    get "/boards/:id/metrics/:metric/export", MetricsPdfController, :export
    get "/metrics/export", WorkspaceMetricsExportController, :export
    get "/boards/:id/archive/export", ArchiveExportController, :export
    # A finished workspace export archive (W2222). Signed-in users only; the
    # controller re-checks org-admin of the export's own workspace on every
    # request, which the org-wide /org gate below could not express.
    get "/workspace/exports/:id/download", WorkspaceExportController, :download
    # Everything a Jira import run fetched, as one file (W3213). Signed-in
    # users only; the controller re-checks org-admin of the run's workspace on
    # every request. A controller route, so it is outside the live_session.
    get "/imports/:id/archive", ImportArchiveController, :download
    # The import's report as a file (W3214), on the same terms.
    get "/imports/:id/report.json", ImportReportController, :download_json
    get "/imports/:id/report.csv", ImportReportController, :download_csv
    # An attachment's bytes (W2510). Signed-in users only; Kanban.Attachments
    # re-checks board access and the plan on every request, and the
    # controller hardens the response so a hostile file never runs here.
    get "/attachments/:id/download", AttachmentController, :download
    get "/attachments/:id/preview", AttachmentController, :preview
    # Counts a locked feature's Available to organizations click (signed-in
    # users only, so anonymous traffic cannot inflate the stored metric).
    get "/locked/:feature", LockedFeatureController, :show
    # The workspace switcher. Signed-in users only; the controller checks paid
    # access and reach before it changes the session.
    post "/workspace/switch", WorkspaceSessionController, :switch
  end

  # Device sign-in (W2745, design §7.1): the system browser shows a
  # confirmation naming the device, and Allow (a CSRF-protected POST, never
  # a GET) issues the app's one-time code. Deliberately a browser scope, not
  # :api, so log-in, SSO and the two-factor gate apply. :oauth_authorize runs
  # before the log-in gate: a signed-out request too long to come back to
  # after signing in is refused with the page's 400, not a cookie overflow.
  pipeline :oauth_authorize do
    plug KanbanWeb.Plugs.OAuthReturnTo
  end

  scope "/", KanbanWeb do
    pipe_through [
      :browser_headers,
      :browser,
      :put_noindex,
      :oauth_authorize,
      :require_authenticated_user,
      :enforce_organization_two_factor
    ]

    get "/oauth/authorize", OAuthController, :authorize
    post "/oauth/authorize", OAuthController, :confirm
  end

  # The claimed HTTPS redirect URI (W2964). The app catches it, so a browser
  # only lands here when the app did not, and the page tells the person to
  # open the app and start again. It is public, with no log-in gate: a
  # signed-out browser sent to log in would carry the code in its return path.
  # `log: false` keeps the code and state out of the router's Parameters log
  # line; the request line logs only the path.
  scope "/", KanbanWeb do
    pipe_through [:browser_headers, :browser, :put_noindex]

    get "/oauth/callback", OAuthController, :callback, log: false
  end

  # Org-admin audit export. The pipeline gates on the org-admin role, and the
  # controller re-declares the plug as defense in depth.
  scope "/org", KanbanWeb do
    pipe_through [
      :browser_headers,
      :browser,
      :put_noindex,
      :require_authenticated_user,
      :require_org_admin_user,
      :enforce_organization_two_factor
    ]

    get "/audit/export", OrgAuditLogExportController, :export
    # Stride's SAML service provider metadata for the org-admin's Organization
    # (W2246).
    get "/sso/saml/metadata", SAMLController, :metadata
  end

  scope "/", KanbanWeb do
    pipe_through [:browser_headers, :browser]

    live_session :current_user,
      on_mount: [
        {KanbanWeb.SandboxOnMount, :default},
        {KanbanWeb.LocaleOnMount, :set_locale},
        {KanbanWeb.TimezoneOnMount, :default},
        {KanbanWeb.UserAuth, :mount_current_scope}
      ] do
      # Log-in and register stay indexable: people search for them. They and
      # confirmation-pending opt in to analytics (W2897) module by module,
      # because this session also holds the token pages.
      # Sign-up is a Google Ads landing page (W2945); log-in is not.
      scope "/" do
        pipe_through :put_google_ads

        live "/users/register", UserLive.Registration, :new
      end

      scope "/" do
        pipe_through :put_google_ads_prompt

        live "/users/log-in", UserLive.Login, :new
      end

      # Token and account pages are noindex (W2890): a token URL in a search
      # result leaks the token. Each LiveView declares
      # `on_mount {KanbanWeb.SeoOnMount, :noindex}` itself, so they stay in
      # this live_session and live navigation from log-in keeps working; this
      # nested scope adds the X-Robots-Tag header. It is not an auth pipeline,
      # so the session's routes still share one authentication rule.
      scope "/" do
        pipe_through :put_noindex

        scope "/" do
          pipe_through :put_google_ads_prompt

          live "/users/two-factor", UserLive.TwoFactor, :new
          live "/users/confirm/:token", UserLive.Confirmation, :new
          live "/users/forgot-password", UserLive.ForgotPassword, :new
          live "/users/reset-password/:token", UserLive.ResetPassword, :edit
          # Works with or without a signed-in user: an invitee may not have an
          # account yet (W2219).
          live "/invitations/:token", WorkspaceLive.InvitationAccept, :show
        end

        # The sign-up conversion fires here (W2945).
        scope "/" do
          pipe_through :put_google_ads

          live "/users/confirmation-pending", UserLive.ConfirmationPending, :new
        end
      end
    end

    # Both public sessions opt in to Umami analytics (W2897).
    live_session :public,
      on_mount: [
        {KanbanWeb.SandboxOnMount, :default},
        {KanbanWeb.LocaleOnMount, :set_locale},
        {KanbanWeb.TimezoneOnMount, :default},
        {KanbanWeb.AnalyticsOnMount, :track}
      ],
      root_layout: {KanbanWeb.Layouts, :marketing} do
      live "/issue", IssueLive.Form, :new
      # A read-only replay of agents working a sample board (W2902). Public and
      # indexable; it reads only the static script in KanbanWeb.DemoBoard. It is
      # a page for visitors, so it takes the marketing layout, not the app shell.
      live "/demo", DemoBoardLive, :index
    end

    live_session :public_app_shell,
      on_mount: [
        {KanbanWeb.SandboxOnMount, :default},
        {KanbanWeb.LocaleOnMount, :set_locale},
        {KanbanWeb.TimezoneOnMount, :default},
        {KanbanWeb.UserAuth, :mount_current_scope},
        # No-ops for visitors; keep a signed-in user's bell and sidebar live here too.
        {KanbanWeb.NotificationsOnMount, :default},
        {KanbanWeb.OrganizationRoleOnMount, :default},
        {KanbanWeb.AnalyticsOnMount, :track}
      ],
      root_layout: {KanbanWeb.Layouts, :app_chrome} do
      # The resources index is a Google Ads landing page (W2945); the article
      # pages are not.
      scope "/" do
        pipe_through :put_google_ads

        live "/resources", ResourcesLive.Index, :index
      end

      scope "/" do
        pipe_through :put_google_ads_prompt

        live "/resources/:id", ResourcesLive.Show, :show
      end
    end

    post "/users/register", UserSessionController, :register
    post "/users/log-in", UserSessionController, :create
    post "/users/two-factor", UserSessionController, :verify_two_factor
    delete "/users/log-out", UserSessionController, :delete
    # Single sign-on (W2245). Public because the person is not signed in yet;
    # both GET routes are rate limited per IP inside the controller, and the
    # callback accepts only the flow it finds in this browser's session. Their
    # redirects carry X-Robots-Tag (W2890): the callback URL carries the
    # identity provider's code and state.
    scope "/" do
      pipe_through :put_noindex

      get "/users/sso/start", SSOController, :start
      get "/users/sso/callback", SSOController, :callback
    end
  end
end
