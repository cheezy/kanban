defmodule Kanban.AuditLog.RedactionTest do
  use ExUnit.Case, async: true

  alias Kanban.AuditLog.Redaction

  describe "drop?/2" do
    test "drops credential-shaped keys, as atoms or strings" do
      for key <- [:password, :reset_token, "api_key", :client_secret, :authorization, :otp] do
        assert Redaction.drop?(key, "value"), "expected #{inspect(key)} to be dropped"
      end
    end

    test "keeps *_id keys and ordinary keys" do
      for key <- [:token_id, "device_id", :board_id, :via, "files"] do
        refute Redaction.drop?(key, 1), "expected #{inspect(key)} to be kept"
      end
    end

    test "keeps approval_key only when it holds a boolean" do
      refute Redaction.drop?(:approval_key, true)
      refute Redaction.drop?("approval_key", false)

      assert Redaction.drop?(:approval_key, "raw-key-text")
      assert Redaction.drop?(:approval_key, nil)
      assert Redaction.drop?(:approval_public_key, true)
    end
  end

  describe "log_pairs/2" do
    test "keeps a custodian's name and email off the legal_hold_custodian_removed log line" do
      pairs = [
        organization_id: 1,
        removed_user_id: 2,
        removed_user_name: "Pat Author",
        email: "pat@example.com"
      ]

      assert Redaction.log_pairs(:legal_hold_custodian_removed, pairs) ==
               [organization_id: 1, removed_user_id: 2]
    end

    test "keeps the Leave in Jira reason off the import_rewrite_left_in_jira log line" do
      pairs = [user_id: 1, run_id: 2, rewrite_id: 3, left_in_jira_reason: "Owned by PAY"]

      assert Redaction.log_pairs(:import_rewrite_left_in_jira, pairs) ==
               [user_id: 1, run_id: 2, rewrite_id: 3]
    end

    test "keeps every pair on any other action's log line" do
      pairs = [user_id: 1, email: "pat@example.com", removed_user_name: "Pat"]

      assert Redaction.log_pairs(:login_failed, pairs) == pairs
      assert Redaction.log_pairs(:account_self_deleted, pairs) == pairs
    end
  end

  test "import_text_keys/0 names the import's reason and its list of keys, not its count" do
    assert Enum.sort(Redaction.import_text_keys()) == [:dropped_issues, :left_in_jira_reason]
  end
end
