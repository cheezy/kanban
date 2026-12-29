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
            "bash test/partitioned_test.sh --warnings-as-errors",
            "docker run -p 80:80 -v /a:/b --name web img",
            "ssh -p 2222 git@example.test ls",
            "curl -sS -H 'Accept: text/html' http://localhost:4000/a@b",
            "PWD=/home/me OLDPWD=/tmp BYPASS=1 COMPASS=n go",
            "run --env=PWD=/home/me --env=OLDPWD=/tmp",
            "npm run password:reset",
            "mix phx.gen.schema User users hashed_password:string",
            "grep -rn \"password:\" lib test",
            "rg 'token:' lib/a1.ex",
            "echo à Å é",
            "docker run -v db_password:/run/secrets/db_password app",
            "git commit -m \"authorization: add role checks\"",
            "grep 'PASSWORD=' lib 'a b'",
            "docker build --secret id=npm,src=.npmrc ."
          ] do
        assert Redactor.redact(command) == {command, []}
      end
    end
  end

  describe "redact/1 in the ways commands write secrets (D593)" do
    @authorization "[redacted: authorization]"
    @label "[redacted: secret_label]"

    test "redacts a password flag followed by a space" do
      assert Redactor.redact("dump --password hunter2 db") ==
               {"dump --password [redacted: password_flag] db", [:password_flag]}
    end

    test "redacts the user and password flag of curl" do
      assert Redactor.redact("curl -u bob:hunter2 https://example.test") ==
               {"curl -u bob:[redacted: user_option] https://example.test", [:user_option]}
    end

    for {name, text, clean} <- [
          {"Basic", "curl -H 'Authorization: Basic YTpi' h",
           "curl -H 'Authorization: Basic #{@authorization}' h"},
          {"token", ~s(curl -H "Authorization: token ab1" h),
           ~s(curl -H "Authorization: token #{@authorization}" h)},
          {"short bearer", ~s(curl -H "Authorization: Bearer ab1" h),
           ~s(curl -H "Authorization: Bearer #{@authorization}" h)},
          {"schemeless", ~s(curl -H "Proxy-Authorization: abc" h),
           ~s(curl -H "Proxy-Authorization: #{@authorization}" h)},
          {"JSON", ~s({"Authorization": "Basic YTpi"}),
           ~s({"Authorization": "Basic #{@authorization}"})},
          {"unquoted", "curl -H Authorization:\\ Bearer\\ ab1 h",
           "curl -H Authorization:\\ Bearer\\ #{@authorization} h"},
          {"unquoted, with no scheme", "curl -H Authorization:abc123def h",
           "curl -H Authorization:#{@authorization} h"},
          {"bare bearer", "sent Bearer ab12 to it", "sent Bearer #{@authorization} to it"}
        ] do
      test "redacts Basic and token authorization headers and a short bearer value: #{name}" do
        assert Redactor.redact(unquote(text)) == {unquote(clean), [:authorization]}
        assert Redactor.redact(unquote(clean)) == {unquote(clean), []}
      end
    end

    test "leaves an empty authorization header and a sentence about one alone" do
      for text <- [
            ~s(curl -H "Authorization: Bearer " h),
            "authorization: basic checks failed",
            "authorization: required",
            "Authorization: The header is missing",
            "authorization: 401 returned",
            "bearer tokens are never logged"
          ] do
        assert Redactor.redact(text) == {text, []}
      end
    end

    for {name, url, clean} <- [
          {"redacts a database URL password shorter than 12 characters", "postgres://app:pw@db/x",
           "postgres://[redacted: url_userinfo]@db/x"},
          {"redacts a URL that carries a token as its user", "https://abcdefgh12345678@host/a",
           "https://[redacted: url_userinfo]@host/a"},
          {"redacts a URL password that contains a slash", "postgres://app:p/w@db/x",
           "postgres://[redacted: url_userinfo]@db/x"}
        ] do
      test name do
        assert Redactor.redact(unquote(url)) == {unquote(clean), [:url_userinfo]}
      end
    end

    test "redacts names ending in PASS, PWD and CREDENTIALS" do
      for name <- ~w(DB_PASS PGPASS APP_PWD AWS_CREDENTIALS --db-pass Pwd_Old_pwd KEY_PASSPHRASE) do
        assert Redactor.redact("#{name}=x go") ==
                 {"#{name}=[redacted: secret_assignment] go", [:secret_assignment]}
      end
    end

    test "redacts a value with an escaped space, and one glued from quoted parts" do
      for text <- ["TOKEN=ab\\ cd go", ~s(TOKEN="ab"'cd ef' go)] do
        assert Redactor.redact(text) ==
                 {"TOKEN=[redacted: secret_assignment] go", [:secret_assignment]}
      end
    end

    test "redacts a password inside JSON, whatever its length" do
      long = String.duplicate("a1", 40)

      for {text, clean, kind} <- [
            {~s({"password":"x","a":1}), ~s({"password":"#{@label}","a":1}), :secret_label},
            {~S({\"password\": \"x\"}), ~s({\\"password\\": \\"#{@label}\\"}), :secret_label},
            {~s({"db_password" : "a b"}), ~s({"db_password" : "#{@label}"}), :secret_label},
            {~s({"token":"x","max_tokens":5}), ~s({"token":"#{@label}","max_tokens":5}),
             :secret_label},
            {~s({"password":"#{long}"}), ~s({"password":"#{@label}"}), :secret_label},
            {~s({"password":null}), ~s({"password":null}), nil}
          ] do
        assert Redactor.redact(text) == {clean, List.wrap(kind)}
      end
    end

    test "redacts a short value after a password label" do
      for {text, clean} <- [
            {"password:hunter2", "password:#{@label}"},
            {"password: x", "password: #{@label}"},
            {"db_pass: x go", "db_pass: #{@label} go"},
            {"curl -H 'X-Api-Key: abcd' h", "curl -H 'X-Api-Key: #{@label}' h"},
            {"token: ab1", "token: #{@label}"}
          ] do
        assert Redactor.redact(text) == {clean, [:secret_label]}
        assert Redactor.redact(clean) == {clean, []}
      end
    end

    test "leaves plain text that only talks about credentials unchanged" do
      for text <- [
            "The api_key and access token fields are covered by the password reset flow.",
            "password: required",
            "no token: skipping review",
            "token: missing",
            "docs only, the --password flag is described"
          ] do
        assert Redactor.redact(text) == {text, []}
      end
    end

    test "keeps an empty password assignment as it is" do
      for text <- ["DB_PASS= go", "DB_PASS='' go", "password: ", ~s({"password":""})] do
        assert Redactor.redact(text) == {text, []}
      end
    end

    test "redacts a secret that starts before and ends after character 200" do
      secret = String.duplicate("s3cr3t", 10)

      for {start, room} <- [{"dump --password ", 150}, {"curl -u bob:", 150}, {"DB_PASS=", 150}] do
        filler = String.duplicate("a", room)
        {clean, [_kind]} = Redactor.redact("#{filler} #{start}#{secret} end")

        assert String.length(clean) <= 200
        refute clean =~ "s3"
      end
    end

    @assignment "[redacted: secret_assignment]"

    # Found by an exploratory session: quoting that hid the secret's end.
    for {name, text, clean} <- [
          {"a variable in a quoted option", ~s(run --env="DB_PASS=x" img),
           ~s(run --env="DB_PASS=#{@assignment}" img)},
          {"a variable in another's quotes", ~s(CMD="DB_PASS=x go"),
           ~s(CMD="DB_PASS=#{@assignment} go")},
          {"a database URL's password parameter", ~s(U="postgres://h/d?password=x"),
           ~s(U="postgres://h/d?password=#{@assignment}")},
          {"a whole assignment in quotes", "docker run -e 'DB_PASS=two words' img",
           "docker run -e 'DB_PASS=#{@assignment}' img"},
          {"an escaped quote in quotes", ~S(MYSQL_PWD="a\"b c" go),
           "MYSQL_PWD=#{@assignment} go"},
          {"an escaped semicolon", ~S(DB_PASS=a\;b go), "DB_PASS=#{@assignment} go"},
          {"an escaped line break", "DB_PASS=a\\\nb go", "DB_PASS=#{@assignment} go"},
          {"a command substitution", "DB_PASS=$(echo x) go", "DB_PASS=#{@assignment} go"},
          {"a variable in a nested command", ~S(ssh h "DB_PASS=\"a b\" go"),
           ~s(ssh h "DB_PASS=#{@assignment} go")},
          {"a quoted value after a label", ~s(password: DB_PASSWORD="x"),
           "password: DB_PASSWORD=#{@assignment}"},
          {"a single-quoted value after a header", "Authorization: API_TOKEN='x'",
           "Authorization: API_TOKEN=#{@assignment}"},
          {"a quoted value after an apostrophe", "can't run PASSWORD='two words' now",
           "can't run PASSWORD=#{@assignment} now"},
          {"a quoted value with an apostrophe after another", ~s(don't run PASSWORD="a'b c" now),
           "don't run PASSWORD=#{@assignment} now"},
          {"two keys in one word", ~s({a:"TOKEN=x",b:"DB_PASS=y"}),
           ~s({a:"TOKEN=#{@assignment}",b:"DB_PASS=#{@assignment}"})},
          {"a value with an accented letter", "DB_PASS=àb go", "DB_PASS=#{@assignment} go"}
        ] do
      test "redacts a variable through #{name}" do
        assert Redactor.redact(unquote(text)) == {unquote(clean), [:secret_assignment]}
        assert Redactor.redact(unquote(clean)) == {unquote(clean), []}
      end
    end

    for {name, text, clean} <- [
          {"escaped twice", ~S({\\\"password\\\":\\\"x\\\"}),
           ~S({\\\"password\\\":\\\") <> "#{@label}" <> ~S(\\\"})},
          {"on the next line", ~s({"password":\n "x"}), ~s({"password":\n "#{@label}"})},
          {"after another label", "error: password: x", "error: password: #{@label}"},
          {"in quotes after a label", ~s(msg: "password: x"), ~s(msg: "password: #{@label}")}
        ] do
      test "redacts a labelled password #{name}" do
        assert Redactor.redact(unquote(text)) == {unquote(clean), [:secret_label]}
        assert Redactor.redact(unquote(clean)) == {unquote(clean), []}
      end
    end

    for {name, text, clean} <- [
          {"in a second quoted string", ~s(curl -H 'Authorization: Basic '"ab1"),
           ~s(curl -H 'Authorization: Basic '"#{@authorization}")},
          {"of a Digest header", ~s(curl -H 'Authorization: Digest username="b", response="x"' h),
           "curl -H 'Authorization: Digest #{@authorization}' h"}
        ] do
      test "redacts the authorization value #{name}" do
        assert Redactor.redact(unquote(text)) == {unquote(clean), [:authorization]}
        assert Redactor.redact(unquote(clean)) == {unquote(clean), []}
      end
    end

    test "redacts a URL password with an accented letter and keeps the text valid" do
      {clean, [:url_userinfo]} = Redactor.redact("psql postgres://app:àb@h/db")

      assert clean == "psql postgres://[redacted: url_userinfo]@h/db"
    end

    test "a label's value joined to a quoted variable is redacted too" do
      for name <- ["password", "Authorization"] do
        {clean, _kinds} = Redactor.redact(name <> ~s(: hunter2,DB_PASSWORD="x"))
        refute clean =~ "hunter2"
        refute clean =~ "x"
      end
    end

    test "a text over 200,000 bytes is cut at a whole word first" do
      word = String.duplicate("é", 60_000)
      long = "TOKEN=" <> String.duplicate("x", 199_000) <> " TOKEN=" <> word

      assert Redactor.redact(long) ==
               {"TOKEN=#{@assignment} ", [:secret_assignment]}
    end

    test "nothing is kept of a text over 200,000 bytes without a gap" do
      text = "TOKEN=" <> String.duplicate("x", 199_960) <> ";https://user:hunter2hunter2hunter2@h"

      assert Redactor.redact(text) == {"…", []}
    end

    # Near matches of each loose pattern, up to just under the length limit. A
    # pattern that backtracks takes seconds for these. The slowest text here
    # takes about 18 million reductions, under half a second on a quiet machine.
    @most_reductions 25_000_000

    for near <- [
          "PRIVATE KEY ",
          "://a:",
          "authorization: basic ",
          ~s("password":),
          ~s("\\a),
          "PASS=\"",
          "a=",
          "authorization:-",
          "'Authorization: digest \\a"
        ] do
      test "stays fast on repeated near matches: #{near}" do
        near = unquote(near)

        text =
          "API_KEY=abc -----BEGIN " <> String.duplicate(near, div(199_000, byte_size(near)))

        _warm = Redactor.redact(near)

        assert {"API_KEY=[redacted: secret_assignment]" <> _rest, _kinds} = Redactor.redact(text)
        assert reductions(text) < @most_reductions
      end
    end

    test "stays fast on five megabytes" do
      text = "API_KEY=abc " <> String.duplicate("PASSWORD= ", 500_000)

      assert reductions(text) < @most_reductions
    end
  end

  # The work the VM counts for this process, regex steps included. Unlike the
  # time taken, it stays the same on a busy machine.
  defp reductions(text) do
    {:reductions, before} = Process.info(self(), :reductions)
    Redactor.redact(text)
    {:reductions, later} = Process.info(self(), :reductions)
    later - before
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

  describe "redact/2" do
    test "cuts to the length it is given, and never inside a marker" do
      text = String.duplicate("a ", 200) <> "PASSWORD=abc"

      assert {clean, [:secret_assignment]} = Redactor.redact(text, 420)
      assert clean == String.duplicate("a ", 200) <> "PASSWORD="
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

    test "kinds/0 is the shape kinds followed by the Redactor's own" do
      own = [:authorization, :secret_assignment, :secret_label, :password_flag, :user_option]
      assert Redactor.kinds() == Kanban.Tasks.CredentialShapes.kinds() ++ own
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
