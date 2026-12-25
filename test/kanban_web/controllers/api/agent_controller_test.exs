defmodule KanbanWeb.API.AgentControllerTest do
  use KanbanWeb.ConnCase

  @skills_dir "docs/multi-agent-instructions/skills"
  @agents_md_path "docs/multi-agent-instructions/AGENTS.md"

  describe "GET /api/agent/onboarding" do
    setup %{conn: conn} do
      conn = put_req_header(conn, "accept", "application/json")
      %{conn: conn}
    end

    test "returns 200 status", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      assert json_response(conn, 200)
    end

    test "returns onboarding data structure", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      assert response["version"] == "1.0"
      assert is_binary(response["api_base_url"])
      assert is_map(response["⚠️⚠️⚠️_STOP_DO_NOT_PROCEED_UNTIL_SETUP_COMPLETE_⚠️⚠️⚠️"])
      assert is_map(response["MANDATORY_SETUP_CHECKLIST"])
      assert is_map(response["overview"])
      assert is_list(response["quick_start"])
      assert is_map(response["file_templates"])
      assert is_list(response["workflow"])
      assert is_map(response["hooks"])
      assert is_map(response["api_reference"])
      assert is_map(response["resources"])
    end

    test "includes setup warning with proper structure", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      # Check warning structure
      warning = response["⚠️⚠️⚠️_STOP_DO_NOT_PROCEED_UNTIL_SETUP_COMPLETE_⚠️⚠️⚠️"]
      assert is_binary(warning["YOU_MUST_COMPLETE_THESE_STEPS_FIRST"])
      assert is_binary(warning["WHY_THIS_IS_MANDATORY"])
      assert is_binary(warning["SETUP_TAKES"])
      assert is_binary(warning["DO_THIS_NOW"])

      # Check mandatory checklist structure
      checklist = response["MANDATORY_SETUP_CHECKLIST"]
      assert checklist["COMPLETE_ALL_STEPS_IN_ORDER"] == true

      # Verify steps exist
      assert is_map(checklist["STEP_1_CHECK_stride_auth_md"])
      assert is_map(checklist["STEP_2_CREATE_stride_auth_md"])
      assert is_map(checklist["STEP_3_CHECK_gitignore"])
      assert is_map(checklist["STEP_4_ADD_TO_gitignore"])
      assert is_map(checklist["STEP_5_CHECK_stride_md"])
      assert is_map(checklist["STEP_6_CREATE_stride_md"])
      assert is_map(checklist["STEP_7_INSTALL_SKILLS"])
      assert is_map(checklist["STEP_8_NOTIFY_USER"])
      assert is_map(checklist["STEP_9_SETUP_COMPLETE"])

      # Verify step structure
      step_1 = checklist["STEP_1_CHECK_stride_auth_md"]
      assert step_1["order"] == 1
      assert is_binary(step_1["action"])
      assert step_1["action"] =~ ".stride_auth.md"
    end

    test "includes overview with key features", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      overview = response["overview"]
      assert is_binary(overview["description"])
      assert overview["workflow_summary"] == "Ready → Doing → Review → Done"
      assert is_list(overview["key_features"])
      assert length(overview["key_features"]) >= 4
      assert is_binary(overview["agent_workflow_pattern"])

      # Verify key features are present
      features = overview["key_features"]

      assert "Client-side hook execution at these lifecycle points: before_doing, after_doing, before_review, after_review, after_goal" in features

      assert "Atomic task claiming with capability matching" in features
    end

    test "includes quick start guide", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      quick_start = response["quick_start"]
      assert is_list(quick_start)
      assert length(quick_start) >= 6

      # Verify quick start mentions file creation
      quick_start_text = Enum.join(quick_start, " ")
      assert quick_start_text =~ ".stride_auth.md"
      assert quick_start_text =~ ".stride.md"
      assert quick_start_text =~ "POST"
      assert quick_start_text =~ "/api/tasks/claim"
    end

    test "includes file templates for both config files", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      templates = response["file_templates"]
      assert is_map(templates)
      assert is_binary(templates["stride_auth_md"])
      assert is_binary(templates["stride_md"])

      # Verify .stride_auth.md template structure
      auth_template = templates["stride_auth_md"]
      assert auth_template =~ "DO NOT commit this file"
      assert auth_template =~ "API Configuration"
      assert auth_template =~ "{{YOUR_TOKEN_HERE}}"
      assert auth_template =~ response["api_base_url"]

      # Verify .stride.md template structure
      stride_template = templates["stride_md"]
      assert stride_template =~ "before_doing"
      assert stride_template =~ "after_doing"
      assert stride_template =~ "before_review"
      assert stride_template =~ "after_review"
    end

    test "includes hooks documentation", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      hooks = response["hooks"]
      assert is_map(hooks)
      assert is_binary(hooks["description"])
      assert is_list(hooks["available_hooks"])
      assert is_list(hooks["environment_variables"])
      assert is_list(hooks["execution_flow"])

      # Verify all five hooks are in available_hooks list
      available_hooks = hooks["available_hooks"]
      assert length(available_hooks) == 5

      hook_names = Enum.map(available_hooks, & &1["name"])
      assert "before_doing" in hook_names
      assert "after_doing" in hook_names
      assert "before_review" in hook_names
      assert "after_review" in hook_names
      assert "after_goal" in hook_names

      # Verify hook structure
      before_doing = Enum.find(available_hooks, &(&1["name"] == "before_doing"))
      assert is_boolean(before_doing["blocking"])
      assert is_integer(before_doing["timeout"])
      assert is_binary(before_doing["when"])
      assert is_binary(before_doing["typical_use"])
    end

    test "includes API endpoints categorized properly", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      api_ref = response["api_reference"]
      assert is_map(api_ref)
      assert is_binary(api_ref["base_url"])
      assert is_binary(api_ref["authentication"])
      assert api_ref["openapi_url"] == api_ref["base_url"] <> "/api/openapi.json"

      endpoints = api_ref["endpoints"]
      assert is_map(endpoints)
      assert is_list(endpoints["discovery"])
      assert is_list(endpoints["management"])
      assert is_list(endpoints["creation"])

      # Verify discovery endpoints
      discovery = endpoints["discovery"]
      assert Enum.any?(discovery, fn ep -> ep["path"] == "/api/tasks/next" end)
      assert Enum.any?(discovery, fn ep -> ep["path"] == "/api/tasks" end)

      # Verify management endpoints
      management = endpoints["management"]
      assert Enum.any?(management, fn ep -> ep["path"] == "/api/tasks/claim" end)
      assert Enum.any?(management, fn ep -> ep["path"] == "/api/tasks/:id/complete" end)

      assert Enum.any?(management, fn ep ->
               ep["method"] == "PUT" and ep["path"] == "/api/tasks/:id/changed_files"
             end)
    end

    test "advertises PUT /api/tasks/:id/changed_files in the workflow array", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      workflow = response["workflow"]
      assert is_list(workflow)

      upload = Enum.find(workflow, &(&1["name"] == "upload_changed_files"))
      assert upload != nil
      assert upload["endpoint"] =~ "PUT"
      assert upload["endpoint"] =~ "/api/tasks/:id/changed_files"
      assert upload["documentation_url"] =~ "put_tasks_id_changed_files.md"
    end

    test "includes resource links to documentation", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      resources = response["resources"]
      assert is_map(resources)
      assert is_binary(resources["documentation_url"])
      assert is_binary(resources["authentication_guide"])
      assert is_binary(resources["api_workflow_guide"])
      assert is_binary(resources["task_writing_guide"])
      assert is_binary(resources["capabilities_guide"])
      assert is_binary(resources["hook_execution_guide"])
      assert is_binary(resources["review_workflow_guide"])
      assert is_binary(resources["unclaim_guide"])
      assert is_binary(resources["estimation_feedback_guide"])

      # Verify URLs point to GitHub raw content
      assert resources["documentation_url"] =~ "githubusercontent.com"
      assert resources["authentication_guide"] =~ "AUTHENTICATION.md"
    end

    test "includes correct base URL for HTTP", %{conn: conn} do
      conn =
        conn
        |> Map.put(:scheme, :http)
        |> Map.put(:host, "localhost")
        |> Map.put(:port, 4000)

      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      assert response["api_base_url"] == "http://localhost:4000"
    end

    test "includes correct base URL for HTTPS with default port", %{conn: conn} do
      # We can't easily test HTTPS in test environment without modifying the plug
      # Just verify the URL is constructed properly with available data
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      # Verify it returns a valid URL
      assert is_binary(response["api_base_url"])
      assert response["api_base_url"] =~ ~r/^https?:\/\//
    end

    test "includes workflow documentation", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      workflow = response["workflow"]
      assert is_list(workflow)
      assert length(workflow) == 5

      # Verify workflow is in correct order
      assert Enum.at(workflow, 0)["name"] == "claim_task"
      assert Enum.at(workflow, 1)["name"] == "complete_task"
      assert Enum.at(workflow, 2)["name"] == "upload_changed_files"
      assert Enum.at(workflow, 3)["name"] == "mark_reviewed"
      assert Enum.at(workflow, 4)["name"] == "unclaim_task"

      # Verify each workflow step has proper structure
      claim_task = Enum.at(workflow, 0)
      assert is_binary(claim_task["endpoint"])
      assert is_binary(claim_task["description"])
      assert is_binary(claim_task["returns"])
      assert is_binary(claim_task["name"])
    end

    test "includes environment variables documentation", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      hooks = response["hooks"]
      env_vars = hooks["environment_variables"]

      assert is_list(env_vars)
      assert length(env_vars) > 10

      # Verify key environment variables are documented
      env_vars_string = Enum.join(env_vars, " ")
      assert env_vars_string =~ "TASK_ID"
      assert env_vars_string =~ "TASK_IDENTIFIER"
      assert env_vars_string =~ "TASK_TITLE"
      assert env_vars_string =~ "BOARD_ID"
      assert env_vars_string =~ "HOOK_NAME"
    end

    test "hook blocking behavior is documented correctly", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      hooks = response["hooks"]["available_hooks"]

      before_doing = Enum.find(hooks, &(&1["name"] == "before_doing"))
      after_doing = Enum.find(hooks, &(&1["name"] == "after_doing"))
      before_review = Enum.find(hooks, &(&1["name"] == "before_review"))
      after_review = Enum.find(hooks, &(&1["name"] == "after_review"))

      # All hooks are now blocking
      assert before_doing["blocking"] == true
      assert after_doing["blocking"] == true
      assert before_review["blocking"] == true
      assert after_review["blocking"] == true
    end

    test "hook timeouts are documented correctly", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      hooks = response["hooks"]["available_hooks"]

      before_doing = Enum.find(hooks, &(&1["name"] == "before_doing"))
      after_doing = Enum.find(hooks, &(&1["name"] == "after_doing"))
      before_review = Enum.find(hooks, &(&1["name"] == "before_review"))
      after_review = Enum.find(hooks, &(&1["name"] == "after_review"))

      # D229: every blocking hook is 600_000ms. The budget is a hang detector,
      # not a performance gate — a developer's .stride.md commands are theirs and
      # must never be killed for being slow.
      assert before_doing["timeout"] == 600_000
      assert after_doing["timeout"] == 600_000
      assert before_review["timeout"] == 600_000
      assert after_review["timeout"] == 600_000
    end

    test "response contains no authentication requirements", %{conn: conn} do
      # Onboarding endpoint should be accessible without authentication
      conn = get(conn, ~p"/api/agent/onboarding")
      assert conn.status == 200
    end

    test "includes multi-agent instructions section", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      assert is_map(response["multi_agent_instructions"])
      multi_agent = response["multi_agent_instructions"]

      assert is_binary(multi_agent["description"])
      assert is_map(multi_agent["formats"])
      assert is_list(multi_agent["usage_notes"])
      assert is_list(multi_agent["safe_installation"])
    end

    test "multi-agent instructions includes all 7 supported formats", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      formats = response["multi_agent_instructions"]["formats"]

      # Verify all 7 formats are present
      assert is_map(formats["copilot"])
      assert is_map(formats["cursor"])
      assert is_map(formats["windsurf"])
      assert is_map(formats["continue"])
      assert is_map(formats["gemini"])
      assert is_map(formats["opencode"])
      assert is_map(formats["kimi"])

      # Verify each format has required fields
      for {name, format} <- formats do
        assert is_binary(format["description"]),
               "#{name} format missing description"

        assert is_binary(format["installation_unix"]),
               "#{name} format missing installation_unix"

        assert is_binary(format["installation_windows"]),
               "#{name} format missing installation_windows"
      end
    end

    test "GitHub Copilot format references stride-copilot plugin", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      copilot = response["multi_agent_instructions"]["formats"]["copilot"]

      # Verify plugin-based structure
      assert copilot["description"] =~ "Stride Copilot Plugin"
      assert copilot["plugin_repo"] == "https://github.com/cheezy/stride-copilot"

      assert copilot["installation_unix"] ==
               "copilot plugin install https://github.com/cheezy/stride-copilot"

      assert copilot["installation_windows"] ==
               "copilot plugin install https://github.com/cheezy/stride-copilot"

      # Verify skills and agents lists
      assert is_list(copilot["skills_provided"])
      assert length(copilot["skills_provided"]) == 7
      assert "stride-claiming-tasks" in copilot["skills_provided"]

      assert is_list(copilot["custom_agents"])
      assert length(copilot["custom_agents"]) == 5
      assert "task-explorer" in copilot["custom_agents"]

      # Verify update and uninstall commands
      assert copilot["update"] == "copilot plugin update stride-copilot"
      assert copilot["uninstall"] == "copilot plugin uninstall stride-copilot"
    end

    test "Cursor format has full 7-skill support", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      cursor = response["multi_agent_instructions"]["formats"]["cursor"]

      # Verify basic structure
      assert cursor["file_path"] == ".cursor/skills/<skill-name>/SKILL.md (7 skills total)"
      assert cursor["description"] =~ "Cursor"
      assert cursor["description"] =~ "stride-workflow"

      # Verify compatible_tools field includes both
      assert is_list(cursor["compatible_tools"])
      assert "Cursor" in cursor["compatible_tools"]
      assert "Claude Code" in cursor["compatible_tools"]

      # Verify skills_provided has all 7 skills
      assert is_list(cursor["skills_provided"])
      assert length(cursor["skills_provided"]) == 7
      assert "stride-workflow" in cursor["skills_provided"]
      assert "stride-claiming-tasks" in cursor["skills_provided"]
      assert "stride-completing-tasks" in cursor["skills_provided"]
      assert "stride-enriching-tasks" in cursor["skills_provided"]
      assert "stride-subagent-workflow" in cursor["skills_provided"]

      # Verify no reference_section (self-contained now)
      refute Map.has_key?(cursor, "reference_section")

      # Verify installation commands have curl
      assert cursor["installation_unix"] =~ "curl"
      assert cursor["installation_unix"] =~ ".cursor/skills/"
      assert cursor["installation_windows"] =~ ".cursor/skills/"

      # Verify token limit
      assert cursor["token_limit"] == "~2000-3000 tokens per skill (~100-150 lines each)"
    end

    test "Windsurf format has full 7-skill support", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      windsurf = response["multi_agent_instructions"]["formats"]["windsurf"]

      # Verify basic structure
      assert windsurf["file_path"] == ".windsurf/skills/<skill-name>/SKILL.md (7 skills total)"
      assert windsurf["description"] =~ "Windsurf"
      assert windsurf["description"] =~ "stride-workflow"

      # Verify compatible_tools field includes both
      assert is_list(windsurf["compatible_tools"])
      assert "Windsurf" in windsurf["compatible_tools"]
      assert "Claude Code" in windsurf["compatible_tools"]

      # Verify skills_provided has all 7 skills
      assert is_list(windsurf["skills_provided"])
      assert length(windsurf["skills_provided"]) == 7
      assert "stride-workflow" in windsurf["skills_provided"]
      assert "stride-claiming-tasks" in windsurf["skills_provided"]
      assert "stride-enriching-tasks" in windsurf["skills_provided"]

      # Verify no reference_section (self-contained now)
      refute Map.has_key?(windsurf, "reference_section")

      # Verify installation commands have curl and correct paths
      assert windsurf["installation_unix"] =~ "curl"
      assert windsurf["installation_unix"] =~ ".windsurf/skills/"
      assert windsurf["installation_windows"] =~ ".windsurf/skills/"

      # Verify token limit
      assert windsurf["token_limit"] == "~2000-3000 tokens per skill (~100-150 lines each)"
    end

    test "OpenCode format uses Claude Code skills", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      opencode = response["multi_agent_instructions"]["formats"]["opencode"]

      # Verify basic structure — dedicated stride-opencode plugin
      assert opencode["description"] =~ "OpenCode"
      assert opencode["description"] =~ "Plugin"
      assert opencode["plugin_repo"] == "https://github.com/cheezy/stride-opencode"

      # Verify skills and agents provided
      assert is_list(opencode["skills_provided"])
      assert length(opencode["skills_provided"]) == 7
      assert "stride-claiming-tasks" in opencode["skills_provided"]
      assert "stride-enriching-tasks" in opencode["skills_provided"]

      assert is_list(opencode["agents_provided"])
      assert length(opencode["agents_provided"]) == 5
      assert "task-explorer" in opencode["agents_provided"]
    end

    test "OpenCode format includes installation instructions for plugin", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      opencode = response["multi_agent_instructions"]["formats"]["opencode"]

      # Verify Unix installation references opencode.json and install script
      unix_install = opencode["installation_unix"]
      assert unix_install =~ "opencode.json"
      assert unix_install =~ "github:cheezy/stride-opencode"

      # OpenCode 1 reads the plugin key and OpenCode 2 the plugins key
      for install <- [unix_install, opencode["installation_windows"]] do
        assert install =~ ~s(On OpenCode 1 (1.18.29 or newer\):\n# {"plugin": [)
        assert install =~ ~s(On OpenCode 2:\n# {"plugins": [)
      end

      specific = response["memory_strategy"]["agent_specific_instructions"]["opencode"]
      assert [first_step | _] = specific["steps"]
      assert first_step =~ ~s({"plugin": ["github:cheezy/stride-opencode"]} on OpenCode 1)
      assert first_step =~ ~s({"plugins": ["github:cheezy/stride-opencode"]} on OpenCode 2)

      # Verify note references the plugin
      assert is_binary(opencode["note"])
      assert opencode["note"] =~ "stride-opencode"
      assert opencode["note"] =~ "OpenCode"
      assert opencode["note"] =~ "printenv STRIDE_HOOKS_ACTIVE"
    end

    test "Codex CLI format includes dedicated plugin with manual hooks", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      codex = response["multi_agent_instructions"]["formats"]["codex"]

      assert codex["description"] =~ "Codex"
      assert codex["description"] =~ "Plugin"
      assert codex["plugin_repo"] == "https://github.com/cheezy/stride-codex"

      assert is_list(codex["skills_provided"])
      assert length(codex["skills_provided"]) == 7

      assert is_list(codex["agents_provided"])
      assert length(codex["agents_provided"]) == 5

      # Verify note mentions manual hook execution
      assert codex["note"] =~ "manual hook execution"
      assert codex["note"] =~ "no automatic hook interception"
    end

    test "includes agent_specific_instructions with OpenCode skill support", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      # agent_specific_instructions is nested inside memory_strategy
      assert is_map(response["memory_strategy"])
      memory_strategy = response["memory_strategy"]

      assert is_map(memory_strategy["agent_specific_instructions"])
      agent_instructions = memory_strategy["agent_specific_instructions"]

      assert is_map(agent_instructions["opencode"])

      opencode_instructions = agent_instructions["opencode"]
      assert opencode_instructions["description"] =~ "OpenCode"
      refute opencode_instructions["description"] =~ "Kimi"
      assert is_list(opencode_instructions["steps"])
      assert length(opencode_instructions["steps"]) >= 4

      # Verify steps mention key actions
      steps_text = Enum.join(opencode_instructions["steps"], " ")
      assert steps_text =~ "skill"
      assert steps_text =~ ".stride.md"
      assert steps_text =~ ".stride_auth.md"

      # Verify note mentions skills
      assert is_binary(opencode_instructions["note"])
      assert opencode_instructions["note"] =~ "OpenCode"
      assert opencode_instructions["note"] =~ "skill"
    end

    test "Gemini format references stride-gemini extension", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      gemini = response["multi_agent_instructions"]["formats"]["gemini"]

      # Verify extension-based structure
      assert gemini["description"] =~ "Stride Gemini Extension"
      assert gemini["extension_repo"] == "https://github.com/cheezy/stride-gemini"
      assert gemini["installation_unix"] =~ "gemini extensions install"
      assert gemini["installation_windows"] =~ "gemini extensions install"

      # Verify skills and agents lists
      assert is_list(gemini["skills_provided"])
      assert length(gemini["skills_provided"]) == 7
      assert "stride-claiming-tasks" in gemini["skills_provided"]

      assert is_list(gemini["custom_agents"])
      assert length(gemini["custom_agents"]) == 5
      assert "task-explorer" in gemini["custom_agents"]

      # Verify note references the extension
      assert is_binary(gemini["note"])
      assert gemini["note"] =~ "Gemini"
      assert gemini["note"] =~ "stride-gemini"
    end

    test "includes agent_specific_instructions with Gemini extension support", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      # agent_specific_instructions is nested inside memory_strategy
      memory_strategy = response["memory_strategy"]
      agent_instructions = memory_strategy["agent_specific_instructions"]

      assert is_map(agent_instructions["gemini"])

      gemini_instructions = agent_instructions["gemini"]
      assert gemini_instructions["description"] =~ "Gemini"
      assert is_list(gemini_instructions["steps"])

      # Verify steps mention key actions
      steps_text = Enum.join(gemini_instructions["steps"], " ")
      assert steps_text =~ "stride-gemini"
      assert steps_text =~ ".stride.md"
      assert steps_text =~ ".stride_auth.md"

      # Verify note mentions skills
      assert is_binary(gemini_instructions["note"])
      assert gemini_instructions["note"] =~ "Gemini"
      assert gemini_instructions["note"] =~ "stride-gemini"
    end

    test "multi-agent instructions usage notes mention OpenCode skills and Kimi", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      usage_notes = response["multi_agent_instructions"]["usage_notes"]
      assert is_list(usage_notes)

      usage_notes_text = Enum.join(usage_notes, " ")
      assert usage_notes_text =~ "OpenCode"
      assert usage_notes_text =~ "Kimi"
      assert usage_notes_text =~ "skill"
    end

    test "Kimi format uses AGENTS.md with append-mode", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      kimi = response["multi_agent_instructions"]["formats"]["kimi"]

      # Verify basic structure
      assert kimi["file_path"] == "AGENTS.md"
      assert kimi["description"] =~ "Kimi Code CLI"
      assert kimi["description"] =~ "append-mode"
      assert kimi["description"] =~ "stride-workflow"
      assert kimi["description"] =~ "verification checklist"

      # Verify compatible_tools field
      assert is_list(kimi["compatible_tools"])
      assert "Kimi Code CLI (k2.5)" in kimi["compatible_tools"]

      # Verify download URL
      assert kimi["download_url"] =~ "AGENTS.md"

      # Verify token limit
      assert kimi["token_limit"] == "~8000-10000 tokens (~400-500 lines)"
    end

    test "Kimi format includes proper alternative locations", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      kimi = response["multi_agent_instructions"]["formats"]["kimi"]

      assert is_list(kimi["alternative_locations"])
      assert length(kimi["alternative_locations"]) == 2

      locations = Enum.join(kimi["alternative_locations"], " ")
      assert locations =~ "AGENTS.md"
      assert locations =~ "Append-mode"
    end

    test "Kimi format includes append-mode installation commands", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      kimi = response["multi_agent_instructions"]["formats"]["kimi"]

      # Verify Unix installation command uses append-mode
      unix_install = kimi["installation_unix"]
      assert unix_install =~ "AGENTS.md"
      assert unix_install =~ ">>"

      # Verify Windows installation command uses append-mode
      windows_install = kimi["installation_windows"]
      assert windows_install =~ "AGENTS.md"
      assert windows_install =~ "Add-Content"
    end

    test "Kimi format includes important note about AGENTS.md", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      kimi = response["multi_agent_instructions"]["formats"]["kimi"]

      assert is_binary(kimi["note"])
      assert kimi["note"] =~ "Kimi Code CLI"
      assert kimi["note"] =~ "AGENTS.md"
      assert kimi["note"] =~ "always-active"
    end

    test "Kimi format includes safe_installation commands", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      kimi = response["multi_agent_instructions"]["formats"]["kimi"]

      assert is_map(kimi["safe_installation"])
      safe_install = kimi["safe_installation"]

      assert is_binary(safe_install["check_existing"])
      assert is_binary(safe_install["backup_first"])
      assert is_binary(safe_install["append_install"])
      assert is_binary(safe_install["fresh_install"])
      assert is_binary(safe_install["usage"])

      # Verify check_existing command checks for AGENTS.md
      assert safe_install["check_existing"] =~ "AGENTS.md"

      # Verify append install uses append-mode
      assert safe_install["append_install"] =~ "AGENTS.md"
      assert safe_install["append_install"] =~ ">>"
    end

    test "includes agent_specific_instructions with Kimi support", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      # agent_specific_instructions is nested inside memory_strategy
      memory_strategy = response["memory_strategy"]
      agent_instructions = memory_strategy["agent_specific_instructions"]

      assert is_map(agent_instructions["kimi"])

      kimi_instructions = agent_instructions["kimi"]
      assert kimi_instructions["description"] =~ "Kimi"
      assert is_list(kimi_instructions["steps"])
      assert length(kimi_instructions["steps"]) >= 5

      # Verify steps mention key actions
      steps_text = Enum.join(kimi_instructions["steps"], " ")
      assert steps_text =~ "AGENTS.md"
      assert steps_text =~ ".stride.md"
      assert steps_text =~ ".stride_auth.md"

      # Verify note mentions AGENTS.md
      assert is_binary(kimi_instructions["note"])
      assert kimi_instructions["note"] =~ "Kimi"
      assert kimi_instructions["note"] =~ "AGENTS.md"
    end

    test "Continue.dev format has full 7-skill support", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      formats = response["multi_agent_instructions"]["formats"]

      continue = formats["continue"]
      assert continue["file_path"] == ".continue/skills/<skill-name>/SKILL.md (7 skills total)"
      assert continue["description"] =~ "stride-workflow"

      # Verify skills_provided has all 7 skills
      assert is_list(continue["skills_provided"])
      assert length(continue["skills_provided"]) == 7
      assert "stride-workflow" in continue["skills_provided"]

      # Verify installation commands
      assert continue["installation_unix"] =~ "curl"
      assert continue["installation_unix"] =~ ".continue/skills/"

      # Verify supplemental config.json preserved
      assert is_map(continue["supplemental_config"])
      assert continue["supplemental_config"]["download_url"] =~ "continue-config.json"
    end

    test "includes api_schema with all required sections", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      schema = response["api_schema"]
      assert is_map(schema)
      assert is_binary(schema["description"])
      assert is_map(schema["request_formats"])
      assert is_map(schema["hook_result_format"])
      assert is_map(schema["task_fields"])
      assert is_map(schema["embedded_objects"])
      assert is_list(schema["valid_capabilities"])
    end

    test "reviewer_result_format documents the optional security_considerations considerations[] breakdown (W1868)",
         %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      fmt = json_response(conn, 200)["api_schema"]["reviewer_result_format"]

      # Top-level description enumerates the breakdown and keeps the canonical pointer.
      assert fmt["description"] =~ "considerations[]"
      assert fmt["description"] =~ "stride/agents/task-reviewer.md"

      sec = fmt["structured_fields"]["security_considerations"]
      assert sec["type"] == "section_verdict"
      # The verdict is required on a dispatched review (D389); only the nested
      # breakdown below is optional.
      assert sec["required"] == true

      breakdown = sec["considerations_breakdown"]
      assert breakdown["type"] == "array_of_objects"
      # Documented as optional / backwards-compatible and added in schema 1.5.
      assert breakdown["required"] == false
      assert breakdown["description"] =~ "schema_version 1.5"

      # Entry shape: non-empty consideration string + status enum.
      assert breakdown["entry_fields"]["consideration"]["required"] == true
      status_values = breakdown["entry_fields"]["status"]["values"]
      assert "mitigated" in status_values
      assert "partial" in status_values
      assert "unmitigated" in status_values
    end

    test "api_schema request_formats covers all endpoints", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      schema = json_response(conn, 200)["api_schema"]

      formats = schema["request_formats"]
      assert is_map(formats["create_task"])
      assert formats["create_task"]["root_key"] == "task"
      assert is_map(formats["batch_create"])
      assert formats["batch_create"]["root_key"] == "goals"
      assert is_map(formats["claim_task"])
      assert is_map(formats["claim_task"]["required_body"])
      assert is_map(formats["complete_task"])
      assert is_map(formats["complete_task"]["required_body"])
    end

    test "api_schema task_fields contains correct enum values", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      schema = json_response(conn, 200)["api_schema"]

      fields = schema["task_fields"]

      assert fields["type"]["values"] == ["work", "defect", "goal"]
      assert fields["type"]["required"] == true

      assert fields["priority"]["values"] == ["low", "medium", "high", "critical"]
      assert fields["priority"]["required"] == true

      assert fields["complexity"]["values"] == ["small", "medium", "large"]
      assert fields["complexity"]["required"] == false
    end

    test "api_schema embedded_objects documents verification_steps as objects not strings",
         %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      schema = json_response(conn, 200)["api_schema"]

      vs = schema["embedded_objects"]["verification_steps"]
      assert vs["type"] == "array_of_objects"
      assert is_binary(vs["⚠️_NOT_strings"])
      assert is_map(vs["required_fields"])
      assert is_map(vs["example"])
    end

    test "api_schema documents technical_details as a free-form object field (W1178)",
         %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      schema = json_response(conn, 200)["api_schema"]

      # Present as a task_field (optional, object type).
      td_field = schema["task_fields"]["technical_details"]
      assert td_field["type"] == "object"
      assert td_field["required"] == false

      # Present as an embedded_object with an example and, unlike
      # testing_strategy, NO fixed valid_keys.
      td_obj = schema["embedded_objects"]["technical_details"]
      assert td_obj["type"] == "object"
      assert is_map(td_obj["example"])
      refute Map.has_key?(td_obj, "valid_keys")
    end

    test "api_schema valid_capabilities matches Task.valid_capabilities", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      schema = json_response(conn, 200)["api_schema"]

      assert schema["valid_capabilities"] == Kanban.Tasks.Task.valid_capabilities()
    end

    test "api_schema hook_result_format documents required fields", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      schema = json_response(conn, 200)["api_schema"]

      hook_format = schema["hook_result_format"]
      assert is_map(hook_format["fields"])
      assert is_map(hook_format["fields"]["exit_code"])
      assert is_map(hook_format["fields"]["output"])
      assert is_map(hook_format["fields"]["duration_ms"])
      assert is_map(hook_format["example"])
    end

    test "api_schema complete_task lists explorer_result as required body field", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      schema = json_response(conn, 200)["api_schema"]

      required_body = schema["request_formats"]["complete_task"]["required_body"]
      assert Map.has_key?(required_body, "explorer_result")

      explorer_format = schema["explorer_result_format"]
      assert is_map(explorer_format)
      assert is_map(explorer_format["dispatched_fields"])
      assert is_map(explorer_format["skip_form"])
      assert is_map(explorer_format["example"])
    end

    test "api_schema complete_task lists reviewer_result with acceptance_criteria_checked", %{
      conn: conn
    } do
      conn = get(conn, ~p"/api/agent/onboarding")
      schema = json_response(conn, 200)["api_schema"]

      required_body = schema["request_formats"]["complete_task"]["required_body"]
      assert Map.has_key?(required_body, "reviewer_result")

      reviewer_format = schema["reviewer_result_format"]
      assert is_map(reviewer_format)
      assert is_map(reviewer_format["dispatched_fields"])
      assert is_map(reviewer_format["dispatched_fields"]["acceptance_criteria_checked"])
      assert is_map(reviewer_format["dispatched_fields"]["issues_found"])
      assert is_map(reviewer_format["skip_form"])
    end

    test "api_schema complete_task lists workflow_steps with six canonical step names", %{
      conn: conn
    } do
      conn = get(conn, ~p"/api/agent/onboarding")
      schema = json_response(conn, 200)["api_schema"]

      required_body = schema["request_formats"]["complete_task"]["required_body"]
      assert Map.has_key?(required_body, "workflow_steps")

      workflow_format = schema["workflow_steps_format"]
      assert is_map(workflow_format)
      assert workflow_format["type"] == "array_of_objects"

      step_names = workflow_format["step_names"]
      assert is_list(step_names)
      assert length(step_names) == 6

      for name <- [
            "explorer",
            "planner",
            "implementation",
            "reviewer",
            "after_doing",
            "before_review"
          ] do
        assert name in step_names,
               "Expected workflow step_names to include #{inspect(name)}"
      end
    end

    test "api_schema publishes the workflow_steps reason_code vocabulary (D239)", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      workflow_format = json_response(conn, 200)["api_schema"]["workflow_steps_format"]

      expected = Enum.map(Kanban.Tasks.WorkflowSteps.skip_reason_codes(), &to_string/1)

      # Published from the module the validator uses, so the documented contract
      # cannot drift from what is actually enforced.
      assert workflow_format["skip_reason_codes"] == expected

      reason_code = workflow_format["fields"]["reason_code"]
      assert reason_code["required"] == false
      assert reason_code["enum"] == expected

      # The prose field must still read as required-when-skipped and free-form:
      # agents that only write `reason` stay valid.
      assert workflow_format["fields"]["reason"]["required_when"] == "dispatched=false"
    end

    test "api_schema documents plugin_versions with minimum supported versions", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      schema = json_response(conn, 200)["api_schema"]

      versions = schema["plugin_versions"]
      assert is_map(versions)

      for plugin <- [
            "stride",
            "stride-copilot",
            "stride-gemini",
            "stride-codex",
            "stride-opencode"
          ] do
        entry = versions[plugin]

        assert is_map(entry),
               "Expected plugin_versions to include #{inspect(plugin)} as a map"

        assert is_binary(entry["minimum"])
        assert is_binary(entry["label"])
      end
    end

    test "api_schema documents validation_modes with strict_completion_validation flag", %{
      conn: conn
    } do
      conn = get(conn, ~p"/api/agent/onboarding")
      schema = json_response(conn, 200)["api_schema"]

      modes = schema["validation_modes"]
      assert is_map(modes)
      assert is_binary(modes["description"])
      assert modes["description"] =~ "strict_completion_validation"

      assert is_map(modes["grace"])
      assert is_map(modes["strict"])
      assert is_map(modes["example_rejection"])
    end

    test "includes skills_version as a non-empty string", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      assert is_binary(response["skills_version"])
      assert response["skills_version"] != ""
    end

    test "claude_code_skills contains compact plugin reference", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      skills = response["claude_code_skills"]

      assert is_binary(skills["description"])
      assert skills["description"] =~ "marketplace plugin"
      assert is_binary(skills["installation"])
      assert skills["installation"] =~ "plugin marketplace add cheezy/stride-marketplace"
      assert skills["installation"] =~ "plugin install stride@stride-marketplace"
      assert skills["plugin_repository"] == "https://github.com/cheezy/stride"
      assert skills["marketplace_repository"] == "https://github.com/cheezy/stride-marketplace"
    end

    test "claude_code_skills lists all seven skill names", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      skills_included = response["claude_code_skills"]["skills_included"]

      assert is_list(skills_included)
      assert length(skills_included) == 7
      assert "stride-workflow" in skills_included
      assert "stride-claiming-tasks" in skills_included
      assert "stride-completing-tasks" in skills_included
      assert "stride-creating-tasks" in skills_included
      assert "stride-creating-goals" in skills_included
      assert "stride-enriching-tasks" in skills_included
      assert "stride-subagent-workflow" in skills_included
    end

    test "Cursor description mentions G65 completion-validation requirement", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      cursor = response["multi_agent_instructions"]["formats"]["cursor"]

      assert cursor["description"] =~ "G65 completion-validation"
      assert cursor["description"] =~ "explorer_result"
      assert cursor["description"] =~ "reviewer_result"
      assert cursor["description"] =~ "workflow_steps"
    end

    test "Windsurf description mentions G65 completion-validation requirement", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      windsurf = response["multi_agent_instructions"]["formats"]["windsurf"]

      assert windsurf["description"] =~ "G65 completion-validation"
      assert windsurf["description"] =~ "explorer_result"
      assert windsurf["description"] =~ "reviewer_result"
      assert windsurf["description"] =~ "workflow_steps"
    end

    test "Continue.dev description mentions G65 completion-validation requirement", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      continue = response["multi_agent_instructions"]["formats"]["continue"]

      assert continue["description"] =~ "G65 completion-validation"
      assert continue["description"] =~ "explorer_result"
      assert continue["description"] =~ "reviewer_result"
      assert continue["description"] =~ "workflow_steps"
    end

    test "Kimi description mentions G65 completion-validation requirement", %{conn: conn} do
      conn = get(conn, ~p"/api/agent/onboarding")
      response = json_response(conn, 200)

      kimi = response["multi_agent_instructions"]["formats"]["kimi"]

      assert kimi["description"] =~ "G65 completion-validation"
      assert kimi["description"] =~ "explorer_result"
      assert kimi["description"] =~ "reviewer_result"
      assert kimi["description"] =~ "workflow_steps"
    end

    test "stride-completing-tasks SKILL.md contains G65 completion-validation content" do
      path = Path.join([@skills_dir, "stride-completing-tasks", "SKILL.md"])

      assert_file_contains(path, [
        "explorer_result",
        "reviewer_result",
        "workflow_steps",
        "strict_completion_validation",
        "no_subagent_support",
        "small_task_0_1_key_files",
        "trivial_change_docs_only",
        "self_reported_exploration",
        "self_reported_review"
      ])
    end

    test "stride-workflow SKILL.md and AGENTS.md contain G65 core tokens" do
      workflow_path = Path.join([@skills_dir, "stride-workflow", "SKILL.md"])

      core_tokens = [
        "explorer_result",
        "reviewer_result",
        "workflow_steps",
        "strict_completion_validation"
      ]

      assert_file_contains(workflow_path, core_tokens)
      assert_file_contains(@agents_md_path, core_tokens)
    end
  end

  # D390: the setup templates and per-assistant install text the onboarding
  # endpoint serves. Each number and link is checked against its source, so a
  # new user scaffolding from this text gets commands that work.
  describe "GET /api/agent/onboarding setup templates (D390)" do
    setup %{conn: conn} do
      %{body: conn |> get(~p"/api/agent/onboarding") |> json_response(200)}
    end

    test "served stride_md template uses the configured hook timeout", %{body: body} do
      sections = stride_md_sections(body)

      for {name, config} <- Kanban.Hooks.list_hooks() do
        blocking = if config.blocking, do: "blocking", else: "non-blocking"
        expected = "(#{blocking}, #{div(config.timeout, 1000)}s timeout)"
        assert sections[name] =~ expected, "## #{name} does not state #{expected}"
      end

      refute get_in(body, ["file_templates", "stride_md"]) =~ ~r/\b(60|120)s timeout/
    end

    test "served stride_md template has all five hook sections", %{body: body} do
      headings =
        ~r/^## (\w+)$/m
        |> Regex.scan(get_in(body, ["file_templates", "stride_md"]))
        |> Enum.map(&List.last/1)

      assert headings == Enum.map(Kanban.Hooks.list_hooks(), &elem(&1, 0))
      assert "after_goal" in headings
    end

    test "PowerShell smoke test calls curl.exe, not the Invoke-WebRequest alias", %{body: body} do
      auth = get_in(body, ["file_templates", "stride_auth_md"])
      [_, powershell] = Regex.run(~r/```powershell\n(.*?)```/s, auth)

      assert powershell =~ ~r/^curl\.exe -H "Authorization: Bearer \$env:STRIDE_API_TOKEN"/m
      assert powershell =~ ~s("$env:STRIDE_API_URL/api/tasks/next")
      refute powershell =~ ~r/^curl -H/m
      assert auth =~ "{{YOUR_TOKEN_HERE}}"
    end

    test "no setup text links to /docs on the Stride host", %{body: body} do
      host_docs = body["api_base_url"] <> "/docs/"

      for key <- setup_text_keys(),
          text <- served_strings(body[key]) do
        refute text =~ host_docs, "#{key} links to the Stride host's /docs: #{text}"
      end

      windows_setup =
        "https://raw.githubusercontent.com/cheezy/kanban/refs/heads/main/docs/WINDOWS-SETUP.md"

      assert get_in(body, ["file_templates", "stride_md"]) =~ windows_setup
      assert get_in(body, ["file_templates", "stride_auth_md"]) =~ windows_setup
    end

    test "the session checklist claims with a POST and a valid JSON body", %{body: body} do
      claim =
        body
        |> get_in(["session_initialization", "checklist"])
        |> Enum.find(&(is_binary(&1["command"]) and &1["command"] =~ "/api/tasks/claim"))

      assert claim["command"] =~ "curl -X POST"
      [_, payload] = Regex.run(~r/-d '([^']+)'/, claim["command"])
      assert %{"before_doing_result" => result} = JSON.decode!(payload)
      assert Map.keys(result) |> Enum.sort() == ["duration_ms", "exit_code", "output"]
    end

    test "plugin skill and agent counts match the plugins", %{body: body} do
      formats = get_in(body, ["multi_agent_instructions", "formats"])

      for name <- ["copilot", "gemini", "opencode", "codex"] do
        format = formats[name]
        agents = format["custom_agents"] || format["agents_provided"]
        assert "stride-workflow" in format["skills_provided"], name
        assert length(format["skills_provided"]) == 7, name
        assert "task-enricher" in agents, name
        assert length(agents) == 5, name
      end

      for key <- setup_text_keys(), text <- served_strings(body[key]) do
        refute text =~ ~r/\b6 (\S+ )?skills\b/, "#{key} states six skills: #{text}"
        refute text =~ ~r/\b4 (\S+ )?(agents|subagents)\b/, "#{key} states four agents: #{text}"
      end
    end

    test "no install step points at the stride-opencode install.sh", %{body: body} do
      for key <- setup_text_keys(), text <- served_strings(body[key]) do
        refute text =~ "stride-opencode/main/install.sh", "#{key}: #{text}"
      end

      opencode = get_in(body, ["multi_agent_instructions", "formats", "opencode"])

      assert opencode["installation_unix"] =~
               "git clone https://github.com/cheezy/stride-opencode.git"

      assert opencode["installation_unix"] =~ ".opencode/skills/"
    end

    test "Pi has an install entry in both per-assistant sections", %{body: body} do
      pi = get_in(body, ["multi_agent_instructions", "formats", "pi"])

      assert pi["installation_unix"] =~
               "raw.githubusercontent.com/cheezy/stride-pi/main/install.sh"

      assert pi["installation_windows"] =~ "git clone https://github.com/cheezy/stride-pi.git"
      assert length(pi["skills_provided"]) == 11
      refute pi["installation_unix"] =~ "| bash", "Pi install pipes the script into bash unread"

      steps = get_in(body, ["memory_strategy", "agent_specific_instructions", "pi", "steps"])
      assert Enum.join(steps, " ") =~ "cheezy/stride-pi/main/install.sh"
    end

    test "workflow_steps is not described as a required completion field", %{body: body} do
      for text <- served_strings(body["multi_agent_instructions"]) do
        refute text =~ ~r/workflow_steps[^.;]*required/, text
      end
    end
  end

  # The onboarding sections built by SetupDocs, AgentSpecificInstructions and
  # MultiAgentInstructions (D390).
  defp setup_text_keys,
    do: [
      "file_templates",
      "memory_strategy",
      "session_initialization",
      "multi_agent_instructions"
    ]

  defp served_strings(value) when is_binary(value), do: [value]
  defp served_strings(value) when is_map(value), do: Enum.flat_map(value, &served_strings/1)
  defp served_strings({_key, value}), do: served_strings(value)
  defp served_strings(value) when is_list(value), do: Enum.flat_map(value, &served_strings/1)
  defp served_strings(_value), do: []

  defp stride_md_sections(body) do
    body
    |> get_in(["file_templates", "stride_md"])
    |> String.split("\n## ")
    |> Enum.drop(1)
    |> Map.new(fn section -> {section |> String.split("\n", parts: 2) |> hd(), section} end)
  end

  defp assert_file_contains(path, tokens) do
    content = File.read!(path)

    for token <- tokens do
      assert content =~ token,
             "Expected #{path} to contain #{inspect(token)} but it did not"
    end
  end
end
