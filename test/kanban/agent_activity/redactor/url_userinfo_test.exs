defmodule Kanban.AgentActivity.Redactor.UrlUserinfoTest do
  @moduledoc """
  Unit tests for `Kanban.AgentActivity.Redactor.UrlUserinfo` (D593). Every
  secret here is made up.
  """

  use ExUnit.Case, async: true

  alias Kanban.AgentActivity.Redactor.UrlUserinfo

  doctest UrlUserinfo

  @marker "[redacted: url_userinfo]"

  for {name, url, clean} <- [
        {"a short password", "postgres://app:pw@db/x", "postgres://#{@marker}@db/x"},
        {"a password with no user", "redis://:pw@db:6379", "redis://#{@marker}@db:6379"},
        {"a password with an @", "postgres://app:p@ss@db/x", "postgres://#{@marker}@db/x"},
        {"a password with a slash", "postgres://app:p/w@db/x", "postgres://#{@marker}@db/x"},
        {"a database password with digits and then a slash", "postgres://app:123/w@db/x",
         "postgres://#{@marker}@db/x"},
        {"a token as the user", "https://abcdefgh12345678@host/a", "https://#{@marker}@host/a"},
        {"a token as the user and an empty password", "https://abcdefgh12345678:@host",
         "https://#{@marker}@host"},
        {"two URLs in one word", "a://u:p@h,b://u:q@i", "a://#{@marker}@h,b://#{@marker}@i"},
        {"a URL in quotes", ~s(psql "postgres://u:p@h/x" -c 1),
         ~s(psql "postgres://#{@marker}@h/x" -c 1)}
      ] do
    test "redacts #{name}" do
      assert UrlUserinfo.redact(unquote(url)) == unquote(clean)
      assert UrlUserinfo.redact(unquote(clean)) == unquote(clean)
    end
  end

  for url <- [
        "https://example.test/a?b=c#d",
        "http://localhost:4000/users/a@b.test",
        "http://localhost:4000?email=a@b.test",
        "http://host:4873/@scope/pkg",
        "docker://host:5000/img@sha256:1f",
        "redis://host:6379/0",
        "http://[::1]:4000/a@b",
        "https://example.test/a:b@c",
        "ssh://git@host/a.git",
        "https://bob:@host/a",
        "http://host:port/a",
        "a://"
      ] do
    test "leaves #{url} unchanged" do
      assert UrlUserinfo.redact(unquote(url)) == unquote(url)
    end
  end
end
