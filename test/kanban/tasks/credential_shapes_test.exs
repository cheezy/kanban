defmodule Kanban.Tasks.CredentialShapesTest do
  @moduledoc """
  Unit tests for the shared credential-shape list (W2382). The list moved here
  from `Kanban.Tasks.CompletionNotesScan`, so these pin that every shape the
  scan matched still matches through both entry points, and that prose about
  credentials still does not.
  """

  use ExUnit.Case, async: true

  alias Kanban.AgentActivity.Redactor
  alias Kanban.Tasks.CompletionNotesScan
  alias Kanban.Tasks.CredentialShapes

  doctest Kanban.Tasks.CredentialShapes

  # One example per pattern — the same fixtures completion_notes_scan_test.exs
  # uses. All are fake values.
  @positives [
    stride_token: "the fixture hard-codes stride_dev_bvP3AtiDGq988cy1HVxCe0Z3svRViXATgb6vWnoZ48w",
    bearer: "request sent Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9abcdef",
    pem_key: "log contained -----BEGIN RSA PRIVATE KEY----- and more",
    pgp_key: "output had -----BEGIN PGP PRIVATE KEY BLOCK----- in it",
    jwt: "fixture holds eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dBjftJeZ4CVPmB92K27u",
    url_userinfo: "config read postgres://admin:sup3rS3cretValue@db.internal/kanban",
    github: "saw ghp_abcdefghij0123456789 in the output",
    openai: "sk-abcdefghijklmnopqrstuvwxyz012345",
    aws: "env had AKIAIOSFODNN7EXAMPLE set",
    slack: "xoxb-123456789012-abcdefghijkl",
    assignment: ~s(config had password="hunter2AndThenSomeLongOpaqueValue")
  ]

  describe "match?/1" do
    test "matches every pattern CompletionNotesScan matched" do
      for {shape, text} <- @positives do
        assert CredentialShapes.match?(text), "expected #{shape} to match"

        assert CompletionNotesScan.credential_shaped?(text),
               "expected CompletionNotesScan to still match #{shape}"
      end
    end

    test "does not match prose that only describes credentials" do
      for text <- [
            "API tokens are never logged",
            "Never log sensitive data (passwords, tokens, credit cards)",
            "bearer tokens are never written to the audit log",
            "The api_key and access token fields are covered by the password reset flow.",
            "api_key: [REDACTED — row text embedded a credential]"
          ] do
        refute CredentialShapes.match?(text), "expected no match for: #{text}"
      end
    end

    test "does not match a short example token below the length floor" do
      refute CredentialShapes.match?("e.g. stride_dev_abc123")
    end

    test "Atlassian token shape detected" do
      # Fake tokens, built at run time so no literal token is in the source.
      body = String.duplicate("Fk9_-=", 30)

      for prefix <- ["ATATT3x", "ATCTT3x"],
          text <- ["token #{prefix}#{body}", "JIRA_TOKEN_#{prefix}#{body}"] do
        assert CredentialShapes.match?(text), "expected a match for #{prefix}"

        assert CompletionNotesScan.credential_shaped?(text),
               "expected CompletionNotesScan to match #{prefix}"
      end
    end

    # Made-up keys, joined at run time so no literal key is in the source.
    @body "aB3dE5gH7jK9mN1pQ3sT5vW7yZ9bC1dF3gH5"

    test "redacts current GitHub, GitLab, OpenAI, Anthropic, Stripe, npm, Google, SendGrid and temporary AWS key formats" do
      for {kind, prefix, body} <- [
            {:github, "github_pat_", "11ABC_" <> @body},
            {:gitlab, "glpat-", @body},
            {:gitlab, "glrt-", @body <> ".01.ab"},
            {:openai, "sk-proj-", "a_b-" <> @body},
            {:openai, "sk-svcacct-", @body},
            {:anthropic, "sk-ant-", "api03-" <> @body},
            {:stripe, "sk_live_", @body},
            {:stripe, "rk_test_", @body},
            {:stripe, "whsec_", @body},
            {:npm, "npm_", @body},
            {:google, "AIza", String.slice(@body, 0, 35)},
            {:google, "ya29.", @body},
            {:google, "GOCSPX-", @body},
            {:sendgrid, "SG.", String.slice(@body, 0, 22) <> "." <> @body},
            {:aws, "ASIA", "IOSFODNN7EXAMPLE"}
          ] do
        key = prefix <> body
        assert CredentialShapes.match?("saw #{key} here"), "expected #{prefix} to match"

        assert Redactor.redact("saw #{key} here") == {"saw [redacted: #{kind}] here", [kind]}
      end
    end

    test "credential_shapes: prose about credentials still does not match" do
      for text <- [
            "GitLab tokens start with glpat- and npm ones with npm_",
            "the npm_config_registry and npm_lifecycle_event variables",
            "sk-project-settings and sk-ant- are prefixes",
            "set sk_test_key or sk_live_key in the dashboard",
            "whsec_ signs Stripe webhooks; AIza starts a Google key",
            "--password hunter2, curl -u bob:hunter2 and DB_PASS=x are the Redactor's",
            "postgres://app:pw@db/x"
          ] do
        refute CredentialShapes.match?(text), "expected no match for: #{text}"
      end
    end

    test "does not match prose about Atlassian tokens or a short prefix" do
      refute CredentialShapes.match?("Atlassian API tokens start with ATATT3x and are long")
      refute CredentialShapes.match?("ATATT3x" <> String.duplicate("A", 19))
      refute CredentialShapes.match?("ATXTT3x" <> String.duplicate("A", 40))
    end

    test "is false for an empty string and for non-strings" do
      refute CredentialShapes.match?("")
      refute CredentialShapes.match?(nil)
      refute CredentialShapes.match?(42)
      refute CredentialShapes.match?(%{})
      refute CredentialShapes.match?(["ghp_abcdefghij0123456789"])
    end
  end

  describe "named_patterns/0 and kinds/0" do
    @kinds [
      :stride_token,
      :bearer,
      :private_key,
      :jwt,
      :url_userinfo,
      :github,
      :openai,
      :aws,
      :slack,
      :atlassian,
      :gitlab,
      :anthropic,
      :stripe,
      :npm,
      :google,
      :sendgrid,
      :assignment
    ]

    test "names every shape once, in match order" do
      assert CredentialShapes.kinds() == @kinds
      assert Keyword.keys(CredentialShapes.named_patterns()) == @kinds

      for {_kind, pattern} <- CredentialShapes.named_patterns() do
        assert %Regex{} = pattern
      end
    end

    test "each fixture is matched by the pattern of its own kind" do
      for {shape, text} <- @positives do
        kind = if shape in [:pem_key, :pgp_key], do: :private_key, else: shape
        pattern = Keyword.fetch!(CredentialShapes.named_patterns(), kind)

        assert Regex.match?(pattern, text), "expected the #{kind} pattern to match #{shape}"
      end
    end

    test "match?/1 agrees with the named patterns on every fixture" do
      atlassian = "token ATATT3x" <> String.duplicate("Fk9_-=", 30)

      texts =
        Keyword.values(@positives) ++
          [
            atlassian,
            "API tokens are never logged",
            "api_key: [REDACTED — row text embedded a credential]",
            "e.g. stride_dev_abc123",
            ""
          ]

      for text <- texts do
        expected =
          Enum.any?(CredentialShapes.named_patterns(), fn {_kind, pattern} ->
            Regex.match?(pattern, text)
          end)

        assert CredentialShapes.match?(text) == expected
      end
    end

    test "the private_key pattern runs to the END line, or to the end of the text" do
      pattern = Keyword.fetch!(CredentialShapes.named_patterns(), :private_key)
      block = "-----BEGIN RSA PRIVATE KEY-----\nMIIEow\n-----END RSA PRIVATE KEY-----"

      assert Regex.run(pattern, "before #{block} after") == [block]

      assert Regex.run(pattern, "cut -----BEGIN RSA PRIVATE KEY-----\nMIIEow") ==
               ["-----BEGIN RSA PRIVATE KEY-----\nMIIEow"]
    end
  end
end
