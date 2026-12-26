defmodule KanbanWeb.ResourcesLive.ShowTest do
  use KanbanWeb.ConnCase

  import Phoenix.LiveViewTest

  alias KanbanWeb.ResourcesLive.HowToData
  alias KanbanWeb.ResourcesLive.Show

  describe "GET /resources/:id" do
    test "renders how-to page for valid id", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/resources/creating-your-first-board")

      assert html =~ "Creating Your First Board"
      assert html =~ "Learn how to create and configure"
      assert html =~ "Back to Resources"
    end

    test "renders 404 state for invalid id", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/resources/nonexistent-guide")

      assert html =~ "Guide not found"
      assert html =~ "doesn&#39;t exist or may have been moved"
      assert html =~ "Browse all guides"
    end

    test "is accessible without authentication", %{conn: conn} do
      conn = get(conn, ~p"/resources/creating-your-first-board")
      assert conn.status == 200
    end

    # The guides are not translated, so the text on the tiles, the subagent roll-up
    # included, must reach a reader in every supported locale.
    test "Watching Your Agents shows the rules of the tiles in every locale", %{conn: conn} do
      locales = Enum.map(KanbanWeb.NavComponents.supported_locales(), & &1.code)
      assert length(locales) == 7

      for locale <- locales do
        {:ok, _view, html} =
          conn
          |> Plug.Test.init_test_session(%{"locale" => locale})
          |> live(~p"/resources/watching-your-agents")

        assert html =~ "its work is rolled up into its parent&#39;s", locale
        assert html =~ "via stride:task-runner", locale
        assert html =~ "is the work of the agent that claimed it", locale
        assert html =~ "A task waiting in Review is never Silent or Stuck", locale
        assert html =~ "its tile names the goal and the target", locale
        assert html =~ "Each task an agent holds has a tile of its own", locale
        assert html =~ "No live reporting - update the Stride plugin", locale
        assert html =~ "each tile shows the task&#39;s last hook outcome", locale
        assert html =~ "the top of <strong>Needs you</strong> until a newer attempt", locale
        assert html =~ "comes first: tasks whose agent waits for its user", locale
        assert html =~ "then tasks with a failed hook", locale
        refute html =~ "Why Targets Are at Risk", locale
      end
    end
  end

  describe "guide pages with numbered lists" do
    test "renders the claim-complete lifecycle as an ordered list", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/resources/claim-complete-workflow")

      assert html =~ ~s(<ol class="list-decimal list-inside space-y-1 my-2">)

      assert html =~
               "<li><strong>Backlog</strong> → planned work, not offered to agents (status <code"

      assert html =~ "<p>Agents automatically discover, claim, and complete tasks"
      refute html =~ "1. <strong>Backlog</strong>"
      # A list wrapped in <p> comes back with <br/> between its items.
      assert html =~ ~r{<ol class="list-decimal[^"]*">\s*<li><strong>Backlog</strong>}
      refute html =~ "<br/><li>"
    end

    test "renders the review steps as ordered lists", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/resources/reviewing-completed-work")

      assert html =~ ~r{<ol class="list-decimal[^"]*">\s*<li>Click <strong>Approve</strong>}
      assert html =~ "<li>Click <strong>Request changes</strong></li>"
      refute html =~ "Request Changes"
    end

    test "renders hook output as a code block", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/resources/debugging-hooks")

      assert html =~ ~s(<pre class="p-4 rounded-lg bg-base-200 overflow-x-auto">)
      refute html =~ "``"
    end

    test "names the add-task button in plain words", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/resources/adding-your-first-task")

      assert html =~ "<strong>Add Task</strong>"
      refute html =~ "&lt;span"
      refute html =~ "hero-plus-circle-solid"
    end

    test "renders each getting-started guide without raw markup", %{conn: conn} do
      for id <- [
            "creating-your-first-board",
            "understanding-columns",
            "adding-your-first-task",
            "inviting-team-members",
            "using-stride-with-a-team"
          ] do
        {:ok, _view, html} = live(conn, ~p"/resources/#{id}")

        refute html =~ "&lt;", "#{id} renders escaped HTML"
        refute html =~ "**", "#{id} renders a literal **"
        assert html =~ "<strong>", "#{id} renders no bold UI label"
      end
    end

    test "renders each working-with-tasks guide without raw markup", %{conn: conn} do
      for id <- [
            "writing-tasks-for-ai",
            "monitoring-task-progress",
            "reviewing-completed-work",
            "organizing-with-dependencies",
            "using-complexity-priority",
            "working-with-goals"
          ] do
        {:ok, _view, html} = live(conn, ~p"/resources/#{id}")

        refute html =~ "&lt;", "#{id} renders escaped HTML"
        refute html =~ "**", "#{id} renders a literal **"
        assert html =~ "<strong>", "#{id} renders no bold UI label"
      end
    end

    test "renders each developer guide without raw markup", %{conn: conn} do
      for id <- [
            "setting-up-hooks",
            "api-authentication",
            "claim-complete-workflow",
            "debugging-hooks"
          ] do
        {:ok, _view, html} = live(conn, ~p"/resources/#{id}")

        refute html =~ "&lt;", "#{id} renders escaped HTML"
        refute html =~ "**", "#{id} renders a literal **"
        assert html =~ "<strong>", "#{id} renders no bold UI label"
      end
    end

    test "the developer guides show the recaptured hook and token images", %{conn: conn} do
      {:ok, _view, hooks} = live(conn, ~p"/resources/setting-up-hooks")
      assert hooks =~ ~s(src="/images/resources/guides/hooks-step-2.png")

      {:ok, _view, auth} = live(conn, ~p"/resources/api-authentication")

      for step <- 1..3 do
        assert auth =~ ~s(src="/images/resources/guides/api-auth-step-#{step}.png")
      end
    end

    test "renders each metrics guide without raw markup", %{conn: conn} do
      for id <- [
            "metrics-dashboard",
            "throughput-metrics",
            "cycle-time-metrics",
            "lead-time-metrics",
            "wait-time-metrics",
            "workspace-and-compliance-metrics"
          ] do
        {:ok, _view, html} = live(conn, ~p"/resources/#{id}")

        refute html =~ "&lt;", "#{id} renders escaped HTML"
        refute html =~ "**", "#{id} renders a literal **"
        assert html =~ "<strong>", "#{id} renders no bold UI label"
      end
    end

    test "the metrics guides show the new workspace, compliance and wait-time images",
         %{conn: conn} do
      {:ok, _view, wait} = live(conn, ~p"/resources/wait-time-metrics")
      assert wait =~ ~s(src="/images/resources/guides/wait-time-metrics-step-2.png")

      {:ok, _view, html} = live(conn, ~p"/resources/workspace-and-compliance-metrics")

      for step <- [2, 4, 8, 9] do
        assert html =~
                 ~s(src="/images/resources/guides/workspace-and-compliance-metrics-step-#{step}.png")
      end
    end

    test "renders each account guide without raw markup", %{conn: conn} do
      for id <- [
            "managing-your-account",
            "two-factor-authentication",
            "choosing-your-language-and-theme"
          ] do
        {:ok, _view, html} = live(conn, ~p"/resources/#{id}")

        refute html =~ "&lt;", "#{id} renders escaped HTML"
        refute html =~ "**", "#{id} renders a literal **"
        assert html =~ "<strong>", "#{id} renders no bold UI label"
      end
    end

    test "the account guides show the settings and two-factor screenshots", %{conn: conn} do
      {:ok, _view, account} = live(conn, ~p"/resources/managing-your-account")

      for step <- [1, 2, 4, 6, 7] do
        assert account =~
                 ~s(src="/images/resources/guides/managing-your-account-step-#{step}.png")
      end

      assert account =~ ~s(href="/users/notifications")
      assert account =~ ~s(href="/resources/two-factor-authentication")
      assert account =~ ~r{<code[^>]*>delete my account</code>}

      {:ok, _view, two_factor} = live(conn, ~p"/resources/two-factor-authentication")

      for step <- [3, 5] do
        assert two_factor =~
                 ~s(src="/images/resources/guides/two-factor-authentication-step-#{step}.png")
      end
    end

    test "renders each organizations guide with its links and screenshots", %{conn: conn} do
      images = %{
        "free-and-paid-boards" => [3, 4, 5],
        "working-in-a-workspace" => [2, 3, 5, 6, 8],
        "accepting-an-invitation" => [2, 4]
      }

      for {id, steps} <- images do
        {:ok, _view, html} = live(conn, ~p"/resources/#{id}")

        refute html =~ "&lt;", "#{id} renders escaped HTML"
        refute html =~ "**", "#{id} renders a literal **"
        assert html =~ "<strong>", "#{id} renders no bold UI label"

        for step <- steps do
          assert html =~ ~s(src="/images/resources/guides/#{id}-step-#{step}.png")
        end
      end

      {:ok, _view, free} = live(conn, ~p"/resources/free-and-paid-boards")
      assert free =~ ~s(href="/pricing")
      assert free =~ ~s(href="/resources/working-in-a-workspace")

      {:ok, _view, workspace} = live(conn, ~p"/resources/working-in-a-workspace")
      assert workspace =~ ~s(href="/resources/api-authentication")
      assert workspace =~ ~s(href="/resources/accepting-an-invitation")
    end

    test "renders each org-admin guide with its screenshots", %{conn: conn} do
      images = %{
        "administering-your-organization" => [2, 4, 6],
        "reading-the-organization-audit-log" => [3, 5],
        "streaming-your-audit-log-to-a-security-tool" => [],
        "organization-security-policy" => [2, 5],
        "keeping-and-holding-your-organizations-data" => [],
        "setting-up-single-sign-on" => [2, 4, 5],
        "provisioning-users-with-scim" => [2]
      }

      for {id, steps} <- images do
        {:ok, _view, html} = live(conn, ~p"/resources/#{id}")

        refute html =~ "&lt;", "#{id} renders escaped HTML"
        refute html =~ "**", "#{id} renders a literal **"
        assert html =~ "<strong>", "#{id} renders no bold UI label"
        assert html =~ "For org-admins", "#{id} doesn't say who it is for"

        for step <- steps do
          assert html =~ ~s(src="/images/resources/guides/#{id}-step-#{step}.png")
        end
      end

      {:ok, _view, streaming} =
        live(conn, ~p"/resources/streaming-your-audit-log-to-a-security-tool")

      assert streaming =~ "Streaming Your Audit Log to a Security Tool"
      assert streaming =~ "Sending Test Events"
      assert streaming =~ ~s(href="/resources/reading-the-organization-audit-log")

      for step <- [2, 8], theme <- ["light", "dark"] do
        assert streaming =~
                 ~s(src="/images/resources/guides/streaming-your-audit-log-to-a-security-tool-step-#{step}-#{theme}.png")
      end

      {:ok, _view, audit} = live(conn, ~p"/resources/reading-the-organization-audit-log")
      assert audit =~ ~s(href="/resources/streaming-your-audit-log-to-a-security-tool")

      {:ok, _view, holds} =
        live(conn, ~p"/resources/keeping-and-holding-your-organizations-data")

      assert holds =~ "Keeping and Holding Your Organization&#39;s Data"
      assert holds =~ "What a Hold Can&#39;t Do"
      assert holds =~ ~s(href="/resources/organization-security-policy")
      assert holds =~ ~s(href="/resources/streaming-your-audit-log-to-a-security-tool")
      refute holds =~ ~s(href="/docs), "the guide links to docs/, not another guide"

      for step <- [2, 3, 5, 8, 9], theme <- ["light", "dark"] do
        assert holds =~
                 ~s(src="/images/resources/guides/keeping-and-holding-your-organizations-data-step-#{step}-#{theme}.png")
      end

      {:ok, _view, policy} = live(conn, ~p"/resources/organization-security-policy")
      assert policy =~ ~s(href="/resources/keeping-and-holding-your-organizations-data")
      assert policy =~ "<strong>Save archived task retention</strong>"

      {:ok, _view, console} = live(conn, ~p"/resources/administering-your-organization")
      assert console =~ "<strong>Legal holds</strong>"

      {:ok, _view, sso} = live(conn, ~p"/resources/setting-up-single-sign-on")
      assert sso =~ ~r{<code[^>]*>_stride-verification\.</code>}
      assert sso =~ ~s(href="/resources/provisioning-users-with-scim")
    end

    test "renders each task-details guide with its links and screenshots", %{conn: conn} do
      images = %{
        "reading-a-tasks-details" => [2, 3, 4, 6, 7, 8],
        "commenting-and-mentioning" => [4, 7],
        "attaching-files-to-tasks-and-comments" => []
      }

      for {id, steps} <- images do
        {:ok, _view, html} = live(conn, ~p"/resources/#{id}")

        refute html =~ "&lt;", "#{id} renders escaped HTML"
        refute html =~ "**", "#{id} renders a literal **"
        assert html =~ "<strong>", "#{id} renders no bold UI label"

        for step <- steps do
          assert html =~ ~s(src="/images/resources/guides/#{id}-step-#{step}.png")
        end
      end

      {:ok, _view, details} = live(conn, ~p"/resources/reading-a-tasks-details")

      for target <-
            ~w(managing-board-settings free-and-paid-boards reviewing-completed-work commenting-and-mentioning reviewing-changes-for-security) do
        assert details =~ ~s(href="/resources/#{target}")
      end

      {:ok, _view, comments} = live(conn, ~p"/resources/commenting-and-mentioning")
      assert comments =~ ~s(href="/resources/free-and-paid-boards")
    end

    test "renders each notifications-and-integrations guide", %{conn: conn} do
      images = %{
        "staying-informed-with-notifications" => [3, 4, 5],
        "connecting-webhooks-slack-and-discord" => [2, 3, 4, 5]
      }

      for {id, steps} <- images do
        {:ok, _view, html} = live(conn, ~p"/resources/#{id}")

        refute html =~ "&lt;", "#{id} renders escaped HTML"
        refute html =~ "**", "#{id} renders a literal **"
        assert html =~ "<strong>", "#{id} renders no bold UI label"
        assert html =~ ~s(href="/resources/free-and-paid-boards")

        for step <- steps do
          assert html =~ ~s(src="/images/resources/guides/#{id}-step-#{step}.png")
        end
      end

      {:ok, _view, webhooks} = live(conn, ~p"/resources/connecting-webhooks-slack-and-discord")

      assert webhooks =~
               ~s(href="https://raw.githubusercontent.com/cheezy/kanban/refs/heads/main/docs/webhooks.md")

      {:ok, _view, mcp} = live(conn, ~p"/resources/connecting-an-mcp-client")

      refute mcp =~ "&lt;", "the MCP guide renders escaped HTML"
      refute mcp =~ "**", "the MCP guide renders a literal **"
      assert mcp =~ "<pre"
      assert mcp =~ "https://www.stridelikeaboss.com/api/mcp"

      for target <- ~w(api-authentication claim-complete-workflow free-and-paid-boards) do
        assert mcp =~ ~s(href="/resources/#{target}")
      end
    end

    test "renders the installing-the-stride-plugin guide", %{conn: conn} do
      id = "installing-the-stride-plugin"
      assert id in Enum.map(HowToData.all_how_tos(), & &1.id)
      {:ok, guide} = HowToData.get_how_to(id)

      {:ok, _view, html} = live(conn, ~p"/resources/installing-the-stride-plugin")

      assert html =~ "Installing the Stride Plugin"

      for step <- guide.steps do
        assert html =~ step.title, "the plugin guide doesn't show the step #{step.title}"
      end

      refute html =~ "&lt;", "the plugin guide renders escaped HTML"
      refute html =~ "**", "the plugin guide renders a literal **"
      assert html =~ "<pre"
      assert html =~ "<li>"
      # Long inline commands wrap on a phone instead of pushing the page sideways.
      assert html =~ "break-words"
      assert html =~ "/plugin install stride@stride-marketplace"

      # Every step is a terminal step, so the guide shows no screenshot.
      refute html =~ ~s(src="/images/resources/guides/#{id})

      # A link in the guide's own text, not the previous/next navigation,
      # which also links to setting-up-hooks.
      for target <- ~w(api-authentication setting-up-hooks claim-complete-workflow) do
        assert html =~ ~s|href="/resources/#{target}" class="text-[var(--ink)]|
      end

      assert html =~ ~s|href="https://github.com/cheezy/stride-lite" class="text-[var(--ink)]|
      # The Next link, not the step 2 link, leads on to the next guide in the
      # developer chain.
      assert html =~ ~s|href="/resources/setting-up-hooks" data-phx-link="redirect"|
    end

    test "renders the turning-an-idea-into-tasks guide", %{conn: conn} do
      id = "turning-an-idea-into-tasks"
      assert id in Enum.map(HowToData.all_how_tos(), & &1.id)
      {:ok, guide} = HowToData.get_how_to(id)

      {:ok, _view, html} = live(conn, ~p"/resources/turning-an-idea-into-tasks")

      assert html =~ "Turning an Idea Into Tasks"

      for step <- guide.steps do
        assert html =~ step.title, "the Ideation guide doesn't show the step #{step.title}"
      end

      refute html =~ "&lt;", "the Ideation guide renders escaped HTML"
      refute html =~ "**", "the Ideation guide renders a literal **"
      assert html =~ "<strong>Backlog</strong>"
      assert html =~ "<strong>Promote children to Ready</strong>"
      assert html =~ "<pre"
      assert html =~ "<li>"
      assert html =~ "<code"
      # Long inline commands wrap on a phone instead of pushing the page sideways.
      assert html =~ "break-words"
      assert html =~ "/plugin install stride-ideation@stride-marketplace"

      # Only step 8 shows the Stride app; the terminal steps show no screenshot.
      assert html =~ ~s(src="/images/resources/guides/#{id}-step-8.png")

      assert length(
               Regex.scan(
                 ~r{src="/images/resources/guides/turning-an-idea-into-tasks-step-},
                 html
               )
             ) ==
               1

      # Links in the guide's own text, not the previous/next navigation.
      for target <-
            ~w(installing-the-stride-plugin writing-tasks-for-ai api-authentication working-with-goals) do
        assert html =~ ~s|href="/resources/#{target}" class="text-[var(--ink)]|
      end

      assert html =~ ~s|href="https://github.com/cheezy/stride-ideation" class="text-[var(--ink)]|

      # The Previous and Next links lead along the ai-agents chain.
      assert html =~ ~s|href="/resources/installing-the-stride-plugin" data-phx-link="redirect"|
      assert html =~ ~s|href="/resources/setting-up-hooks" data-phx-link="redirect"|
    end

    test "renders the reviewing-changes-for-security guide", %{conn: conn} do
      id = "reviewing-changes-for-security"
      assert id in Enum.map(HowToData.all_how_tos(), & &1.id)
      {:ok, guide} = HowToData.get_how_to(id)

      {:ok, _view, html} = live(conn, ~p"/resources/reviewing-changes-for-security")

      assert html =~ "Reviewing Changes for Security"

      for step <- guide.steps do
        assert html =~ step.title, "the Security Review guide doesn't show the step #{step.title}"
      end

      refute html =~ "&lt;", "the Security Review guide renders escaped HTML"
      refute html =~ "**", "the Security Review guide renders a literal **"
      assert html =~ "<strong>Review queue</strong>"
      assert html =~ "<strong>Security considerations</strong>"
      assert html =~ "<strong>Mitigated</strong>"
      assert html =~ "<pre"
      assert html =~ "<li>"
      assert html =~ "<code"
      # Long inline commands wrap on a phone instead of pushing the page sideways.
      assert html =~ "break-words"
      assert html =~ "/plugin install stride-security-review@stride-marketplace"
      assert html =~ "/stride-security-review:security-review"
      assert html =~ "Pi has no Security Review port."

      # Only steps 7 and 8 show the Stride app; the terminal steps show no screenshot.
      assert html =~ ~s(src="/images/resources/guides/#{id}-step-7.png")
      assert html =~ ~s(src="/images/resources/guides/#{id}-step-8.png")

      assert length(
               Regex.scan(
                 ~r{src="/images/resources/guides/reviewing-changes-for-security-step-},
                 html
               )
             ) ==
               2

      # Links in the guide's own text, not the previous/next navigation.
      for target <-
            ~w(installing-the-stride-plugin api-authentication reviewing-completed-work reading-a-tasks-details) do
        assert html =~ ~s|href="/resources/#{target}" class="text-[var(--ink)]|
      end

      assert html =~
               ~s|href="https://github.com/cheezy/stride-security-review" class="text-[var(--ink)]|

      # The Next link leads along the reviewing chain; it opens that chain.
      assert html =~ ~s|href="/resources/reviewing-completed-work" data-phx-link="redirect"|
    end

    test "renders the exploratory-testing-with-agents guide", %{conn: conn} do
      id = "exploratory-testing-with-agents"
      assert id in Enum.map(HowToData.all_how_tos(), & &1.id)
      {:ok, guide} = HowToData.get_how_to(id)

      {:ok, _view, html} = live(conn, ~p"/resources/exploratory-testing-with-agents")

      assert html =~ "Exploratory Testing With Agents"

      for step <- guide.steps do
        assert html =~ step.title,
               "the Exploratory Testing guide doesn't show the step #{step.title}"
      end

      refute html =~ "&lt;", "the Exploratory Testing guide renders escaped HTML"
      refute html =~ "**", "the Exploratory Testing guide renders a literal **"
      assert html =~ "<strong>Manual Tests</strong>"
      assert html =~ "<strong>Testing Strategy</strong>"
      assert html =~ "<strong>Review queue</strong>"
      assert html =~ "<strong>Completion notes</strong>"
      assert html =~ "<pre"
      assert html =~ "<li>"
      assert html =~ "<code"
      # Long inline commands wrap on a phone instead of pushing the page sideways.
      assert html =~ "break-words"
      assert html =~ "/plugin install stride-exploratory-testing@stride-marketplace"
      assert html =~ "Pi has no Exploratory Testing port."

      # Only steps 6 and 8 show the Stride app; the terminal steps show no screenshot.
      assert html =~ ~s(src="/images/resources/guides/#{id}-step-6.png")
      assert html =~ ~s(src="/images/resources/guides/#{id}-step-8.png")

      assert length(
               Regex.scan(
                 ~r{src="/images/resources/guides/exploratory-testing-with-agents-step-},
                 html
               )
             ) ==
               2

      # Links in the guide's own text, not the previous/next navigation.
      for target <-
            ~w(installing-the-stride-plugin writing-tasks-for-ai claim-complete-workflow reviewing-completed-work api-authentication) do
        assert html =~ ~s|href="/resources/#{target}" class="text-[var(--ink)]|
      end

      assert html =~
               ~s|href="https://github.com/cheezy/stride-exploratory-testing" class="text-[var(--ink)]|

      # Previous and Next lead along the automation chain.
      assert html =~
               ~s|href="/resources/reviewing-changes-for-security" data-phx-link="redirect"|

      assert html =~ ~s|href="/resources/setting-up-hooks" data-phx-link="redirect"|
    end

    test "renders the choosing-your-language-and-theme guide", %{conn: conn} do
      id = "choosing-your-language-and-theme"
      assert id in Enum.map(HowToData.all_how_tos(), & &1.id)
      {:ok, guide} = HowToData.get_how_to(id)

      {:ok, _view, html} = live(conn, ~p"/resources/choosing-your-language-and-theme")

      assert html =~ "Choosing Your Language and Theme"

      for step <- guide.steps do
        assert html =~ step.title,
               "the language and theme guide doesn't show the step #{step.title}"
      end

      refute html =~ "&lt;", "the language and theme guide renders escaped HTML"
      refute html =~ "**", "the language and theme guide renders a literal **"

      for label <- ["Log out", "System", "Light", "Dark"] do
        assert html =~ "<strong>#{label}</strong>"
      end

      assert html =~ "<li>"
      assert html =~ "<code"
      assert html =~ "日本語"

      # The in-app menu, the public pages' menu and the theme switch.
      for step <- [1, 2, 5] do
        assert html =~ ~s(src="/images/resources/guides/#{id}-step-#{step}.png")
      end

      assert length(Regex.scan(~r{src="/images/resources/guides/#{id}-step-}, html)) == 3

      assert html =~ ~s|href="/resources/managing-your-account" class="text-[var(--ink)]|

      # Previous and Next lead along the beginner chain.
      assert html =~ ~s|href="/resources/two-factor-authentication" data-phx-link="redirect"|
      assert html =~ ~s|href="/resources/accepting-an-invitation" data-phx-link="redirect"|
    end

    test "renders the working-with-goals guide", %{conn: conn} do
      id = "working-with-goals"
      assert id in Enum.map(HowToData.all_how_tos(), & &1.id)
      {:ok, guide} = HowToData.get_how_to(id)

      {:ok, _view, html} = live(conn, ~p"/resources/working-with-goals")

      assert html =~ "Working With Goals"

      for step <- guide.steps do
        assert html =~ step.title, "the goals guide doesn't show the step #{step.title}"
      end

      refute html =~ "&lt;", "the goals guide renders escaped HTML"
      refute html =~ "**", "the goals guide renders a literal **"
      assert html =~ "<strong>New goal</strong>"
      assert html =~ "<li>"
      assert html =~ "<code"
      # The long goal-page route in inline code wraps instead of pushing the page sideways.
      assert html =~ "break-words"

      # Steps 2, 4 and 5 show a screenshot; the steps with image: nil show none.
      for n <- [2, 4, 5] do
        assert html =~ ~s(src="/images/resources/guides/working-with-goals-step-#{n}.png")
      end

      assert length(Regex.scan(~r{src="/images/resources/guides/working-with-goals-step-}, html)) ==
               3

      # Links in the guide's own text, not the previous/next navigation.
      for target <-
            ~w(planning-with-targets organizing-with-dependencies using-stride-with-a-team setting-up-hooks archiving-tasks) do
        assert html =~ ~s|href="/resources/#{target}" class="text-[var(--ink)]|
      end

      # The Previous and Next links lead along the best-practices chain.
      assert html =~ ~s|href="/resources/using-complexity-priority" data-phx-link="redirect"|
      assert html =~ ~s|href="/resources/metrics-dashboard" data-phx-link="redirect"|

      # The guides that mention goals link back to this one.
      for back <- ~w(planning-with-targets organizing-with-dependencies) do
        {:ok, _view, back_html} = live(conn, ~p"/resources/#{back}")
        assert back_html =~ ~s|href="/resources/working-with-goals" class="text-[var(--ink)]|
      end
    end

    test "renders each agents-and-planning guide with its links and screenshots", %{conn: conn} do
      images = %{
        # Its screenshots left with the screens they showed, the last two with
        # the roster (W3362).
        "watching-your-agents" => [],
        "your-work-across-boards" => [2],
        "planning-with-targets" => [1, 2, 3, 5, 9],
        "planning-with-programs" => [1, 2, 3, 6, 9]
      }

      for {id, steps} <- images do
        {:ok, _view, html} = live(conn, ~p"/resources/#{id}")

        refute html =~ "&lt;", "#{id} renders escaped HTML"
        refute html =~ "**", "#{id} renders a literal **"
        assert html =~ "<strong>", "#{id} renders no bold UI label"

        for step <- steps do
          assert html =~ ~s(src="/images/resources/guides/#{id}-step-#{step}.png")
        end
      end

      {:ok, _view, agents} = live(conn, ~p"/resources/watching-your-agents")
      assert agents =~ ~s(href="/resources/planning-with-targets")
      # The goal-owner link moved to Planning With Targets with the
      # interventions (W3184).
      refute agents =~ ~s(href="/resources/using-stride-with-a-team")

      {:ok, _view, my_work} = live(conn, ~p"/resources/your-work-across-boards")
      assert my_work =~ ~s(href="/resources/planning-with-targets")

      # Targets and programs link to each other.
      {:ok, _view, targets} = live(conn, ~p"/resources/planning-with-targets")
      assert targets =~ ~s(href="/resources/planning-with-programs")

      {:ok, _view, programs} = live(conn, ~p"/resources/planning-with-programs")
      assert programs =~ ~s(href="/resources/planning-with-targets")
      assert programs =~ ~s(href="/resources/staying-informed-with-notifications")
    end

    test "serves Watch Your Agents Work with its title, bold labels and links", %{conn: conn} do
      {:ok, view, html} = live(conn, ~p"/resources/watch-your-agents-work")

      assert page_title(view) =~ "Watch Your Agents Work"
      assert html =~ "Following the Steps"
      assert html =~ "<strong>Open details</strong>"
      assert html =~ ~s(href="/resources/watching-your-agents")
      refute html =~ "**", "renders a literal **"

      # The hook's output file shows in code, and the guide says Stride never stores it.
      assert html =~ ".stride/.hook-result-after_doing.json"
      assert html =~ "<code"
      assert html =~ "Stride doesn&#39;t store it."

      {:ok, _view, watching} = live(conn, ~p"/resources/watching-your-agents")
      assert watching =~ ~s(href="/resources/watch-your-agents-work")
    end

    test "renders each boards guide with its links and screenshots", %{conn: conn} do
      images = %{
        "managing-board-settings" => [2, 4, 5],
        "finding-work-with-search-and-filters" => [2, 6],
        "bulk-editing-cards" => [2, 3],
        "archiving-tasks" => [2, 4]
      }

      for {id, steps} <- images do
        {:ok, _view, html} = live(conn, ~p"/resources/#{id}")

        refute html =~ "&lt;", "#{id} renders escaped HTML"
        refute html =~ "**", "#{id} renders a literal **"
        assert html =~ "<strong>", "#{id} renders no bold UI label"

        for step <- steps do
          assert html =~ ~s(src="/images/resources/guides/#{id}-step-#{step}.png")
        end
      end

      {:ok, _view, filters} = live(conn, ~p"/resources/finding-work-with-search-and-filters")
      assert filters =~ ~s(href="/resources/monitoring-task-progress")
      assert filters =~ ~r{<code[^>]*>/</code>}

      {:ok, _view, bulk} = live(conn, ~p"/resources/bulk-editing-cards")
      assert bulk =~ ~s(href="/resources/free-and-paid-boards")
      assert bulk =~ ~s(href="/resources/archiving-tasks")
    end

    test "the reviewing guide shows the Review queue screenshots", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/resources/reviewing-completed-work")

      for step <- 2..5 do
        assert html =~
                 ~s(src="/images/resources/guides/reviewing-completed-work-step-#{step}.png")
      end

      assert html =~ "<strong>Review queue</strong>"
      assert html =~ "<strong>Notes for the agent</strong>"
    end

    test "the members guide renders the invitation and free-board steps", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/resources/inviting-team-members")

      assert html =~ "<strong>Invite with Edit Access</strong>"
      assert html =~ "holds up to 3 people"
      assert html =~ "When Stride&#39;s plans are switched on"
    end
  end

  describe "mount/3 with valid how-to" do
    test "assigns how_to data", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/resources/creating-your-first-board")

      html = render(view)
      assert html =~ "Creating Your First Board"
      assert html =~ "Access Your Boards Dashboard"
    end

    test "assigns page_title from how_to title", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/resources/setting-up-hooks")

      # The page title should reflect the how-to
      assert page_title(view) =~ "Setting Up Hook Execution"
    end

    test "assigns navigation for previous/next guides", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/resources/understanding-columns")

      # This guide should have navigation
      assert html =~ "Previous" or html =~ "Next"
    end
  end

  describe "mount/3 with invalid how-to" do
    test "assigns nil how_to", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/resources/invalid-id")

      assert html =~ "Guide not found"
      refute html =~ "You're all set"
    end

    test "sets page_title to Not Found", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/resources/invalid-id")

      assert page_title(view) =~ "Not Found"
    end
  end

  describe "hero section" do
    test "displays title", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/resources/api-authentication")

      assert html =~ "Configuring API Authentication"
    end

    test "displays description", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/resources/api-authentication")

      assert html =~ "Set up API tokens for secure access"
    end

    test "displays content type badge", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/resources/setting-up-hooks")

      # "tutorial" type
      assert html =~ "Tutorial"
      assert html =~ "hero-academic-cap"
    end

    test "displays reading time", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/resources/creating-your-first-board")

      assert html =~ "3 min read"
    end

    test "displays tags", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/resources/creating-your-first-board")

      assert html =~ "Getting Started"
      assert html =~ "Beginner"
      assert html =~ "Boards"
    end

    # The index reads ?tags= (a comma-separated list), so a chip that sent
    # ?tag= opened the index with no filter applied.
    test "each tag chip opens the index filtered to that tag", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/resources/creating-your-first-board")

      for tag <- ~w(getting-started beginner boards) do
        assert has_element?(view, ~s(a[href="/resources?tags=#{tag}"]))
      end

      refute render(view) =~ "/resources?tag="
    end
  end

  describe "steps content" do
    test "displays all steps with numbers", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/resources/creating-your-first-board")

      # Should have 4 steps (verify by checking step titles which are numbered)
      # The numbers are in div elements with the rounded-full class
      assert html =~ "rounded-full"
      assert html =~ "Access Your Boards Dashboard"
      assert html =~ "Choose a Board Type"
      assert html =~ "Enter Board Details"
      assert html =~ "Start Using Your Board"
    end

    test "displays step titles", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/resources/creating-your-first-board")

      assert html =~ "Access Your Boards Dashboard"
      assert html =~ "Choose a Board Type"
      assert html =~ "Enter Board Details"
      assert html =~ "Start Using Your Board"
    end

    test "displays step content", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/resources/creating-your-first-board")

      assert html =~ "<strong>Boards</strong>"
      assert html =~ "in the sidebar"
      refute html =~ "My Boards"
    end

    test "displays completion message after steps", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/resources/creating-your-first-board")

      # Note: apostrophe is HTML-encoded
      assert html =~ "You&#39;re all set!" or html =~ "You're all set!"
      assert html =~ "completed all the steps"
    end
  end

  describe "navigation" do
    test "shows back to resources link in hero", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/resources/creating-your-first-board")

      assert html =~ "Back to Resources"
      assert html =~ ~s(href="/resources")
    end

    test "shows back to all resources button at bottom", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/resources/creating-your-first-board")

      assert html =~ "Back to all resources"
    end

    test "shows next guide when available", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/resources/creating-your-first-board")

      # First guide in getting-started should have next
      assert html =~ "Next"
    end

    test "shows previous guide when available", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/resources/adding-your-first-task")

      # Should have previous (not first guide)
      assert html =~ "Previous"
    end

    test "previous/next links navigate correctly", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/resources/creating-your-first-board")

      # Should be able to navigate
      html = render(view)
      assert html =~ ~r/href="\/resources\/[a-z-]+"/
    end
  end

  describe "render_markdown/1" do
    test "converts bold text" do
      result = Show.render_markdown("This is **bold** text")
      assert result =~ "<strong>bold</strong>"
    end

    test "converts inline code" do
      result = Show.render_markdown("Use `mix test` command")
      assert result =~ "<code"
      assert result =~ "mix test"
    end

    test "lets long inline code wrap so it can't widen a phone-width page" do
      result = Show.render_markdown("Saved as `stride_workspace_metrics_14d_2026-10-23.pdf`")
      assert result =~ ~r{<code class="[^"]*\bbreak-words\b[^"]*">stride_workspace_metrics}
    end

    test "handles nil input" do
      assert Show.render_markdown(nil) == ""
    end

    test "converts list items" do
      result = Show.render_markdown("Items:\n- First\n- Second")
      assert result =~ "<ul"
      assert result =~ "<li>First</li>"
      assert result =~ "<li>Second</li>"
    end

    test "converts double newlines to paragraphs" do
      result = Show.render_markdown("First paragraph.\n\nSecond paragraph.")
      assert result =~ "<p>First paragraph.</p>"
      assert result =~ "<p>Second paragraph.</p>"
    end

    test "converts links" do
      result = Show.render_markdown("[Stride](https://example.com)")
      assert result =~ ~s(href="https://example.com")
      assert result =~ ">Stride</a>"
    end

    test "renders a numbered list as an ordered list" do
      result =
        Show.render_markdown(
          "Steps:\n\n1. **Open** the `form`\n2. Read [docs](https://example.com)\n3. Save"
        )

      assert result =~
               ~s(<ol class="list-decimal list-inside space-y-1 my-2">\n<li><strong>Open</strong> the <code)

      assert result =~ ~s(<li>Read <a href="https://example.com")
      assert result =~ "<li>Save</li>\n</ol>"
      assert result =~ "<p>Steps:</p>"
      refute result =~ "<p><ol"
      refute result =~ "1. "
    end

    test "keeps numbers inside a paragraph as plain text" do
      result = Show.render_markdown("Upgrade to version 2. Then restart.\nPage 3.5 explains why.")

      assert result == "<p>Upgrade to version 2. Then restart.<br/>Page 3.5 explains why.</p>"

      assert Show.render_markdown("Looking back:\n2026. was a year") ==
               "<p>Looking back:<br/>2026. was a year</p>"
    end

    test "renders an empty numbered item without crashing" do
      result = Show.render_markdown("1. First\n2.\n3. ")

      assert result ==
               ~s(<ol class="list-decimal list-inside space-y-1 my-2">\n<li>First</li>\n<li></li>\n<li></li>\n</ol>)
    end

    test "mixes bullet and numbered lists in one step" do
      result = Show.render_markdown("- Bullet\n1. Numbered\n- Bullet again")

      assert result ==
               Enum.join(
                 [
                   ~s(<ul class="list-disc list-inside space-y-1 my-2">\n<li>Bullet</li>\n</ul>),
                   ~s(<ol class="list-decimal list-inside space-y-1 my-2">\n<li>Numbered</li>\n</ol>),
                   ~s(<ul class="list-disc list-inside space-y-1 my-2">\n<li>Bullet again</li>\n</ul>)
                 ],
                 "\n"
               )
    end

    test "wraps the text after a list in its own paragraph" do
      result = Show.render_markdown("Lead:\n- a\n- b\nTrailing line.\n\n1. one\n\nAfter.")

      assert result ==
               Enum.join(
                 [
                   "<p>Lead:</p>",
                   ~s(<ul class="list-disc list-inside space-y-1 my-2">\n<li>a</li>\n<li>b</li>\n</ul>),
                   "<p>Trailing line.</p>",
                   ~s(<ol class="list-decimal list-inside space-y-1 my-2">\n<li>one</li>\n</ol>),
                   "<p>After.</p>"
                 ],
                 "\n"
               )
    end

    test "renders a list followed by a fenced code block" do
      result =
        Show.render_markdown(
          "1. Run this:\n\n```bash\n- not a list\n2. not a list\n**not bold** `x`\n```\n\nDone."
        )

      assert result =~ "<li>Run this:</li>\n</ol>"

      assert result =~
               ~s(<pre class="p-4 rounded-lg bg-base-200 overflow-x-auto"><code class="text-sm font-mono">- not a list\n2. not a list\n**not bold** `x`</code></pre>)

      assert result =~ "<p>Done.</p>"
      refute result =~ "<p><pre"
    end

    test "leaves an unclosed fence as plain text" do
      assert Show.render_markdown("```\nno closing fence") == "<p>```<br/>no closing fence</p>"
    end
  end

  describe "render_markdown/1 XSS prevention" do
    test "escapes script tags in plain text" do
      result = Show.render_markdown("<script>alert('xss')</script>")
      refute result =~ "<script>"
      assert result =~ "&lt;script&gt;"
    end

    test "escapes script tags inside bold" do
      result = Show.render_markdown("**<script>alert(1)</script>**")
      refute result =~ "<script>"
      assert result =~ "<strong>&lt;script&gt;"
    end

    test "escapes HTML inside inline code" do
      result = Show.render_markdown("`<img onerror=alert(1)>`")
      refute result =~ "<img"
      assert result =~ "&lt;img"
    end

    test "escapes HTML inside code blocks" do
      result = Show.render_markdown("```\n<script>alert(1)</script>\n```")
      refute result =~ "<script>alert"
      assert result =~ "&lt;script&gt;"
    end

    test "escapes HTML inside list items" do
      result = Show.render_markdown("- <img src=x onerror=alert(1)>")
      refute result =~ "<img"
      assert result =~ "&lt;img"
    end

    test "escapes HTML inside numbered list items" do
      result =
        Show.render_markdown("1. <script>alert(1)</script>\n2. <img src=x onerror=alert(1)>")

      refute result =~ "<script>"
      refute result =~ "<img"
      assert result =~ "<li>&lt;script&gt;alert(1)&lt;/script&gt;</li>"
      assert result =~ "&lt;img"
    end

    test "escapes event handler attributes" do
      result = Show.render_markdown("<div onmouseover=\"alert(1)\">hover</div>")
      refute result =~ "<div"
      assert result =~ "&lt;div"
    end

    test "blocks javascript: protocol in links" do
      result = Show.render_markdown("[click](javascript:alert(1))")
      refute result =~ "javascript:"
      refute result =~ "<a"
    end

    test "blocks data: protocol in links" do
      result = Show.render_markdown("[click](data:text/html,<script>alert(1)</script>)")
      refute result =~ ~s(href="data:)
      refute result =~ "<a"
    end

    test "blocks vbscript: protocol in links" do
      result = Show.render_markdown("[click](vbscript:msgbox(1))")
      refute result =~ "vbscript:"
      refute result =~ "<a"
    end

    test "blocks case-insensitive javascript: protocol" do
      result = Show.render_markdown("[click](JaVaScRiPt:alert(1))")
      refute result =~ "<a"
    end

    test "allows safe URL protocols" do
      result = Show.render_markdown("[link](https://example.com)")
      assert result =~ ~s(href="https://example.com")
    end

    test "escapes ampersands" do
      result = Show.render_markdown("AT&T")
      assert result =~ "&amp;T"
    end

    test "escapes quotes in text" do
      result = Show.render_markdown("He said \"hello\"")
      assert result =~ "&quot;hello&quot;"
    end
  end

  describe "type_icon/1" do
    test "returns correct icon for guide type" do
      assert Show.type_icon("guide") == "hero-book-open"
    end

    test "returns correct icon for tutorial type" do
      assert Show.type_icon("tutorial") == "hero-academic-cap"
    end

    test "returns default icon for unknown type" do
      assert Show.type_icon("unknown") == "hero-document"
    end
  end

  describe "format_tag/1" do
    test "formats hyphenated tag" do
      assert Show.format_tag("getting-started") == "Getting Started"
    end

    test "formats single word tag" do
      assert Show.format_tag("developer") == "Developer"
    end
  end

  describe "link-preview image (W2904)" do
    defp og_image(conn, path) do
      conn
      |> get(path)
      |> html_response(200)
      |> LazyHTML.from_document()
      |> LazyHTML.query(~s(head meta[property="og:image"]))
      |> LazyHTML.attribute("content")
    end

    test "a how-to page sets og:image to its own image", %{conn: conn} do
      [image] = og_image(conn, ~p"/resources/creating-your-first-board")

      assert image =~ "/images/og/how-to/creating-your-first-board"
      assert image =~ ~r/\.png(\?.*)?\z/
    end

    test "an unknown guide and the index keep the default image", %{conn: conn} do
      for path <- [~p"/resources/nonexistent-guide", ~p"/resources"] do
        [image] = og_image(conn, path)
        assert image =~ "/images/og/stride-og"
      end
    end
  end
end
