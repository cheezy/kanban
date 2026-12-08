defmodule KanbanWeb.Plugs.CspNonceTest do
  use ExUnit.Case, async: true

  import Plug.Conn
  import Plug.Test

  alias KanbanWeb.GoogleAds
  alias KanbanWeb.MetaPixel
  alias KanbanWeb.Plugs.CspNonce

  describe "generate_nonce/0" do
    test "returns a URL-safe base64 string" do
      nonce = CspNonce.generate_nonce()

      assert is_binary(nonce)
      assert nonce =~ ~r/\A[A-Za-z0-9_-]+\z/
    end

    test "encodes at least 128 bits of entropy" do
      nonce = CspNonce.generate_nonce()
      # 16 raw bytes → ceil(16 * 4 / 3) = 22 base64 chars (no padding).
      assert byte_size(nonce) >= 22
    end

    test "produces a different nonce on every call" do
      assert CspNonce.generate_nonce() != CspNonce.generate_nonce()
    end
  end

  describe "call/2" do
    test "assigns :csp_nonce on the conn" do
      conn = conn(:get, "/") |> CspNonce.call([])

      assert is_binary(conn.assigns.csp_nonce)
      assert conn.assigns.csp_nonce =~ ~r/\A[A-Za-z0-9_-]+\z/
    end

    test "sets the content-security-policy header" do
      conn = conn(:get, "/") |> CspNonce.call([])

      [policy] = get_resp_header(conn, "content-security-policy")
      nonce = conn.assigns.csp_nonce

      assert policy =~ "default-src 'self'"
      assert policy =~ "script-src 'self' 'nonce-#{nonce}'"
      # W2512: blob: for live_img_preview (the ; makes it exact).
      assert policy =~ "img-src 'self' data: blob:;"
      # D402: fonts are self-hosted, so both end at 'self' (the ; makes it exact).
      assert policy =~ "style-src 'self' 'unsafe-inline';"
      assert policy =~ "font-src 'self';"
      # D113: hardening directives — base-uri does not fall back to default-src.
      assert policy =~ "base-uri 'self'"
      assert policy =~ "form-action 'self'"
      assert policy =~ "object-src 'none'"
      # Phoenix 1.8 protects against framing only through frame-ancestors in
      # its default policy, which this one replaces, and sends no
      # X-Frame-Options; without it every page could be framed cross-site.
      assert policy =~ "frame-ancestors 'self'"
    end

    test "script-src does NOT include 'unsafe-inline'" do
      conn = conn(:get, "/") |> CspNonce.call([])

      [policy] = get_resp_header(conn, "content-security-policy")

      # Extract the script-src directive and assert it lacks unsafe-inline.
      script_directive =
        policy
        |> String.split(";")
        |> Enum.map(&String.trim/1)
        |> Enum.find(&String.starts_with?(&1, "script-src"))

      assert script_directive
      refute script_directive =~ "unsafe-inline"
    end

    test "CspNonce policy names no fonts.googleapis.com or fonts.gstatic.com host in any directive" do
      [policy] =
        conn(:get, "/") |> CspNonce.call([]) |> get_resp_header("content-security-policy")

      for {name, sources} <- directives(policy), source <- sources do
        refute source =~ ~r/fonts\.googleapis\.com|fonts\.gstatic\.com/,
               "#{name} must not name a Google Fonts host"
      end

      refute policy =~ "fonts.googleapis.com"
      refute policy =~ "fonts.gstatic.com"
    end

    test "CspNonce style-src is 'self' 'unsafe-inline' and fonts are allowed only from 'self'" do
      [policy] =
        conn(:get, "/") |> CspNonce.call([]) |> get_resp_header("content-security-policy")

      directives = directives(policy)

      assert directives["style-src"] == ["'self'", "'unsafe-inline'"]
      assert directives["font-src"] == ["'self'"]
      assert directives["default-src"] == ["'self'"]
    end

    test "img-src allows self, data: and blob: and nothing else" do
      [policy] =
        conn(:get, "/") |> CspNonce.call([]) |> get_resp_header("content-security-policy")

      directives = directives(policy)
      nonce_source = Enum.find(directives["script-src"], &String.starts_with?(&1, "'nonce-"))

      assert directives["img-src"] == ["'self'", "data:", "blob:"]

      # Every other directive is pinned exactly; frame-ancestors was added
      # after blob: (G489 exploratory session).
      assert Map.delete(directives, "img-src") == %{
               "default-src" => ["'self'"],
               "script-src" => ["'self'", nonce_source],
               "style-src" => ["'self'", "'unsafe-inline'"],
               "font-src" => ["'self'"],
               "base-uri" => ["'self'"],
               "form-action" => ["'self'"],
               "object-src" => ["'none'"],
               "frame-ancestors" => ["'self'"]
             }

      for {name, sources} <- Map.delete(directives, "img-src") do
        refute "blob:" in sources, "#{name} must not allow blob:"
      end
    end

    test "two requests get two different nonces (no caching)" do
      nonce1 = conn(:get, "/") |> CspNonce.call([]) |> Map.get(:assigns) |> Map.get(:csp_nonce)
      nonce2 = conn(:get, "/") |> CspNonce.call([]) |> Map.get(:assigns) |> Map.get(:csp_nonce)

      assert nonce1 != nonce2
    end

    test "overwrites a pre-existing content-security-policy header" do
      # The :browser_headers pipeline sets a static CSP placeholder via
      # put_secure_browser_headers so Sobelow's Config.CSP static check sees a
      # policy declared at the router. CspNonce must overwrite that header at
      # runtime so the actual response carries the per-request nonce.
      conn =
        conn(:get, "/")
        |> put_resp_header("content-security-policy", "default-src 'self'")
        |> CspNonce.call([])

      headers = get_resp_header(conn, "content-security-policy")

      # Single value (overwrite, not append).
      assert length(headers) == 1

      [policy] = headers
      assert policy =~ "'nonce-#{conn.assigns.csp_nonce}'"
      refute policy == "default-src 'self'"
    end
  end

  describe "policy/2" do
    test "with no options is the policy call/2 sends" do
      conn = conn(:get, "/") |> CspNonce.call([])

      assert get_resp_header(conn, "content-security-policy") ==
               [CspNonce.policy(conn.assigns.csp_nonce)]

      assert CspNonce.policy("n") == CspNonce.policy("n", [])
    end

    test "form_action: appends sources after 'self' and changes no other directive" do
      default = directives(CspNonce.policy("n"))
      widened = directives(CspNonce.policy("n", form_action: ["com.stridelikeaboss.app:"]))

      assert widened["form-action"] == ["'self'", "com.stridelikeaboss.app:"]
      assert default["form-action"] == ["'self'"]
      assert Map.delete(widened, "form-action") == Map.delete(default, "form-action")
    end
  end

  describe "policy/2 origin options (W2945)" do
    @google GoogleAds.csp_sources()
    @hits [
      "https://www.google.com",
      "https://googleads.g.doubleclick.net",
      "https://www.googleadservices.com",
      "https://www.googletagmanager.com",
      "https://ad.doubleclick.net"
    ]

    test "with no options is byte-for-byte the default policy" do
      assert CspNonce.policy("n") ==
               "default-src 'self'; script-src 'self' 'nonce-n'; " <>
                 "img-src 'self' data: blob:; style-src 'self' 'unsafe-inline'; " <>
                 "font-src 'self'; base-uri 'self'; form-action 'self'; " <>
                 "object-src 'none'; frame-ancestors 'self'"
    end

    test "the Google sources add exactly those origins and keep 'self' and the nonce" do
      default = directives(CspNonce.policy("n"))
      policy = CspNonce.policy("n", @google)
      widened = directives(policy)

      assert widened["script-src"] == [
               "'self'",
               "'nonce-n'",
               "https://www.googletagmanager.com"
             ]

      assert widened["connect-src"] == ["'self'" | @hits]
      assert widened["img-src"] == ["'self'", "data:", "blob:" | @hits]
      refute Map.has_key?(widened, "frame-src")

      assert Map.drop(widened, ["script-src", "connect-src", "img-src"]) ==
               Map.drop(default, ["script-src", "connect-src", "img-src"])

      refute policy =~ "*"
      refute widened["script-src"] |> Enum.any?(&(&1 in ["'unsafe-inline'", "'unsafe-eval'"]))
    end

    test "frame_src: emits frame-src with 'self' only when given" do
      widened = directives(CspNonce.policy("n", frame_src: ["https://td.doubleclick.net"]))

      assert widened["frame-src"] == ["'self'", "https://td.doubleclick.net"]
      refute CspNonce.policy("n") =~ "frame-src"
    end

    test "policy with frame_src adds the directive and policy without it is unchanged (W2953)" do
      default = CspNonce.policy("n")
      widened = CspNonce.policy("n", frame_src: ["https://www.youtube-nocookie.com"])

      assert directives(widened)["frame-src"] == ["'self'", "https://www.youtube-nocookie.com"]

      assert String.replace(widened, "frame-src 'self' https://www.youtube-nocookie.com; ", "") ==
               default

      assert CspNonce.policy("n", []) == default
      refute default =~ "frame-src"
    end

    test "lists a source once when it is given twice or matches a default" do
      widened =
        directives(
          CspNonce.policy("n",
            connect_src: ["https://a.example.test", "https://a.example.test"],
            img_src: ["https://a.example.test"]
          )
        )

      assert widened["connect-src"] == ["'self'", "https://a.example.test"]
      assert widened["img-src"] == ["'self'", "data:", "blob:", "https://a.example.test"]
    end

    for bad <- [
          "*",
          "https://*.google.com",
          "http://www.google.com",
          "https://www.google.com/path",
          "https://www.google.com; script-src *",
          "https://www.google.com 'unsafe-inline'",
          "'unsafe-inline'",
          "https://localhost",
          :not_a_string
        ] do
      test "rejects #{inspect(bad)} as an origin" do
        for key <- [:script_src, :connect_src, :img_src, :frame_src] do
          assert_raise ArgumentError, ~r/takes exact https origins/, fn ->
            CspNonce.policy("n", [{key, [unquote(bad)]}])
          end
        end
      end
    end
  end

  describe "put_policy/2" do
    test "analytics: false gives the policy with no option when Umami is not configured" do
      conn = conn(:get, "/") |> CspNonce.call([])
      nonce = conn.assigns.csp_nonce

      assert conn
             |> CspNonce.put_policy(analytics: false)
             |> get_resp_header("content-security-policy") ==
               [CspNonce.policy(nonce)]
    end

    test "rewrites the header with the nonce already assigned" do
      conn = conn(:get, "/") |> CspNonce.call([])
      nonce = conn.assigns.csp_nonce

      conn = CspNonce.put_policy(conn, form_action: ["com.stridelikeaboss.app:"])

      assert conn.assigns.csp_nonce == nonce

      assert get_resp_header(conn, "content-security-policy") ==
               [CspNonce.policy(nonce, form_action: ["com.stridelikeaboss.app:"])]
    end

    test "with the Google sources keeps the assigned nonce" do
      conn = conn(:get, "/") |> CspNonce.call([])
      nonce = conn.assigns.csp_nonce

      [policy] =
        conn
        |> CspNonce.put_policy(GoogleAds.csp_sources())
        |> get_resp_header("content-security-policy")

      assert policy == CspNonce.policy(nonce, GoogleAds.csp_sources())
      assert directives(policy)["script-src"] |> Enum.take(2) == ["'self'", "'nonce-#{nonce}'"]
    end
  end

  describe "merge_sources/1 (W3021)" do
    test "one list comes back unchanged" do
      assert CspNonce.merge_sources([GoogleAds.csp_sources()]) == GoogleAds.csp_sources()
    end

    test "an empty list gives no sources and the default policy" do
      assert CspNonce.merge_sources([]) == []
      assert CspNonce.policy("n", CspNonce.merge_sources([])) == CspNonce.policy("n")
    end

    test "joins each key's origins in order, with no repeated key" do
      merged = CspNonce.merge_sources([GoogleAds.csp_sources(), MetaPixel.csp_sources()])

      assert Keyword.keys(merged) |> Enum.sort() == [:connect_src, :img_src, :script_src]

      assert merged[:script_src] == [
               "https://www.googletagmanager.com",
               "https://connect.facebook.net"
             ]

      assert List.last(merged[:connect_src]) == "https://www.facebook.com"
      assert List.last(merged[:img_src]) == "https://www.facebook.com"
    end

    test "pins the merged policy's exact origins" do
      merged = CspNonce.merge_sources([GoogleAds.csp_sources(), MetaPixel.csp_sources()])

      google_hits =
        "https://www.google.com https://googleads.g.doubleclick.net " <>
          "https://www.googleadservices.com https://www.googletagmanager.com https://ad.doubleclick.net"

      assert CspNonce.policy("n", [analytics: false] ++ merged) ==
               "default-src 'self'; " <>
                 "script-src 'self' 'nonce-n' https://www.googletagmanager.com https://connect.facebook.net; " <>
                 "connect-src 'self' #{google_hits} https://www.facebook.com; " <>
                 "img-src 'self' data: blob: #{google_hits} https://www.facebook.com; " <>
                 "style-src 'self' 'unsafe-inline'; font-src 'self'; base-uri 'self'; " <>
                 "form-action 'self'; object-src 'none'; frame-ancestors 'self'"
    end

    test "a plain ++ would drop the second vendor's origins, which merge_sources keeps" do
      naive = CspNonce.policy("n", GoogleAds.csp_sources() ++ MetaPixel.csp_sources())

      merged =
        CspNonce.policy(
          "n",
          CspNonce.merge_sources([GoogleAds.csp_sources(), MetaPixel.csp_sources()])
        )

      refute naive =~ "facebook"
      assert merged =~ "https://connect.facebook.net"
    end
  end

  defp directives(policy) do
    policy
    |> String.split(";", trim: true)
    |> Map.new(fn directive ->
      [name | sources] = String.split(directive)
      {name, sources}
    end)
  end
end
