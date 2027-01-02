defmodule Kanban.Mobile.StringsTest do
  @moduledoc """
  The native apps' strings: the `mobile` gettext domain and the per-locale
  copies generated from it (W2777).
  """
  use ExUnit.Case, async: true

  alias Expo.Message.Plural
  alias Expo.Message.Singular
  alias Expo.PO
  alias Kanban.Mobile.Strings

  @root Path.expand("../../..", __DIR__)
  @gettext Path.join(@root, "priv/gettext")
  @refresh_hint "is stale. Refresh it with: MIX_ENV=test mix mobile.strings"

  # The strings with no web page that says the same thing. The Sign in button
  # shares the web's "Sign in" msgid, but the web's Spanish and French nav link
  # is in title case and the app's button in sentence case, as iOS buttons are.
  # The shared views' readings and kinds (W2789), the Now tab (W2790) and the
  # Now screen (W2793) and its card actions (W2794) are the app's own words, as
  # is Face ID's reason in the app's Info.plist (W2798), approving a review
  # (W2799) and requesting changes (W2800). So are the read-only task's title,
  # loading line, empty lines, older-comments button and gone and archived
  # notices (W2802); its five headings and "No comments yet" read as the web's.
  # The New task sheet's Cancel, Save, Board, Type, Work, Defect and Title read as
  # the web's; the rest of its strings are the app's own (W2805).
  # Every Agents string is the app's own (W2806): the web's "Goals" and
  # "Targets" are page titles, and the app's switch reads as its own words.
  # The signal light's words (W3458) are the web's from its "signal light" and
  # "agent status" contexts, which this comparison does not read: its plain
  # "Active" and "Failed" mean something else in some languages.
  # Every Targets string is the app's own too (W2807): the web's "Due. %{date}"
  # and "Est. %{date}" are separate labels, and the app reads both on one line.
  # The Target screen's title, goals heading, empty line and Done pill read as
  # the web's; the rest of its strings are the app's own (W2808), its not-found
  # line too (W2976). The Archived pill is the app's own too (W2968):
  # Portuguese names a target "alvo", so it reads "Arquivado" where the web's
  # "Arquivada" agrees with "tarefa".
  # Every Boards string is the app's own (W2803, W2804): the web's plain "Ready" reads
  # as "Backlog" does in Chinese, so the columns take the board's own column
  # names instead (msgctxt "demo column").
  # The notifications prompt's samples, "Every event", "Quiet hours" and "Not now"
  # read as the web's; its other strings are the app's own (W2811), as are
  # the notifications' actions, whose "Open" is the verb where the web's is the
  # Open status (W2812). Settings' headings, switches, links and notices are the
  # app's own too; its "Notify me", "Custom", quiet hours' rows, the web's event
  # names, "Sign out" and "Cancel" read as the web's (W2814). The iPad review
  # workspace's empty detail and its note under Approve are the app's own (W2817),
  # as are the review shortcuts' names in the ⌘ menu and the footer (W2818).
  # The line on what quiet hours hold is the app's own (W2970), as are the
  # notices for a note sent from a review's notification (W3455).
  # The Android app's Update required button names Google Play (W2828).
  # The Android app's Sign in screen names a fingerprint, a face and the
  # screen lock (W2829).
  # The Android shell's back arrow and its label, Back to Now (W2833), and
  # Back to the review over a review's file (W2840), and Back to Boards over a
  # task opened from a board (W2845), and Back to targets over a target
  # (W2851), and Back to the target over a goal opened from one (W2852).
  # The tablet review queue's short section names, its "All 4" pill and its
  # reading, its note on a large change and the reading of a long wait (W2838).
  # The Android Agents screen's goal count and the notice for its Goals
  # side, which opens in a later version (W2849).
  # The Android Settings' link to the app's notification settings and its note
  # on the language and theme (W2857), and the heading over its privacy policy
  # and account deletion links, which Google Play asks for.
  @app_only ~w(
    shell_back shell_back_to_now shell_back_to_review shell_back_to_boards
    shell_back_to_targets shell_back_to_target
    verdict_section_short_acceptance_criteria verdict_section_short_testing_strategy
    verdict_section_short_patterns verdict_section_short_pitfalls
    verdict_section_short_security_considerations verdict_section_pill_testing_strategy
    review_queue_all_passed
    review_queue_all_passed_reading review_queue_approve_here decision_age_long
    notify_action_open notify_action_open_review
    sign_in_action sign_in_create_account sign_in_failed sign_in_locked_action
    sign_in_locked_message sign_in_locked_title sign_in_network_error sign_in_note
    sign_in_passcode_required sign_in_point_ready sign_in_point_review_face_id
    sign_in_point_review_passcode sign_in_point_review_touch_id sign_in_point_unblock
    sign_in_point_review_biometric sign_in_point_review_device_credential
    sign_in_screen_lock_required sign_in_biometric_required
    sign_in_tagline sign_in_working info_plist_face_id_usage
    update_required_action update_required_action_play update_required_message
    update_required_title
    decision_kind_claim_expired decision_kind_hook_failed decision_kind_ready_empty
    decision_kind_released diff_line_added diff_line_removed diff_line_unchanged
    goal_hook_failed offline_banner progress_no_tasks verdict_failed verdict_not_assessed
    verdict_passed tab_now
    now_filter_all now_filter_reviews now_filter_problems now_filter_ready now_sorted
    now_empty now_loading now_offline_nothing now_needs_connection now_open_review
    now_move_to_backlog now_open_on_web now_view_attempt now_reply now_claim_expired
    now_hook_failed now_hook_failed_exit now_released_reason now_ready_empty_board now_ready_empty_body
    now_header_summary
    now_moved_to_backlog now_reply_sent now_task_moved now_not_allowed now_action_failed
    now_backlog_unavailable
    now_reply_field now_reply_send now_reply_too_long now_attempt_title
    now_attempt_exit_code now_attempt_duration now_attempt_not_reported now_attempt_loading
    now_attempt_unavailable now_attempt_no_output
    review_queue_loading review_queue_empty review_queue_large review_queue_too_large_phone
    review_loading review_summary review_verdicts review_checks review_project_checks
    review_all_passed review_security review_no_findings review_exploratory
    review_see_notes_on_web review_flagged_first review_flagged review_request_changes
    review_approve review_approve_elsewhere review_large_hint review_unavailable
    review_large_size review_large_lines review_approve_elsewhere_hint
    review_already_decided review_decided_approved review_decided_changes
    review_decided_other review_decided_someone review_resubmitted review_resubmitted_hint
    review_reload review_holds_up review_parts review_criteria_count review_tile_label
    review_approve_reason review_approved review_approved_can_start review_next
    review_approve_expired review_approve_refused
    review_approve_prompt_description review_approve_prompt_done
    review_approve_rate_limited review_approve_locked_out
    review_changes_field review_changes_dictate review_changes_add_finding review_changes_sent
    review_changes_sent_no_agent review_changes_footnote review_changes_footnote_no_agent
    review_changes_too_long review_changes_refused
    review_verdict_passed review_verdict_failed review_verdict_not_assessed
    review_file_in review_lines_added review_lines_removed
    diff_position diff_region diff_back_to_verdicts diff_next_file diff_previous_file
    diff_footer diff_capped diff_empty diff_file_gone diff_loading
    diff_language_elixir diff_language_heex diff_language_erlang diff_language_plain
    diff_note_testing diff_note_patterns diff_note_pitfalls diff_note_security
    diff_note_reviewer diff_note
    task_title task_loading task_no_description task_no_criteria task_no_key_files
    task_no_security task_older_comments task_gone task_archived task_comment_posted
    task_open_on_web_hint
    boards_loading boards_empty boards_choose boards_group_personal boards_group_shared
    boards_read_only boards_board_gone boards_status boards_ready_empty boards_column_backlog
    boards_column_ready boards_column_doing boards_column_review boards_column_done
    boards_column_loading boards_column_empty boards_done_read_only boards_show_more
    boards_goal_card boards_no_security boards_promote_heading boards_promote_select boards_promote_review
    boards_promote_review_detail boards_promote_clear boards_promote_offline
    boards_promote_moved_and_already boards_promote_conflict boards_promote_forbidden
    boards_promote_full boards_promote_no_ready boards_promote_gone boards_promote_failed
    boards_promote_goal_hint boards_promote_with_goal boards_promote_goal_too_large
    capture_about capture_dictate capture_loading capture_no_boards capture_needs_connection
    capture_saved capture_forbidden capture_board_gone capture_no_backlog capture_backlog_full
    capture_plan_required capture_failed
    agents_live agents_side_targets agents_side_goals agents_working_now
    agents_loading agents_detail_empty agents_empty agent_chip_doing
    agent_chip_review agent_chip_idle agent_on_task agent_waiting_review agent_last_active
    agent_no_activity agents_goals_open
    agents_not_seen_expanded agents_not_seen_collapsed
    agent_signal_active agent_signal_quiet agent_signal_silent agent_signal_failed
    agent_signal_waiting agent_no_live_reporting
    agent_step_time agent_running agent_open_task
    agent_spoken_row agent_spoken_row_idle agent_spoken_task agent_spoken_step
    targets_due targets_due_estimate targets_footer targets_status_unknown
    targets_loading targets_empty targets_archived
    target_loading target_risk_heading target_work_done target_estimated_finish
    target_footer target_show_goals target_not_found
    goal_loading goal_gone goal_part_of goal_task_in_column
    goals_filter_label goals_no_target goals_loading goals_empty
    notify_sample_now notify_samples_label notify_title notify_promise notify_decisions
    notify_decisions_detail notify_every_detail notify_quiet_hours_detail notify_turn_on
    notify_save_failed notify_quiet_hours_held notify_channel_other
    notify_reply_title notify_reply_offline notify_reply_failed notify_reply_locked
    notify_reply_resubmitted notify_reply_empty notify_reply_too_long notify_reply_signed_out
    settings_decisions settings_updates settings_custom_detail settings_time_zone_search
    settings_time_zone_none settings_event_task_unclaimed settings_event_claim_expired
    settings_event_after_goal_failed settings_event_task_reviewed settings_event_mentioned
    settings_event_review_requested_detail settings_event_task_unclaimed_detail
    settings_event_claim_expired_detail settings_event_after_goal_failed_detail
    settings_event_task_reviewed_detail settings_event_goal_completed_detail
    settings_event_agent_waiting settings_event_agent_waiting_detail
    settings_event_agent_hook_failed settings_event_agent_hook_failed_detail
    settings_event_agent_silent settings_event_agent_silent_detail
    settings_event_target_status_changed_detail settings_event_mentioned_detail
    settings_android_sounds settings_follows_android settings_account
    settings_system_sounds settings_this_device settings_signed_in settings_signed_in_admin
    settings_manage_devices settings_sign_out settings_sign_out_title settings_sign_out_message
    settings_signing_out settings_follows_ios settings_not_saved settings_quiet_same_time
    settings_zone_unknown settings_plan_required settings_loading settings_load_failed settings_retry
    settings_offline_nothing settings_needs_connection
    widget_waiting_title widget_waiting_label widget_counts widget_row widget_signed_out
    widget_open_app widget_updated widget_gallery_description
    review_workspace_pick review_approve_biometric review_approve_biometric_android
    review_shortcut_next review_shortcut_previous review_shortcut_next_previous
    review_footer_next_previous review_footer_next_file review_footer_approve
    review_footer_request_changes
  )

  @plural_forms %{
    "de" => "nplurals=2; plural=(n != 1);",
    "en" => "nplurals=2; plural=(n != 1);",
    "es" => "nplurals=2; plural=(n != 1);",
    "fr" => "nplurals=2; plural=(n>1);",
    "ja" => "nplurals=1; plural=0;",
    "pt" => "nplurals=2; plural=(n != 1);",
    "zh" => "nplurals=1; plural=0;"
  }

  # Synthetic domains: a mobile.pot and one mobile.po per locale, written into
  # the test's tmp dir.
  defp header(nil), do: ~s(msgid ""\nmsgstr ""\n\n)
  defp header(plural_forms), do: ~s(msgid ""\nmsgstr ""\n"Plural-Forms: #{plural_forms}\\n"\n\n)

  defp entry(key, msgid, msgstr \\ ""),
    do: ~s(msgctxt "#{key}"\nmsgid "#{msgid}"\nmsgstr "#{msgstr}"\n\n)

  defp plural(key, msgid, msgid_plural, forms) do
    lines =
      forms |> Enum.with_index() |> Enum.map(fn {form, i} -> ~s(msgstr[#{i}] "#{form}"\n) end)

    ~s(msgctxt "#{key}"\nmsgid "#{msgid}"\nmsgid_plural "#{msgid_plural}"\n) <>
      Enum.join(lines) <> "\n"
  end

  defp write_pot!(dir, body),
    do: dir |> Path.join("mobile.pot") |> File.write!(header(nil) <> body)

  defp write_po!(dir, locale, body, plural_forms \\ :default) do
    plural_forms = if plural_forms == :default, do: @plural_forms[locale], else: plural_forms
    folder = Path.join([dir, locale, "LC_MESSAGES"])
    File.mkdir_p!(folder)
    folder |> Path.join("mobile.po") |> File.write!(header(plural_forms) <> body)
  end

  defp domain!(dir, pot_body, po_body) do
    write_pot!(dir, pot_body)
    write_po!(dir, "de", po_body)
    dir
  end

  defp copy_real_domain!(dir) do
    @gettext |> Path.join("mobile.pot") |> File.cp!(Path.join(dir, "mobile.pot"))

    for locale <- Strings.locales() do
      folder = Path.join([dir, locale, "LC_MESSAGES"])
      File.mkdir_p!(folder)

      [@gettext, locale, "LC_MESSAGES", "mobile.po"]
      |> Path.join()
      |> File.cp!(Path.join(folder, "mobile.po"))
    end

    dir
  end

  defp messages(path) do
    path
    |> PO.parse_file!()
    |> Map.fetch!(:messages)
    |> Enum.filter(&match?(%Singular{}, &1))
    |> Enum.map(fn m ->
      {IO.iodata_to_binary(m.msgctxt || ""), IO.iodata_to_binary(m.msgid),
       IO.iodata_to_binary(m.msgstr)}
    end)
  end

  # Every mobile.pot entry as {key, kind, msgid}, the msgid a {msgid,
  # msgid_plural} tuple for a plural, the shape Strings.msgids/0 returns.
  defp pot_entries do
    @gettext
    |> Path.join("mobile.pot")
    |> PO.parse_file!()
    |> Map.fetch!(:messages)
    |> Enum.map(&pot_entry/1)
  end

  defp pot_entry(%Plural{} = m) do
    msgid = {IO.iodata_to_binary(m.msgid), IO.iodata_to_binary(m.msgid_plural)}
    {IO.iodata_to_binary(m.msgctxt), :plural, msgid}
  end

  defp pot_entry(%Singular{} = m),
    do: {IO.iodata_to_binary(m.msgctxt), :string, IO.iodata_to_binary(m.msgid)}

  defp pot_keys(kind), do: for({key, ^kind, _msgid} <- pot_entries(), do: key) |> Enum.sort()

  defp po_messages(locale, domain),
    do: [@gettext, locale, "LC_MESSAGES", domain <> ".po"] |> Path.join() |> messages()

  defp default_texts(locale) do
    for {"", msgid, msgstr} <- po_messages(locale, "default"), into: %{}, do: {msgid, msgstr}
  end

  defp web_text(web, msgid), do: if(web[msgid] == "", do: msgid, else: web[msgid])

  defp committed(locale), do: @root |> Path.join(Strings.output_path(locale)) |> File.read!()

  defp keys_sorted?(%Jason.OrderedObject{values: values}) do
    keys = Enum.map(values, &elem(&1, 0))
    keys == Enum.sort(keys) and Enum.all?(values, fn {_key, value} -> keys_sorted?(value) end)
  end

  defp keys_sorted?(_value), do: true

  describe "the committed mobile domain" do
    test "every mobile msgid is translated in all seven locales" do
      built = Strings.build!(@gettext)

      assert built |> Map.keys() |> Enum.sort() == ~w(de en es fr ja pt zh)
      assert pot_keys(:string) != []
      assert pot_keys(:plural) != []

      lacking_a_string =
        for {locale, strings} <- built,
            strings["strings"] |> Map.keys() |> Enum.sort() != pot_keys(:string),
            do: locale

      lacking_a_plural =
        for {locale, strings} <- built,
            strings["plurals"] |> Map.keys() |> Enum.sort() != pot_keys(:plural),
            do: locale

      with_a_blank_string =
        for {locale, strings} <- built,
            strings["strings"] |> Map.values() |> Enum.any?(&(String.trim(&1) == "")),
            do: locale

      assert lacking_a_string == []
      assert lacking_a_plural == []
      assert with_a_blank_string == []

      assert Enum.sort(Strings.msgids()) == pot_entries() |> Enum.map(&elem(&1, 2)) |> Enum.sort()
    end

    test "the mobile copies read the same as the web's default domain in every locale" do
      compared =
        for locale <- Strings.locales(),
            web = default_texts(locale),
            {key, msgid, msgstr} <- po_messages(locale, "mobile"),
            key not in @app_only,
            do: {locale, key, msgstr, web_text(web, msgid)}

      differing = for {locale, key, app, web} <- compared, app != web, do: {locale, key, app, web}

      assert compared |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> Enum.sort() ==
               Enum.sort(Strings.locales())

      assert differing == [],
             "each is {locale, key, text on the apps, text on the web}. Change both copies, or " <>
               "give the app string its own msgid."
    end

    # The test above compares no plural, so this one is compared here (W3365).
    test "the line for the older idle agents reads as the web's in every locale" do
      msgid = "Show %{count} not seen in %{hours} hours"

      forms = fn locale, domain ->
        [@gettext, locale, "LC_MESSAGES", domain <> ".po"]
        |> Path.join()
        |> PO.parse_file!()
        |> Map.fetch!(:messages)
        |> Enum.find(&(match?(%Plural{}, &1) and IO.iodata_to_binary(&1.msgid) == msgid))
        |> Map.fetch!(:msgstr)
        |> Map.new(fn {form, text} ->
          text = IO.iodata_to_binary(text)
          {form, if(text == "", do: msgid, else: text)}
        end)
      end

      built = Strings.build!(@gettext)

      differing =
        for locale <- Strings.locales(),
            forms.(locale, "mobile") != forms.(locale, "default"),
            do: locale

      lacking_a_value =
        for locale <- Strings.locales(),
            {_category, text} <- built[locale]["plurals"]["agents_not_seen"],
            not (text =~ "{count}" and text =~ "{hours}"),
            do: {locale, text}

      assert differing == []
      assert lacking_a_value == []
    end

    test "the committed plurals have each locale's categories and keep their count" do
      for {locale, strings} <- Strings.build!(@gettext) do
        categories = if locale in ~w(ja zh), do: ~w(other), else: ~w(one other)

        for {key, forms} <- strings["plurals"] do
          assert forms |> Map.keys() |> Enum.sort() == categories, "#{locale} #{key}"
          assert forms |> Map.values() |> Enum.all?(&(&1 =~ "{count}")), "#{locale} #{key}"
        end
      end

      assert Strings.build!(@gettext)["de"]["plurals"]["target_goal_count"] ==
               %{"one" => "{count} Ziel", "other" => "{count} Ziele"}
    end

    # The apps once said both 代理 and 智能体, so the Agents tab named its
    # agents one way and the list below it the other.
    test "the Chinese strings use one word for an agent" do
      %{"strings" => strings, "plurals" => plurals} = Strings.build!(@gettext)["zh"]

      texts =
        Map.to_list(strings) ++
          for {key, forms} <- plurals, text <- Map.values(forms), do: {key, text}

      assert [] == for({key, text} <- texts, String.contains?(text, "代理"), do: key)
      assert strings["tab_agents"] == "智能体"
    end

    # French typography uses the typographic apostrophe (U+2019), and one
    # screen must not show the character two ways.
    test "the French strings never use the straight apostrophe" do
      %{"strings" => strings, "plurals" => plurals} = Strings.build!(@gettext)["fr"]

      texts =
        Map.to_list(strings) ++
          for {key, forms} <- plurals, text <- Map.values(forms), do: {key, text}

      assert [] == for({key, text} <- texts, String.contains?(text, "'"), do: key)
      assert Enum.any?(texts, fn {_key, text} -> String.contains?(text, "\u2019") end)
    end

    test "the locale list matches priv/gettext and the Gettext backend" do
      dirs =
        @gettext
        |> File.ls!()
        |> Enum.filter(&(@gettext |> Path.join(&1) |> File.dir?()))
        |> Enum.sort()

      assert Strings.locales() == dirs
      assert Strings.locales() == KanbanWeb.Gettext |> Gettext.known_locales() |> Enum.sort()
    end

    test "placeholders are converted and kept in every locale" do
      for {locale, strings} <- Strings.build!(@gettext) do
        slip = strings["strings"]["target_risk_slip"]
        assert slip =~ "{estimate}", locale
        assert slip =~ "{target_date}", locale
        refute slip =~ "%{", locale
      end
    end

    @tag :tmp_dir
    test "a translation that drops or renames a placeholder fails", %{tmp_dir: dir} do
      pot = entry("slip", "Lands %{estimate} after %{target_date}")

      dir =
        domain!(
          dir,
          pot,
          entry("slip", "Lands %{estimate} after %{target_date}", "Am %{estimate}")
        )

      assert_raise ArgumentError,
                   ~r/mobile\.strings: de slip drops placeholders: target_date/,
                   fn ->
                     Strings.parse!(dir, "de")
                   end

      write_po!(
        dir,
        "de",
        entry("slip", "Lands %{estimate} after %{target_date}", "Am %{schaetzung} %{target_date}")
      )

      assert_raise ArgumentError, ~r/de slip has placeholders the msgid lacks: schaetzung/, fn ->
        Strings.parse!(dir, "de")
      end
    end

    test "the committed JSON copies are up to date" do
      for {locale, json} <- Strings.render!(@gettext) do
        assert committed(locale) == json, "#{Strings.output_path(locale)} #{@refresh_hint}"
      end
    end

    @tag :tmp_dir
    test "a changed mobile.po changes the render, so the staleness test catches it", %{
      tmp_dir: dir
    } do
      dir = copy_real_domain!(dir)
      po = Path.join([dir, "de", "LC_MESSAGES", "mobile.po"])
      text = File.read!(po)
      assert text =~ ~s(msgstr "Im Plan")

      File.write!(po, String.replace(text, ~s(msgstr "Im Plan"), ~s(msgstr "Im Zeitplan")))

      refute Strings.render!(dir)["de"] == committed("de")
      assert Strings.render!(dir)["ja"] == committed("ja")
    end

    test "mobile/shared/strings holds only the seven locale files and its README" do
      files = @root |> Path.join(Strings.output_dir()) |> File.ls!() |> Enum.sort()

      assert files == Enum.sort(["README.md" | Enum.map(Strings.locales(), &(&1 <> ".json"))])
    end

    test "the paths are relative to the project root" do
      assert Strings.source_path() == "priv/gettext"
      assert Strings.output_dir() == "mobile/shared/strings"
      assert Strings.output_path("ja") == "mobile/shared/strings/ja.json"
    end
  end

  describe "errors" do
    @tag :tmp_dir
    test "fuzzy entries fail the test", %{tmp_dir: dir} do
      dir =
        domain!(dir, entry("hello", "Hello"), "#, fuzzy\n" <> entry("hello", "Hello", "Hallo"))

      assert_raise ArgumentError, ~r/mobile\.strings: de hello is fuzzy/, fn ->
        Strings.parse!(dir, "de")
      end

      for locale <- Strings.locales() do
        refute [@gettext, locale, "LC_MESSAGES", "mobile.po"] |> Path.join() |> File.read!() =~
                 ~r/^#,.*\bfuzzy\b/m,
               "#{locale} mobile.po has a fuzzy entry"
      end
    end

    @tag :tmp_dir
    test "an empty msgstr fails with the locale", %{tmp_dir: dir} do
      dir = domain!(dir, entry("hello", "Hello"), entry("hello", "Hello", " "))

      assert_raise ArgumentError, ~r/^mobile\.strings: de hello has an empty translation/, fn ->
        Strings.parse!(dir, "de")
      end

      pot = plural("tasks", "One task", "%{count} tasks", ["", ""])
      dir = domain!(dir, pot, plural("tasks", "One task", "%{count} tasks", ["Eine Aufgabe", ""]))

      assert_raise ArgumentError, ~r/^mobile\.strings: de tasks has an empty translation/, fn ->
        Strings.parse!(dir, "de")
      end
    end

    for {name, text} <- [
          {"a zero-width space", "​"},
          {"a braille blank", "⠀"},
          {"a Hangul filler", "ㅤ"},
          {"a Hangul choseong filler", "ᅟ"},
          {"a Hangul jungseong filler", "ᅠ"},
          {"a halfwidth Hangul filler", "ﾠ"}
        ] do
      @text text

      @tag :tmp_dir
      test "a msgstr of only #{name} fails as an empty translation", %{tmp_dir: dir} do
        dir = domain!(dir, entry("hello", "Hello"), entry("hello", "Hello", @text))

        assert_raise ArgumentError, ~r/^mobile\.strings: de hello has an empty translation/, fn ->
          Strings.parse!(dir, "de")
        end
      end
    end

    @tag :tmp_dir
    test "every malformed domain fails naming the locale and the key", %{tmp_dir: dir} do
      hello = entry("hello", "Hello", "Hallo")
      tasks_pot = plural("tasks", "One task for %{name}", "%{count} tasks for %{name}", ["", ""])

      cases = [
        {fn d -> write_pot!(d, entry("hello", "Hello")) end, ~r/de mobile\.po is missing at/},
        {fn d -> write_po!(d, "de", hello) end, ~r/de mobile\.pot is missing at/},
        {fn d -> domain!(d, entry("hello", "Hello") <> entry("bye", "Bye"), hello) end,
         ~r/de bye is in mobile\.pot but not in mobile\.po/},
        {fn d -> domain!(d, entry("hello", "Hello"), hello <> entry("bye", "Bye", "Tschüss")) end,
         ~r/de bye is in mobile\.po but not in mobile\.pot/},
        {fn d ->
           domain!(
             d,
             entry("hello", "Hello"),
             hello <> ~s(#~ msgctxt "old"\n#~ msgid "Old"\n#~ msgstr "Alt"\n)
           )
         end, ~r/de old is obsolete/},
        {fn d ->
           domain!(d, ~s(msgid "Hello"\nmsgstr ""\n), ~s(msgid "Hello"\nmsgstr "Hallo"\n))
         end, ~r/de Hello has no msgctxt key/},
        {fn d -> domain!(d, entry("Bad-Key", "Hello"), entry("Bad-Key", "Hello", "Hallo")) end,
         ~r/de Bad-Key is not a snake_case key/},
        {fn d ->
           domain!(
             d,
             entry("hello", "Hello") <> entry("hello", "Hi"),
             hello <> entry("hello", "Hi", "Hi")
           )
         end, ~r/de hello is used by more than one message/},
        {fn d ->
           domain!(
             d,
             entry("hello", "Hello %{name}"),
             entry("hello", "Hello %{name}", "Hallo {name} %{name}")
           )
         end, ~r/de hello has a brace outside a %\{name\} placeholder/},
        {fn d ->
           domain!(
             d,
             tasks_pot,
             plural("tasks", "One task for %{name}", "%{count} tasks for %{name}", [
               "Eine Aufgabe für %{name}",
               "%{count} Aufgaben"
             ])
           )
         end, ~r/de tasks drops placeholders: name/},
        {fn d ->
           domain!(
             d,
             tasks_pot,
             plural("tasks", "One task for %{name}", "%{count} tasks for %{name}", [
               "%{count} Aufgaben für %{name}"
             ])
           )
         end, ~r/de tasks has 1 plural forms, not 2/},
        {fn d ->
           write_pot!(d, entry("hello", "Hello"))

           write_po!(
             d,
             "de",
             hello,
             "nplurals=3; plural=(n%10==1 && n%100!=11 ? 0 : n%10>=2 && n%10<=4 && (n%100<10 || n%100>=20) ? 1 : 2);"
           )
         end, ~r/de Plural-Forms .* is not supported/},
        {fn d ->
           write_pot!(d, entry("hello", "Hello"))
           write_po!(d, "de", hello, nil)
         end, ~r/de Plural-Forms header is missing/},
        # A mobile.po whose msgid is out of step with the template: one that
        # lost a placeholder, one only reworded, and one of the other kind.
        {fn d ->
           domain!(
             d,
             entry("file_in", "%{name} in %{folder}"),
             entry("file_in", "%{name}", "%{name}")
           )
         end, ~r/de file_in does not have mobile\.pot's msgid; run MIX_ENV=test mix gettext/},
        {fn d ->
           domain!(
             d,
             entry("file_in", "%{name} in %{folder}"),
             entry("file_in", "%{name} inside %{folder}", "%{name} in %{folder}")
           )
         end, ~r/de file_in does not have mobile\.pot's msgid/},
        {fn d ->
           domain!(
             d,
             plural("tasks", "One task", "%{count} tasks", ["", ""]),
             entry("tasks", "One task", "Eine Aufgabe")
           )
         end, ~r/de tasks does not have mobile\.pot's msgid/},
        {fn d ->
           domain!(
             d,
             entry("tasks", "One task"),
             plural("tasks", "One task", "%{count} tasks", ["Eine Aufgabe", "%{count} Aufgaben"])
           )
         end, ~r/de tasks does not have mobile\.pot's msgid/},
        {fn d ->
           domain!(
             d,
             plural("progress", "One task", "%{done} of %{count} tasks", ["", ""]),
             plural("progress", "One task", "%{count} tasks", ["Eine", "%{count} Aufgaben"])
           )
         end, ~r/de progress does not have mobile\.pot's msgid/},
        # A plural the apps could not vary: nothing in it is the count.
        {fn d ->
           domain!(
             d,
             plural("no_count", "task", "tasks", ["", ""]),
             plural("no_count", "task", "tasks", ["Aufgabe", "Aufgaben"])
           )
         end, ~r/de no_count is a plural without a %\{count\} placeholder/},
        {fn d ->
           domain!(
             d,
             plural("no_count", "%{n} task", "%{n} tasks", ["", ""]),
             plural("no_count", "%{n} task", "%{n} tasks", ["%{n} Aufgabe", "%{n} Aufgaben"])
           )
         end, ~r/de no_count is a plural without a %\{count\} placeholder/}
      ]

      cases
      |> Enum.with_index()
      |> Enum.each(fn {{setup, message}, i} ->
        case_dir = Path.join(dir, "case#{i}")
        File.mkdir_p!(case_dir)
        setup.(case_dir)
        assert_raise ArgumentError, message, fn -> Strings.parse!(case_dir, "de") end
      end)
    end

    test "an unknown locale fails before any file is read" do
      assert_raise ArgumentError,
                   ~r/mobile\.strings: "xx" is not one of de, en, es, fr, ja, pt, zh/,
                   fn ->
                     Strings.parse!(@gettext, "xx")
                   end
    end

    @tag :tmp_dir
    test "a Japanese plural with two forms fails", %{tmp_dir: dir} do
      write_pot!(dir, plural("tasks", "One task", "%{count} tasks", ["", ""]))

      write_po!(
        dir,
        "ja",
        plural("tasks", "One task", "%{count} tasks", ["%{count} 件", "%{count} 件"])
      )

      assert_raise ArgumentError, ~r/ja tasks has 2 plural forms, not 1/, fn ->
        Strings.parse!(dir, "ja")
      end
    end
  end

  describe "plurals" do
    @tag :tmp_dir
    test "plural forms are written per locale", %{tmp_dir: dir} do
      pot = plural("tasks", "One task", "%{count} tasks", ["", ""])
      write_pot!(dir, pot)

      two = plural("tasks", "One task", "%{count} tasks", ["Eine Aufgabe", "%{count} Aufgaben"])
      one = plural("tasks", "One task", "%{count} tasks", ["%{count} 件のタスク"])

      for locale <- ~w(de en es), do: write_po!(dir, locale, two)
      for locale <- ~w(ja zh), do: write_po!(dir, locale, one)

      for locale <- ~w(de en es) do
        assert Strings.parse!(dir, locale)["plurals"] == %{
                 "tasks" => %{"one" => "Eine Aufgabe", "other" => "{count} Aufgaben"}
               }
      end

      for locale <- ~w(ja zh) do
        assert Strings.parse!(dir, locale)["plurals"] == %{
                 "tasks" => %{"other" => "{count} 件のタスク"}
               }
      end

      assert Strings.parse!(dir, "de")["strings"] == %{}
    end
  end

  describe "a one form without its count" do
    # The apps choose a form by the CLDR rules, which give fr and pt `one`
    # for zero as well as one, so "Une tâche" would be shown for no task.
    @tag :tmp_dir
    test "fails in fr and pt, whatever their Plural-Forms header says", %{tmp_dir: dir} do
      write_pot!(dir, plural("tasks", "One task", "%{count} tasks", ["", ""]))
      dropped = plural("tasks", "One task", "%{count} tasks", ["Une tâche", "%{count} tâches"])
      kept = plural("tasks", "One task", "%{count} tasks", ["%{count} tâche", "%{count} tâches"])

      for locale <- ~w(fr pt) do
        write_po!(dir, locale, dropped)

        assert_raise ArgumentError,
                     ~r/mobile\.strings: #{locale} tasks drops placeholders: count/,
                     fn ->
                       Strings.parse!(dir, locale)
                     end

        write_po!(dir, locale, kept)

        assert Strings.parse!(dir, locale)["plurals"]["tasks"] ==
                 %{"one" => "{count} tâche", "other" => "{count} tâches"}
      end
    end

    @tag :tmp_dir
    test "an other form never drops it", %{tmp_dir: dir} do
      write_pot!(dir, plural("tasks", "One task", "%{count} tasks", ["", ""]))
      write_po!(dir, "en", plural("tasks", "One task", "%{count} tasks", ["One task", "Tasks"]))

      assert_raise ArgumentError, ~r/en tasks drops placeholders: count/, fn ->
        Strings.parse!(dir, "en")
      end
    end
  end

  describe "render!/1" do
    @tag :tmp_dir
    test "output is sorted, stable and ends in a newline", %{tmp_dir: dir} do
      dir = copy_real_domain!(dir)
      rendered = Strings.render!(dir)

      assert rendered == Strings.render!(dir)

      for {locale, json} <- rendered do
        assert String.ends_with?(json, "}\n")
        assert json |> Jason.decode!(objects: :ordered_objects) |> keys_sorted?()
        assert Jason.decode!(json) == Strings.build!(dir)[locale]
        assert json =~ ~s("locale": "#{locale}")
      end
    end
  end
end
