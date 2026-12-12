defmodule KanbanWeb.LayoutsTest do
  @moduledoc """
  Tests for the app layout in `KanbanWeb.Layouts` and the `KanbanWeb.SideNav`
  it renders.

  Covers the Agents, Metrics and My Work nav entries — both inside a board
  scope and outside one — and their active-state highlights.
  """
  use KanbanWeb.ConnCase, async: true

  import Phoenix.Component
  import Phoenix.LiveViewTest
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Organizations.OrganizationMember
  alias KanbanWeb.Layouts
  alias KanbanWeb.SideNav

  defp scope_for(user), do: Scope.for_user(user)

  describe "flash_group/1 — reconnect notice" do
    defp flash_group_doc do
      assigns = %{}

      ~H"""
      <Layouts.flash_group flash={%{}} />
      """
      |> rendered_to_string()
      |> LazyHTML.from_fragment()
    end

    test "the reconnect notice is a wait notice, not an error, and stays up" do
      html = flash_group_doc() |> LazyHTML.query("#reconnect-notice") |> LazyHTML.to_html()

      assert html =~ "Please wait while we re-connect"
      assert html =~ "background: var(--flash-info-bg)"
      refute html =~ "phx-hook"
    end

    test "one notice covers both a lost network and a refused reconnect" do
      html = flash_group_doc() |> LazyHTML.query("#reconnect-notice") |> LazyHTML.to_html()

      assert html =~ ".phx-client-error #reconnect-notice"
      assert html =~ ".phx-server-error #reconnect-notice"
    end

    test "there is no second connection notice to stack behind it" do
      doc = flash_group_doc()
      html = LazyHTML.to_html(doc)

      assert doc |> LazyHTML.query("[phx-disconnected]") |> Enum.count() == 1
      assert doc |> LazyHTML.query("#client-error") |> Enum.empty?()
      assert doc |> LazyHTML.query("#server-error") |> Enum.empty?()
      refute html =~ "We can&#39;t find the internet"
      refute html =~ "We can't find the internet"
      refute html =~ "Something went wrong"
      refute html =~ "Attempting to reconnect"
    end
  end

  describe "side_nav/1 — Agents entry" do
    test "renders an Agents link pointing to /agents when outside any board" do
      user = user_fixture()
      assigns = %{current_scope: scope_for(user), active: nil, board: nil}

      html =
        rendered_to_string(~H"""
        <SideNav.side_nav current_scope={@current_scope} active={@active} board={@board} />
        """)

      assert html =~ "Agents"
      assert html =~ ~s(href="/agents")
    end

    test "renders the Agents link inside a board scope as well" do
      user = user_fixture()
      board = board_fixture(user)
      assigns = %{current_scope: scope_for(user), active: nil, board: board}

      html =
        rendered_to_string(~H"""
        <SideNav.side_nav current_scope={@current_scope} active={@active} board={@board} />
        """)

      assert html =~ "Agents"
      assert html =~ ~s(href="/agents")
    end

    test "renders the Agents link exactly once when inside a board (no duplicate)" do
      user = user_fixture()
      board = board_fixture(user)
      assigns = %{current_scope: scope_for(user), active: nil, board: board}

      html =
        rendered_to_string(~H"""
        <SideNav.side_nav current_scope={@current_scope} active={@active} board={@board} />
        """)

      hrefs = Regex.scan(~r/href="\/agents"/, html)
      assert length(hrefs) == 1
    end

    test "active state highlights the Agents entry when :agents is passed" do
      user = user_fixture()
      assigns = %{current_scope: scope_for(user), active: :agents, board: nil}

      html =
        rendered_to_string(~H"""
        <SideNav.side_nav current_scope={@current_scope} active={@active} board={@board} />
        """)

      # The active entry's row carries the active background token
      # `var(--surface)` and its icon paints with `var(--stride-orange)`.
      # Capture the markup of the row whose `<.link>` points at /agents and
      # assert both signals land there — not anywhere else in the SideNav.
      [_, after_href] = String.split(html, ~s(href="/agents"), parts: 2)
      [row_inner, _] = String.split(after_href, "</a>", parts: 2)

      assert row_inner =~ "var(--surface)"
      assert row_inner =~ "var(--stride-orange)"
      assert row_inner =~ "Agents"
    end

    test "Agents entry uses inactive styling when a different item is active" do
      user = user_fixture()
      assigns = %{current_scope: scope_for(user), active: :boards, board: nil}

      html =
        rendered_to_string(~H"""
        <SideNav.side_nav current_scope={@current_scope} active={@active} board={@board} />
        """)

      [_, after_href] = String.split(html, ~s(href="/agents"), parts: 2)
      [row_inner, _] = String.split(after_href, "</a>", parts: 2)

      # Inactive row: no surface background, icon paints with var(--ink-4).
      refute row_inner =~ "background: var(--surface);"
      assert row_inner =~ "var(--ink-4)"
    end
  end

  describe "side_nav/1 — Metrics entry (W586)" do
    test "renders a workspace Metrics link pointing to /metrics outside a board" do
      user = user_fixture()
      assigns = %{current_scope: scope_for(user), active: nil, board: nil}

      html =
        rendered_to_string(~H"""
        <SideNav.side_nav current_scope={@current_scope} active={@active} board={@board} />
        """)

      assert html =~ "Metrics"
      assert html =~ ~s(href="/metrics")
      assert html =~ "hero-chart-bar"
    end

    test "renders the workspace Metrics link exactly once when inside a board scope" do
      # The side_nav :board attr is documented as reserved for future
      # board-aware nav state and is currently unused by the nav itself.
      # The workspace /metrics entry from primary_nav_items/1 appears
      # regardless of board context, and there is no second /metrics
      # link emitted by the SideNav even inside a board.
      user = user_fixture()
      board = board_fixture(user)
      assigns = %{current_scope: scope_for(user), active: nil, board: board}

      html =
        rendered_to_string(~H"""
        <SideNav.side_nav current_scope={@current_scope} active={@active} board={@board} />
        """)

      hrefs = Regex.scan(~r/href="\/metrics"/, html)
      assert length(hrefs) == 1
    end

    test "active state highlights the Metrics entry when :metrics is passed" do
      user = user_fixture()
      assigns = %{current_scope: scope_for(user), active: :metrics, board: nil}

      html =
        rendered_to_string(~H"""
        <SideNav.side_nav current_scope={@current_scope} active={@active} board={@board} />
        """)

      [_, after_href] = String.split(html, ~s(href="/metrics"), parts: 2)
      [row_inner, _] = String.split(after_href, "</a>", parts: 2)

      assert row_inner =~ "var(--surface)"
      assert row_inner =~ "var(--stride-orange)"
      assert row_inner =~ "Metrics"
    end

    test "both the new workspace Metrics entry and the existing Boards entry coexist" do
      user = user_fixture()
      assigns = %{current_scope: scope_for(user), active: nil, board: nil}

      html =
        rendered_to_string(~H"""
        <SideNav.side_nav current_scope={@current_scope} active={@active} board={@board} />
        """)

      assert html =~ ~s(href="/boards")
      assert html =~ ~s(href="/metrics")
    end
  end

  describe "side_nav/1 — My Work entry (W2237)" do
    test "renders a My Work link pointing to /my-work outside a board" do
      user = user_fixture()
      assigns = %{current_scope: scope_for(user), active: nil, board: nil}

      html =
        rendered_to_string(~H"""
        <SideNav.side_nav current_scope={@current_scope} active={@active} board={@board} />
        """)

      assert html =~ "My Work"
      assert html =~ ~s(href="/my-work")
      assert html =~ "hero-user-circle"
    end

    test "renders the My Work link exactly once when inside a board scope" do
      user = user_fixture()
      board = board_fixture(user)
      assigns = %{current_scope: scope_for(user), active: nil, board: board}

      html =
        rendered_to_string(~H"""
        <SideNav.side_nav current_scope={@current_scope} active={@active} board={@board} />
        """)

      assert length(Regex.scan(~r/href="\/my-work"/, html)) == 1
    end

    test "active state highlights the My Work entry when :my_work is passed" do
      user = user_fixture()
      assigns = %{current_scope: scope_for(user), active: :my_work, board: nil}

      html =
        rendered_to_string(~H"""
        <SideNav.side_nav current_scope={@current_scope} active={@active} board={@board} />
        """)

      [_, after_href] = String.split(html, ~s(href="/my-work"), parts: 2)
      [row_inner, _] = String.split(after_href, "</a>", parts: 2)

      assert row_inner =~ "var(--surface)"
      assert row_inner =~ "var(--stride-orange)"
      assert row_inner =~ "My Work"
    end

    test "the My Work entry is not highlighted when another page is active" do
      user = user_fixture()
      assigns = %{current_scope: scope_for(user), active: :agents, board: nil}

      html =
        rendered_to_string(~H"""
        <SideNav.side_nav current_scope={@current_scope} active={@active} board={@board} />
        """)

      [_, after_href] = String.split(html, ~s(href="/my-work"), parts: 2)
      [row_inner, _] = String.split(after_href, "</a>", parts: 2)

      assert row_inner =~ "var(--ink-4)"
      refute row_inner =~ "var(--stride-orange)"
    end

    test "My Work is listed second in the primary nav items, after Boards" do
      assert [:boards, :my_work | _] = Enum.map(SideNav.primary_nav_items(), & &1.id)
    end
  end

  describe "side_nav/1 — Organization entry (W2395)" do
    defp membership_scope(user, role) do
      user
      |> scope_for()
      |> Scope.put_organization_membership(%OrganizationMember{role: role})
    end

    defp render_nav(scope, active \\ nil) do
      assigns = %{current_scope: scope, active: active, board: nil}

      rendered_to_string(~H"""
      <SideNav.side_nav current_scope={@current_scope} active={@active} board={@board} />
      """)
    end

    test "shows an Organization link to /org for an org-admin" do
      html = render_nav(membership_scope(user_fixture(), :org_admin))

      assert html =~ ~s(href="/org")
      assert html =~ "Organization"
    end

    test "hides the link from a member, a free user, a site admin and a nil scope" do
      for scope <- [
            membership_scope(user_fixture(), :member),
            scope_for(user_fixture()),
            scope_for(admin_fixture()),
            nil
          ] do
        refute render_nav(scope) =~ ~s(href="/org")
      end
    end

    test "highlights the Organization link when active is :organization" do
      html = render_nav(membership_scope(user_fixture(), :org_admin), :organization)

      [link] = Regex.run(~r/<a[^>]*href="\/org"[^>]*>/, html)
      assert link =~ "font-weight: 600"
    end

    test "organization_nav_items/1 returns one item only for an org-admin" do
      org_admin_scope = membership_scope(user_fixture(), :org_admin)
      member_scope = membership_scope(user_fixture(), :member)

      assert [%{id: :organization, path: "/org"}] =
               SideNav.organization_nav_items(org_admin_scope)

      assert SideNav.organization_nav_items(member_scope) == []
      assert SideNav.organization_nav_items(nil) == []
    end
  end

  describe "side_nav/1 — Imports entry (W3056)" do
    defp import_scope(flag_on?) do
      user = user_fixture()
      if flag_on?, do: :ok = Kanban.FeatureFlags.enable_for_user(:jira_import, user)
      scope_for(user)
    end

    defp render_import_nav(scope, active \\ nil) do
      assigns = %{current_scope: scope, active: active, board: nil}

      rendered_to_string(~H"""
      <SideNav.side_nav current_scope={@current_scope} active={@active} board={@board} />
      """)
    end

    test "shows the Imports link to /imports with the flag on" do
      html = render_import_nav(import_scope(true))

      assert html =~ ~s(href="/imports")
      assert html =~ "Imports"
    end

    test "hides the entry with the flag off, and for a nil scope" do
      refute render_import_nav(import_scope(false)) =~ ~s(href="/imports")
      refute render_import_nav(nil) =~ ~s(href="/imports")
    end

    test "highlights the Imports link when active is :imports" do
      html = render_import_nav(import_scope(true), :imports)

      [link] = Regex.run(~r/<a[^>]*href="\/imports"[^>]*>/, html)
      assert link =~ "font-weight: 600"
    end

    test "import_nav_items/1 returns one item only with the flag on" do
      assert [%{id: :imports, path: "/imports"}] =
               true |> import_scope() |> SideNav.import_nav_items()

      assert false |> import_scope() |> SideNav.import_nav_items() == []
      assert SideNav.import_nav_items(nil) == []
    end
  end

  describe "side_nav/1 — mobile drawer markup" do
    test "sidebar renders with the drawer-ready id and responsive classes" do
      user = user_fixture()
      assigns = %{current_scope: scope_for(user), active: nil, board: nil}

      html =
        rendered_to_string(~H"""
        <SideNav.side_nav current_scope={@current_scope} active={@active} board={@board} />
        """)

      # The sidebar must carry id="app-sidebar" so the JS Sidebar hook can target it.
      assert html =~ ~s(id="app-sidebar")

      # Mobile drawer: fixed positioning + off-canvas translate by default.
      assert html =~ "fixed"
      assert html =~ "-translate-x-full"
      assert html =~ "transition-transform"

      # Desktop reset: md:static + md:translate-x-0 restores the inline 160px sidebar.
      assert html =~ "md:static"
      assert html =~ "md:translate-x-0"
      assert html =~ "md:w-[160px]"
    end
  end

  describe "landmarks" do
    test "the sidebar's two navs carry different accessible names" do
      user = user_fixture()
      assigns = %{current_scope: scope_for(user), active: nil, board: nil}

      html =
        rendered_to_string(~H"""
        <SideNav.side_nav current_scope={@current_scope} active={@active} board={@board} />
        """)

      labels =
        html
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("nav")
        |> Enum.flat_map(&LazyHTML.attribute(&1, "aria-label"))

      assert labels == ["Workspace", "Resources and information"]
    end

    test "the WinTop bar is a <header>, so its contents sit in the banner landmark" do
      assigns = %{}

      html =
        rendered_to_string(~H"""
        <Layouts.win_top page_title="Boards" />
        """)

      assert html |> LazyHTML.from_fragment() |> LazyHTML.query("header") |> Enum.count() == 1
      assert html =~ ~r{^\s*<header}
    end
  end

  describe "app/1 — mobile drawer backdrop" do
    test "renders the backdrop element for backdrop-close when signed in" do
      user = user_fixture()
      assigns = %{current_scope: scope_for(user), flash: %{}}

      html =
        rendered_to_string(~H"""
        <Layouts.app current_scope={@current_scope} flash={@flash}>
          <span>content</span>
        </Layouts.app>
        """)

      # The backdrop the JS Sidebar hook reveals when the drawer is open; a
      # click on it closes the drawer.
      assert html =~ "data-sidebar-backdrop"
      # Hidden by default (and on desktop) and a dim overlay when shown.
      assert html =~ "bg-black/40"
      assert html =~ ~s(aria-hidden="true")
    end

    test "omits the sidebar and backdrop when signed out" do
      assigns = %{current_scope: nil, flash: %{}}

      html =
        rendered_to_string(~H"""
        <Layouts.app current_scope={@current_scope} flash={@flash}>
          <span>content</span>
        </Layouts.app>
        """)

      refute html =~ "data-sidebar-backdrop"
      refute html =~ ~s(id="app-sidebar")
    end
  end

  describe "win_top/1 — sidebar toggle" do
    test "renders the hamburger toggle when show_sidebar_toggle is true" do
      assigns = %{show_sidebar_toggle: true}

      html =
        rendered_to_string(~H"""
        <Layouts.win_top show_sidebar_toggle={@show_sidebar_toggle} />
        """)

      assert html =~ "data-sidebar-toggle"
      assert html =~ ~s(aria-controls="app-sidebar")
      assert html =~ ~s(aria-expanded="false")
      assert html =~ "md:hidden"
      # 44x44 tap target
      assert html =~ "w-11 h-11"
    end

    test "omits the hamburger toggle when show_sidebar_toggle is false" do
      assigns = %{show_sidebar_toggle: false}

      html =
        rendered_to_string(~H"""
        <Layouts.win_top show_sidebar_toggle={@show_sidebar_toggle} />
        """)

      refute html =~ "data-sidebar-toggle"
    end
  end

  describe "win_top/1 — notification bell" do
    defp win_top_html(scope) do
      assigns = %{current_scope: scope}

      rendered_to_string(~H"""
      <Layouts.win_top current_scope={@current_scope} />
      """)
    end

    defp scope_with_count(count) do
      %{scope_for(user_fixture()) | unread_notifications: count}
    end

    test "renders the bell with a badge when the scope has 3 unread" do
      html = win_top_html(scope_with_count(3))

      assert html =~ ~s(id="notification-bell")
      assert html =~ ~s(href="/notifications")
      assert html =~ ~s(aria-label="3 unread notifications")
      assert html =~ ~r/id="notification-bell-badge"[^>]*>\s*3\s*</
    end

    test "uses the singular label for one unread notification" do
      assert win_top_html(scope_with_count(1)) =~ ~s(aria-label="1 unread notification")
    end

    test "renders the bell without a badge when the count is nil or 0" do
      for count <- [nil, 0] do
        html = win_top_html(scope_with_count(count))

        assert html =~ ~s(id="notification-bell")
        assert html =~ ~s(aria-label="Notifications")
        refute html =~ "notification-bell-badge"
      end
    end

    test "a locked scope shows a lock and no badge, whatever the count" do
      for count <- [nil, 0, 3, 100] do
        html = win_top_html(%{scope_with_count(count) | notifications_locked: true})

        assert html =~ ~s(id="notification-bell")
        assert html =~ ~s(href="/notifications")
        assert html =~ "data-notification-bell-locked"
        assert html =~ ~s(id="notification-bell-lock")
        assert html =~ "hero-lock-closed"
        assert html =~ ~s[aria-label="Notifications (available to organizations)"]
        refute html =~ "notification-bell-badge"
      end
    end

    test "an unlocked scope shows no lock" do
      html = win_top_html(scope_with_count(3))

      refute html =~ "data-notification-bell-locked"
      refute html =~ "notification-bell-lock"
    end

    test "translates the locked label" do
      Gettext.with_locale(KanbanWeb.Gettext, "de", fn ->
        html = win_top_html(%{scope_with_count(nil) | notifications_locked: true})

        assert html =~ ~s[aria-label="Benachrichtigungen (für Organisationen verfügbar)"]
      end)
    end

    test "caps the badge at 99+" do
      assert win_top_html(scope_with_count(100)) =~ ~r/>\s*99\+\s*</
      assert win_top_html(scope_with_count(99)) =~ ~r/>\s*99\s*</
    end

    test "keeps a 44px tap target on mobile" do
      assert win_top_html(scope_with_count(0)) =~ "w-11 h-11 md:w-8 md:h-8"
    end

    test "pins the bell outside the page actions" do
      scope = scope_with_count(2)
      assigns = %{current_scope: scope}

      html =
        rendered_to_string(~H"""
        <Layouts.win_top current_scope={@current_scope}>
          <:actions><button id="page-action">New board</button></:actions>
        </Layouts.win_top>
        """)

      [actions] = Regex.run(~r/<div[^>]*data-win-top-actions.*?<\/div>/s, html)
      assert actions =~ "page-action"
      refute actions =~ "notification-bell"
      # below lg the actions wrap onto their own full-width row; no overflow
      # container, so dropdown menus inside the actions are never clipped
      refute actions =~ "overflow"
      assert actions =~ "max-lg:basis-full"
      assert html =~ "flex-wrap lg:flex-nowrap"
      assert html =~ ~r/id="notification-bell"[^>]*class="[^"]*shrink-0/
    end

    test "renders no actions row when a page has no actions" do
      refute win_top_html(scope_with_count(0)) =~ "data-win-top-actions"
    end

    test "renders no bell without a signed-in user" do
      refute win_top_html(nil) =~ "notification-bell"
    end

    test "app/1 passes the scope's count through to the bell" do
      assigns = %{current_scope: scope_with_count(7)}

      html =
        rendered_to_string(~H"""
        <Layouts.app flash={%{}} current_scope={@current_scope}>content</Layouts.app>
        """)

      assert html =~ ~s(aria-label="7 unread notifications")
    end
  end
end
