defmodule Kanban.AuditLog.Redaction do
  @moduledoc """
  Decides which audit metadata pairs `Kanban.AuditLog` drops before an event
  is emitted, logged or stored.

  A key is dropped when its name contains a credential-shaped substring
  (`password`, `token`, `secret`, `authorization`, `key`, `otp`), unless it
  ends in `_id`: those are database identifiers (`token_id` is a row id, not
  the token value). Matching on substrings rather than exact names redacts
  keys such as `:reset_token` or `:otp_secret` that no list anticipated (D159).

  One pair is exempt by name and value: `approval_key` holding a boolean. It
  records whether a review was approved with the device's verified approval
  signature (`docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md` §9.5), and a
  boolean cannot carry a credential. Under any other value — a key's text,
  say — `approval_key` is dropped like every other credential-shaped key.

  `log_pairs/2` drops a few more pairs from the `security_audit` log line
  only, for the actions listed in `@log_omitted_keys`: the stored row keeps
  them. A deleted custodian's name and email, and the free-text reason an
  epic was left in Jira (which can name issues, titles or people), stay out
  of the logs.

  `import_text_keys/0` names what the Jira import audits in words and issue keys
  of the customer's own. The row, the in-app audit log and its exports keep
  them whole. Telemetry and the audit stream never carry them: a customer's
  security tool has limits of its own, and must not be left with a list it cut.
  """

  @sensitive_substrings ~w(password token secret authorization key otp)
  @id_suffix "_id"
  @boolean_flags ["approval_key"]

  # Per action, the keys kept out of the log line but stored in the row.
  @log_omitted_keys %{
    legal_hold_custodian_removed: [:removed_user_name, :email],
    import_rewrite_left_in_jira: [:left_in_jira_reason]
  }

  # The free text an org-admin gives for leaving an epic in Jira, which can name
  # issues, titles or people, and the Jira keys a reviewer marked dropped.
  @import_text_keys [:left_in_jira_reason, :dropped_issues]

  @doc "The metadata keys of the Jira import kept out of telemetry and the audit stream."
  @spec import_text_keys() :: [atom()]
  def import_text_keys, do: @import_text_keys

  @doc """
  Whether the metadata pair `key` => `value` must be dropped. `key` is an
  atom or a string.
  """
  @spec drop?(atom() | String.t(), term()) :: boolean()
  def drop?(key, value) do
    name = to_string(key)

    if name in @boolean_flags and is_boolean(value) do
      false
    else
      sensitive_name?(name)
    end
  end

  @doc """
  The already-sanitized `pairs` to put on `action`'s `security_audit` log
  line: all of them, except the keys `@log_omitted_keys` names for `action`.
  """
  @spec log_pairs(atom(), keyword()) :: keyword()
  def log_pairs(action, pairs) do
    Keyword.drop(pairs, Map.get(@log_omitted_keys, action, []))
  end

  defp sensitive_name?(name) do
    not String.ends_with?(name, @id_suffix) and
      Enum.any?(@sensitive_substrings, &String.contains?(name, &1))
  end
end
