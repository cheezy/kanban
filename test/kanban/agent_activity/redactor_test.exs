defmodule Kanban.AgentActivity.RedactorTest do
  @moduledoc """
  Unit tests for `Kanban.AgentActivity.Redactor` (W3275): every credential
  kind is replaced and named, secret-looking `KEY=value` arguments lose their
  value, control characters go, the 200-character cap never cuts a marker,
  and the audit event carries the task id and kinds only.

  Every credential value here is fake; the shapes are the same fixtures
  `Kanban.Tasks.CredentialShapesTest` uses.
  """

  use Kanban.DataCase, async: true

  import Kanban.TelemetryHelpers

  alias Kanban.AgentActivity.Redactor
  alias Kanban.AuditLog

  doctest Kanban.AgentActivity.Redactor

  # {kind, text, the secret part that must not survive}
  @fixtures [
    {:stride_token, "curl -H x stride_dev_bvP3AtiDGq988cy1HVxCe0Z3svRViXATgb6vWnoZ48w",
     "bvP3AtiDGq988cy1HVxCe0Z3svRViXATgb6vWnoZ48w"},
    {:bearer, "request sent Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9abcdef",
     "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9abcdef"},
    {:private_key,
     "log contained -----BEGIN RSA PRIVATE KEY-----\nMIIEowIBAAKCAQEA\n-----END RSA PRIVATE KEY----- and more",
     "MIIEowIBAAKCAQEA"},
    {:jwt, "fixture holds eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dBjftJeZ4CVPmB92K27u",
     "dBjftJeZ4CVPmB92K27u"},
    {:url_userinfo, "git clone https://admin:sup3rS3cretValue@db.internal/kanban",
     "sup3rS3cretValue"},
    {:github, "saw ghp_abcdefghij0123456789 in the output", "ghp_abcdefghij0123456789"},
    {:openai, "OPENAI sk-abcdefghijklmnopqrstuvwxyz012345",
     "sk-abcdefghijklmnopqrstuvwxyz012345"},
    {:aws, "env had AKIAIOSFODNN7EXAMPLE set", "AKIAIOSFODNN7EXAMPLE"},
    {:slack, "posted with xoxb-123456789012-abcdefghijkl", "xoxb-123456789012-abcdefghijkl"},
    {:assignment, ~s(config had password: "hunter2AndThenSomeLongOpaqueValue"),
     "hunter2AndThenSomeLongOpaqueValue"}
  ]

  describe "redact/1 credential shapes" do
    test "replaces each CredentialShapes kind with [redacted: kind] and names it" do
      atlassian_token = "ATATT3x" <> String.duplicate("Fk9_-=", 20)
      atlassian = {:atlassian, "jira call with #{atlassian_token}", atlassian_token}

      for {kind, text, secret} <- [atlassian | @fixtures] do
        {clean, kinds} = Redactor.redact(text)

        assert kinds == [kind], "expected #{kind}, got #{inspect(kinds)} for #{text}"
        assert clean =~ "[redacted: #{kind}]"
        refute clean =~ secret, "the #{kind} secret survived: #{clean}"
      end
    end

    test "redacts a Bearer token inside a curl -H Authorization failing command" do
      command =
        ~s(curl -sS -H "Authorization: Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9abcdef" https://example.test/api)

      assert {clean, [:bearer]} = Redactor.redact(command)

      assert clean ==
               ~s(curl -sS -H "Authorization: [redacted: bearer]" https://example.test/api)
    end

    test "keeps the label of a password-style assignment and the host of a URL" do
      assert {~s(config had password: "[redacted: assignment]"), [:assignment]} =
               Redactor.redact(~s(config had password: "hunter2AndThenSomeLongOpaqueValue"))

      assert {"git clone https://[redacted: url_userinfo]@db.internal/kanban", [:url_userinfo]} =
               Redactor.redact("git clone https://admin:sup3rS3cretValue@db.internal/kanban")
    end

    test "names two different credentials in one command, in pattern order" do
      text =
        "GH ghp_abcdefghij0123456789 then stride_dev_bvP3AtiDGq988cy1HVxCe0Z3svRViXATgb6vWnoZ48w"

      assert {clean, [:stride_token, :github]} = Redactor.redact(text)
      assert clean == "GH [redacted: github] then [redacted: stride_token]"
    end

    test "reports a kind once however often it appears" do
      text = "ghp_abcdefghij0123456789 and ghp_zyxwvutsrq9876543210"

      assert {"[redacted: github] and [redacted: github]", [:github]} = Redactor.redact(text)
    end
  end

  describe "redact/1 secret-looking KEY=value arguments" do
    test "replaces the value of a secret-looking key and keeps the key" do
      for {text, expected} <- [
            {"GITHUB_TOKEN=abc mix test", "GITHUB_TOKEN=[redacted: secret_assignment] mix test"},
            {"export DB_PASSWORD=pw1 && mix ecto.migrate",
             "export DB_PASSWORD=[redacted: secret_assignment] && mix ecto.migrate"},
            {"api_key=xyz ./run", "api_key=[redacted: secret_assignment] ./run"},
            {"tool --password=hunter2", "tool --password=[redacted: secret_assignment]"},
            {~s(MY_SECRET="two words" go), "MY_SECRET=[redacted: secret_assignment] go"},
            {"AWS_ACCESS_KEY=k PRIVATE_KEY=p",
             "AWS_ACCESS_KEY=[redacted: secret_assignment] PRIVATE_KEY=[redacted: secret_assignment]"},
            {"passwd=x", "passwd=[redacted: secret_assignment]"}
          ] do
        assert Redactor.redact(text) == {expected, [:secret_assignment]}
      end
    end

    test "a long run of key characters before a secret key still redacts it" do
      run = String.duplicate("a-", 50_000)

      for text <- [run <> " TOKEN=abc", run <> "TOKEN=abc", run <> "=x API_KEY=abc"] do
        {clean, kinds} = Redactor.redact(text)

        assert kinds == [:secret_assignment]
        refute clean =~ "abc"
      end
    end

    test "a secret key nested inside another key's value is still redacted" do
      for {text, expected} <- [
            {"docker run --env=API_KEY=abc img",
             "docker run --env=API_KEY=[redacted: secret_assignment] img"},
            {"FOO=TOKEN=abc", "FOO=TOKEN=[redacted: secret_assignment]"},
            {"TOKEN=foo=bar", "TOKEN=[redacted: secret_assignment]"},
            {"TOKEN=abc== next", "TOKEN=[redacted: secret_assignment] next"}
          ] do
        assert Redactor.redact(text) == {expected, [:secret_assignment]}
      end
    end

    test "an unbalanced quote runs to the end and is redacted" do
      assert Redactor.redact(~s(export DB_PASSWORD="hunter2 && go)) ==
               {"export DB_PASSWORD=[redacted: secret_assignment]", [:secret_assignment]}

      assert Redactor.redact("API_KEY='abc") ==
               {"API_KEY=[redacted: secret_assignment]", [:secret_assignment]}
    end

    test "a secret value that runs on past a credential shape loses the rest too" do
      text = "PASSWORD=ghp_abcdefghij0123456789-rest-of-it go"

      assert Redactor.redact(text) ==
               {"PASSWORD=[redacted: secret_assignment] go", [:github, :secret_assignment]}
    end

    test "a key without a secret word keeps its value" do
      assert Redactor.redact("MIX_ENV=test FOO-BAR=baz") == {"MIX_ENV=test FOO-BAR=baz", []}
    end

    test "leaves an empty value alone" do
      assert Redactor.redact("PASSWORD= mix test") == {"PASSWORD= mix test", []}
      assert Redactor.redact(~s(TOKEN="" run)) == {~s(TOKEN="" run), []}
    end

    test "does not redact a value a credential shape already redacted" do
      text = "GITHUB_TOKEN=ghp_abcdefghij0123456789 git push"

      assert Redactor.redact(text) == {"GITHUB_TOKEN=[redacted: github] git push", [:github]}

      assert {~s(password="[redacted: assignment]"), [:assignment]} =
               Redactor.redact(~s(password="hunter2AndThenSomeLongOpaqueValue"))
    end

    test "leaves ordinary commands unchanged with no kinds" do
      for command <- [
            "mix credo --strict",
            "mix test --max-failures 5",
            "MIX_ENV=test mix format --check-formatted",
            "git push origin main",
            "bash test/partitioned_test.sh --warnings-as-errors"
          ] do
        assert Redactor.redact(command) == {command, []}
      end
    end
  end

  describe "redact/1 control characters" do
    test "strips ANSI escapes and control characters but keeps newline and tab" do
      text =
        "\e[31mfailed\e[0m\r\n\tline\u0000two\u007F\e]0;title\a end \u0085x\u202Eevil"

      assert Redactor.redact(text) == {"failed\n\tlinetwo end xevil", []}
    end

    test "strips zero-width, Arabic letter mark and separator characters" do
      text = "a\u200Bb\u200Cc\u200Dd\u2060e\uFEFFf\u061Cg\u2028h\u2029i"

      assert Redactor.redact(text) == {"abcdefghi", []}

      invisible = "j\u00ADk\u034Fl\u180Em\u2062n\uFE0Fo\u{E0041}p"

      assert Redactor.redact(invisible) == {"jklmnop", []}
    end

    test "a zero-width character inside a token cannot hide the token" do
      assert {"[redacted: github]", [:github]} =
               Redactor.redact("ghp_\u200Babcdefghij0123456789")
    end

    test "text made only of control characters comes back empty" do
      assert Redactor.redact("\e[0m\r\u0001\u0007\u001B") == {"", []}
    end

    test "an escape between a label and its token cannot hide the token" do
      assert {"[redacted: github]", [:github]} =
               Redactor.redact("ghp_\e[0mabcdefghij0123456789")
    end
  end

  describe "redact/1 200-character cap" do
    test "caps plain text at 200 characters" do
      {clean, []} = "a" |> String.duplicate(300) |> Redactor.redact()

      assert String.length(clean) == 200
    end

    test "a 200-character command that grows past the cap after redaction never ends inside a marker" do
      command = String.duplicate("a", 190) <> " TOKEN=xyz"
      assert String.length(command) == 200

      {clean, kinds} = Redactor.redact(command)

      assert kinds == [:secret_assignment]
      assert String.length(clean) <= 200
      refute clean =~ ~r/\[[^\]]*\z/
      refute clean =~ "xyz"
    end

    test "a marker that fits is kept whole and one that does not is dropped whole" do
      fits =
        String.duplicate("a", 170) <> " ghp_abcdefghij0123456789 " <> String.duplicate("b", 50)

      {clean, [:github]} = Redactor.redact(fits)

      assert String.length(clean) == 200
      assert clean =~ "[redacted: github]"

      dropped = String.duplicate("a", 195) <> " ghp_abcdefghij0123456789"
      {clean, [:github]} = Redactor.redact(dropped)

      assert clean == String.duplicate("a", 195) <> " "
      refute clean =~ "ghp_"
    end

    test "redacts before it caps, so a long token is never cut in half" do
      token = "stride_dev_" <> String.duplicate("A", 250)

      assert Redactor.redact("x " <> token) == {"x [redacted: stride_token]", [:stride_token]}

      # Cut first, the token would end at the cap as `stride_de`, too short to
      # match its shape, and that first part would leak.
      filler = String.duplicate("a", 190)
      straddling = filler <> " stride_dev_" <> String.duplicate("A", 40)

      assert Redactor.redact(straddling) == {filler <> " ", [:stride_token]}
    end

    test "counts code points, so combining marks cannot stretch the result" do
      text = "a" <> String.duplicate("\u0301", 400)
      assert String.length(text) == 1

      {clean, []} = Redactor.redact(text)

      assert clean |> String.codepoints() |> length() == 200
    end
  end

  describe "redact/1 nil, empty and invalid input" do
    test "returns nil and empty text unchanged with no kinds" do
      assert Redactor.redact(nil) == {nil, []}
      assert Redactor.redact("") == {"", []}
    end

    test "handles invalid UTF-8 bytes without raising" do
      {clean, []} = Redactor.redact(<<"echo ", 0xFF, 0xFE, "done">>)

      assert String.valid?(clean)
      assert clean == "echo done"

      {clean, [:github]} = Redactor.redact(<<"ghp_abcdefghij", 0xC3, "0123456789">>)
      assert clean == "[redacted: github]"
    end
  end

  describe "audit/2" do
    setup do
      attach_telemetry([
        [:kanban, :audit, :agent_activity_credential_redacted],
        [:kanban, :agent_activity, :redacted]
      ])

      :ok
    end

    test "raises the credential audit event with task id and kind only" do
      {_clean, kinds} =
        Redactor.redact(
          "curl -H \"Authorization: Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9abcdef\" TOKEN=x"
        )

      assert kinds == [:bearer, :secret_assignment]
      assert Redactor.audit(42, kinds) == :ok

      assert_receive {:telemetry_event, [:kanban, :audit, :agent_activity_credential_redacted],
                      %{count: 1}, metadata}

      assert Map.keys(metadata) |> Enum.sort() == [:kind, :task_id]
      assert metadata == %{task_id: 42, kind: "bearer,secret_assignment"}
      refute_receive {:telemetry_event, [:kanban, :audit, _], _, _}

      assert_receive {:telemetry_event, [:kanban, :agent_activity, :redacted], %{count: 1},
                      %{kind: :bearer}}

      assert_receive {:telemetry_event, [:kanban, :agent_activity, :redacted], %{count: 1},
                      %{kind: :secret_assignment}}

      [event] = AuditLog.list_events(action: "agent_activity_credential_redacted")
      refute inspect(event) =~ "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9abcdef"
    end

    test "emits nothing when nothing was redacted" do
      assert Redactor.audit(42, []) == :ok

      refute_receive {:telemetry_event, _, _, _}
    end

    test "drops kinds outside the fixed set" do
      assert Redactor.audit(42, [:not_a_kind]) == :ok
      refute_receive {:telemetry_event, _, _, _}

      assert Redactor.audit(42, [:not_a_kind, :github, :github]) == :ok

      assert_receive {:telemetry_event, [:kanban, :audit, :agent_activity_credential_redacted], _,
                      %{kind: "github"}}

      assert_receive {:telemetry_event, [:kanban, :agent_activity, :redacted], %{count: 1},
                      %{kind: :github}}

      refute_receive {:telemetry_event, [:kanban, :agent_activity, :redacted], _, _}
    end

    test "kinds/0 is the shape kinds followed by :secret_assignment" do
      assert Redactor.kinds() == Kanban.Tasks.CredentialShapes.kinds() ++ [:secret_assignment]
    end
  end

  describe "telemetry catalog" do
    test "declares agent_activity redacted with metrics and persist" do
      entry =
        Enum.find(
          Kanban.Telemetry.Catalog.events(),
          &(&1.name == [:kanban, :agent_activity, :redacted])
        )

      assert entry.measurements == [:count]
      assert entry.metadata == [:kind]
      assert entry.metrics == [sum: :count]
      assert entry.persist == false
      assert entry.tags == [:kind]
    end
  end
end
