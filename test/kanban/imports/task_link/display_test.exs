defmodule Kanban.Imports.TaskLink.DisplayTest do
  use ExUnit.Case, async: true

  alias Kanban.Imports.TaskLink
  alias Kanban.Imports.TaskLink.Display

  @r Display.redacted()

  describe "scrub/1" do
    test "drops account id and email keys in any spelling, at any depth" do
      value = %{
        "accountId" => "x",
        "AccountID" => "x",
        "email" => "x",
        "Email-Address" => "x",
        "people" => [%{"emailAddress" => "x", "account_id" => "x", "displayName" => "Ana"}],
        "kept" => 1
      }

      assert Display.scrub(value) == %{"people" => [%{"displayName" => "Ana"}], "kept" => 1}
    end

    test "turns keys into strings and keeps numbers, booleans and nil" do
      assert Display.scrub(%{:points => 3, 7 => true, "none" => nil, "ratio" => 0.5}) ==
               %{"points" => 3, "7" => true, "none" => nil, "ratio" => 0.5}
    end

    test "decodes a Base64-stored string, drops NUL bytes and invalid UTF-8, and redacts it" do
      nul = %{"base64" => Base.encode64("ask ana@acme.test\0 now")}
      invalid = %{"base64" => Base.encode64(<<"cc ben@acme.test ", 255>>)}

      assert Display.scrub(%{"refused" => %{"description" => nul, "title" => invalid}}) ==
               %{"refused" => %{"description" => "ask #{@r} now", "title" => "cc #{@r} "}}

      assert Display.scrub(%{"environment" => %{"base64" => "not base64!"}}) ==
               %{"environment" => @r}
    end

    test "hides a byte list, which can spell an address in decimal" do
      bytes = inspect([<<"ana@acme.test", 255>>])

      refute Display.redact(bytes) =~ "97, 110, 97"
      assert Display.redact(bytes) == "[#{@r}]"
    end

    test "redacts personal data inside keys as well as values" do
      assert Display.scrub(%{"ana@acme.test" => ["ben@acme.test"]}) == %{@r => [@r]}
    end
  end

  describe "redact/1" do
    test "replaces email addresses, plain and percent-encoded" do
      assert Display.redact("mail ana.silva+jira@acme.co.uk now") == "mail #{@r} now"
      assert Display.redact("to=ana%40acme.test") == "to=#{@r}"
    end

    test "replaces mentions and account ids in both Jira formats" do
      assert Display.redact("cc [~accountid:557058:f58131cb-b67d-43c7-b30d-6b58d40bd077].") ==
               "cc #{@r}."

      assert Display.redact("by 557058:f58131cb-b67d-43c7-b30d-6b58d40bd077") == "by #{@r}"
      assert Display.redact("by 5b10ac8d82e05b22cc7d4ef5") == "by #{@r}"
      assert Display.redact("accountid:abc123 said") == "#{@r} said"
    end

    test "replaces Service Management customer account ids, plain and encoded" do
      id = "qm:3f1a2b3c-4d5e-4f60-8a7b-9c0d1e2f3a4b:0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d"

      assert Display.redact("from #{id} to") == "from #{@r} to"
      assert id |> String.replace(":", "%3A") |> Display.redact() == @r
    end

    test "replaces an account id held as a mention node's attrs id" do
      mention = %{
        "type" => "mention",
        "attrs" => %{"id" => "557058:f58131cb-b67d-43c7-b30d-6b58d40bd077", "text" => "@Ana"}
      }

      assert Display.scrub(%{"environment" => [mention]}) ==
               %{"environment" => [%{mention | "attrs" => %{"id" => @r, "text" => "@Ana"}}]}
    end

    test "keeps the accountId parameter name of a self URL and hides its value" do
      assert Display.redact(
               "https://acme.atlassian.net/rest/api/3/user?accountId=557058%3Aabc&x=1"
             ) ==
               "https://acme.atlassian.net/rest/api/3/user?accountId=#{@r}&x=1"
    end

    test "redacts an email beside a very long word run in linear time" do
      run = String.duplicate("a", 50_000)
      text = run <> " " <> run <> "@" <> " ana@acme.test"

      {micros, result} = :timer.tc(fn -> Display.redact(text) end)

      assert String.ends_with?(result, " " <> @r)
      assert micros < 1_000_000
    end

    test "leaves ordinary text, hashes and issue keys alone" do
      sha = "3f786850e387550fdab836ed7e6dc881de23001b"
      text = "PAY-88 fixed in #{sha} on 2026-03-14, 24 points"

      assert Display.redact(text) == text
    end
  end

  describe "browse_url/1" do
    test "builds the issue page from a Jira Cloud site and key" do
      link = %TaskLink{source_site: "https://acme.atlassian.net", key: "PAY-88"}

      assert Display.browse_url(link) == "https://acme.atlassian.net/browse/PAY-88"
    end

    test "returns nil for any other site or key" do
      for {site, key} <- [
            {"http://acme.atlassian.net", "PAY-88"},
            {"https://acme.example.com", "PAY-88"},
            {"https://acme.atlassian.net/evil", "PAY-88"},
            {"javascript:alert(1)//acme.atlassian.net", "PAY-88"},
            {"https://acme.atlassian.net", "pay-88"},
            {"https://acme.atlassian.net", "PAY-88/../x"},
            {"https://acme.atlassian.net", nil},
            {nil, "PAY-88"}
          ] do
        assert Display.browse_url(%TaskLink{source_site: site, key: key}) == nil,
               "#{inspect(site)} #{inspect(key)}"
      end
    end
  end

  describe "file_url/2" do
    test "builds the file's address from a Jira Cloud site and id" do
      link = %TaskLink{source_site: "https://acme.atlassian.net"}

      assert Display.file_url(link, "10019") ==
               "https://acme.atlassian.net/rest/api/3/attachment/content/10019"
    end

    test "returns nil for any other site or id" do
      for {site, id} <- [
            {"http://acme.atlassian.net", "1"},
            {"https://acme.example.com", "1"},
            {"javascript:alert(1)//acme.atlassian.net", "1"},
            {nil, "1"},
            {"https://acme.atlassian.net", "1/../../x"},
            {"https://acme.atlassian.net", "1\n"},
            {"https://acme.atlassian.net", String.duplicate("1", 20)},
            {"https://acme.atlassian.net", ""},
            {"https://acme.atlassian.net", nil}
          ] do
        assert Display.file_url(%TaskLink{source_site: site}, id) == nil,
               "#{inspect(site)} #{inspect(id)}"
      end
    end
  end
end
