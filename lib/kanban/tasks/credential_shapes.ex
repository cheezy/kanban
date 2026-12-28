defmodule Kanban.Tasks.CredentialShapes do
  @moduledoc """
  The one list of **high-signal credential shapes** Stride checks free text
  against.

  Several callers share it, and changing a pattern changes all of them:

    * `Kanban.Tasks.CompletionNotesScan` — detects a credential in
      `completion_notes` on `/complete` and raises an audit event (D188).
    * `Kanban.Tasks.Task.MapFieldValidations` — rejects a
      `security_considerations` entry with this shape when a write introduces
      it (W2382).
    * `Kanban.Tasks.SecurityConsiderationsScan` — detects a credential in the
      reviewer's echo of those entries on `/complete` (W2382).
    * `Kanban.Imports.Planner.CredentialScan` — warns about credential-shaped
      Jira text in the import preview.
    * `Kanban.Imports.Rewrite.Bundle` — holds an issue with credential-shaped
      text out of a rewrite bundle.
    * `Kanban.AgentActivity.Redactor` — replaces each match in an agent's
      activity reason or failing command with `[redacted: <kind>]`, naming
      the kind through `named_patterns/0`.

  The Atlassian API token shapes were added for the Jira import
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 20), since Atlassian
  tokens are the secret Jira text most often leaks; every caller above
  detects them too. Atlassian's older unprefixed 24-character tokens have no
  shape to match and are not detected.

  Each pattern matches a token FORMAT, never the English word for one, so prose
  that merely discusses credentials ("API tokens are never logged", or the
  `[REDACTED — row text embedded a credential]` sentinel) does not match. Short
  example values such as `stride_dev_abc123` fall below the length floors and
  do not match either.

  Two shapes are known to match text that is not a secret, and they are
  accepted rather than loosened: `bearer` followed by a single 20+ character
  word (such as a long hyphenated compound), and an `auth_token:`-style label
  followed by a long unbroken value such as a file path. Both are rare in
  prose, and a pattern loose enough to admit them would also admit real tokens.
  """

  # Ordered roughly by how often they appear in this project's own ecosystem.
  # Each shape is named by a fixed kind atom, which `named_patterns/0` hands
  # to the Redactor; `match?/1` ignores the names.
  @named_patterns [
    # Stride API tokens — the credential most likely to reach these fields.
    stride_token: ~r/stride_(dev|prod|live)_[A-Za-z0-9+\/=_-]{16,}/,
    # `Authorization: Bearer <token>` with an actual token after it.
    bearer: ~r/bearer\s+[A-Za-z0-9._~+\/=-]{20,}/i,
    # PEM private key blocks. The trailing `[A-Z ]{0,40}` matters: PGP writes
    # `-----BEGIN PGP PRIVATE KEY BLOCK-----`, which a `KEY-----`-anchored
    # pattern would miss. The lazy suffix runs on to the END line, or to the
    # end of the text, so a replacement removes the key body as well as its
    # header. It always matches, so it never changes what `match?/1` answers.
    # The words around `PRIVATE KEY` are bounded, so a long run of them stays fast.
    private_key:
      ~r/-----BEGIN [A-Z ]{0,40}PRIVATE KEY[A-Z ]{0,40}-----(?s:.*?(?:-----END [A-Z ]{0,40}PRIVATE KEY[A-Z ]{0,40}-----|\z))/,
    # Bare JWTs — three base64url segments. Very common in fixtures and
    # debugger output, and only caught above when prefixed with `Bearer `.
    jwt: ~r/\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}/,
    # Credentials in a URL userinfo segment (postgres://user:pw@host,
    # https://user:token@github.com/...).
    url_userinfo: ~r/:\/\/[^\/\s:@]+:[^\/\s:@]{12,}@/,
    # GitHub personal access / app tokens, classic and fine-grained.
    github: ~r/gh[pousr]_[A-Za-z0-9]{16,}|github_pat_[A-Za-z0-9_]{20,}/,
    # OpenAI-style secret keys: the older form, and the project, service
    # account and admin keys, whose body also holds `_` and `-`.
    openai: ~r/\bsk-(?:[A-Za-z0-9]{20,}|(?:proj|svcacct|admin)-[A-Za-z0-9_-]{20,})/,
    # AWS access key ids, long-lived (AKIA) and temporary (ASIA).
    aws: ~r/\bA(?:KIA|SIA)[0-9A-Z]{16}\b/,
    # Slack tokens.
    slack: ~r/\bxox[abprs]-[A-Za-z0-9-]{10,}/,
    # Atlassian API tokens (`ATATT3x` followed by about 185 base64url
    # characters and a checksum) and the `ATCTT3x` tokens of the same format.
    # No leading `\b`: a token pasted straight after a label such as
    # `JIRA_TOKEN_` must still match, and the prefix alone is specific enough.
    atlassian: ~r/AT[AC]TT3x[A-Za-z0-9_=-]{20,}/,
    # GitLab personal, deploy, runner, CI job, trigger, feed and agent tokens.
    gitlab:
      ~r/(?<![A-Za-z0-9])gl(?:pat|dt|rt|cbt|ptt|ft|oas|soat|agent|imt)-[A-Za-z0-9_-]{16,}(?:\.[A-Za-z0-9_-]+)*/,
    # Anthropic API keys.
    anthropic: ~r/\bsk-ant-[A-Za-z0-9_-]{16,}/,
    # Stripe secret and restricted keys, and webhook signing secrets.
    stripe:
      ~r/(?<![A-Za-z0-9])(?:[sr]k_(?:live|test)_[A-Za-z0-9]{16,}|whsec_[A-Za-z0-9+\/=]{20,})/,
    # npm access tokens.
    npm: ~r/(?<![A-Za-z0-9])npm_[A-Za-z0-9]{30,}/,
    # Google API keys, OAuth access tokens and OAuth client secrets.
    google: ~r/AIza[A-Za-z0-9_-]{35}|\bya29\.[A-Za-z0-9_-]{20,}|\bGOCSPX-[A-Za-z0-9_-]{20,}/,
    # SendGrid API keys.
    sendgrid: ~r/\bSG\.[A-Za-z0-9_-]{16,}\.[A-Za-z0-9_-]{16,}/,
    # A `password`/`secret`/`api_key`/`*_token` label followed by `=` or `:` and
    # a long opaque value. What makes this high-signal is the 20+ unbroken
    # credential characters after the separator: prose separates its words with
    # spaces. A colon label before a long unbroken non-secret value (such as a
    # file path) still matches; see the moduledoc's note on that false positive.
    assignment:
      ~r/\b(password|passwd|secret|api[_-]?key|access[_-]?token|auth[_-]?token)\s*[=:]\s*["']?[A-Za-z0-9._~+\/=-]{20,}/i
  ]

  @doc """
  True when `value` is a string containing something shaped like a real
  credential. Any non-string is `false`.

      iex> Kanban.Tasks.CredentialShapes.match?("Row 2 embedded a credential; value redacted.")
      false

      iex> Kanban.Tasks.CredentialShapes.match?("saw ghp_abcdefghij0123456789 in the fixture")
      true
  """
  @spec match?(term()) :: boolean()
  def match?(value) when is_binary(value) do
    Enum.any?(@named_patterns, fn {_kind, pattern} -> Regex.match?(pattern, value) end)
  end

  def match?(_value), do: false

  @doc """
  The shapes as `{kind, regex}` pairs, in the order `match?/1` tries them.
  Every kind is an atom from a fixed set (`kinds/0`).

      iex> Kanban.Tasks.CredentialShapes.named_patterns() |> Keyword.keys() |> hd()
      :stride_token
  """
  @spec named_patterns() :: [{atom(), Regex.t()}]
  def named_patterns, do: @named_patterns

  @doc """
  The kind names, in pattern order.

      iex> :bearer in Kanban.Tasks.CredentialShapes.kinds()
      true
  """
  @spec kinds() :: [atom()]
  def kinds, do: Keyword.keys(@named_patterns)
end
