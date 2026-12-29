defmodule Kanban.AgentActivity.Redactor.CommandFlagsTest do
  @moduledoc """
  Unit tests for `Kanban.AgentActivity.Redactor.CommandFlags` (D593): secrets a
  command passes as arguments of their own. Every secret here is made up.
  """

  use ExUnit.Case, async: true

  alias Kanban.AgentActivity.Redactor.CommandFlags

  doctest CommandFlags

  @flag "[redacted: password_flag]"
  @user "[redacted: user_option]"

  # Each command with its clean form, as one test per row.
  for {name, command, clean} <- [
        {"a long password flag", "dump --password hunter2 db", "dump --password #{@flag} db"},
        {"a token flag", "deploy --auth-token hunter2", "deploy --auth-token #{@flag}"},
        {"an API key flag", "deploy --api-key hunter2", "deploy --api-key #{@flag}"},
        {"a one-dash flag", "keytool -storepass hunter2 -v", "keytool -storepass #{@flag} -v"},
        {"openssl's -passin", "openssl rsa -passin pass:x", "openssl rsa -passin #{@flag}"},
        {"a quoted value with spaces", "dump --password 'hun ter2' db",
         "dump --password #{@flag} db"},
        {"a value glued from two quoted parts", ~s(dump --password "hun"'ter 2' db),
         "dump --password #{@flag} db"},
        {"a value with an escaped space", "dump --password hun\\ ter2 db",
         "dump --password #{@flag} db"},
        {"a value on the next line", "dump --password \\\nhunter2 db",
         "dump --password \\\n#{@flag} db"},
        {"mysql's attached -p", "mysql -u root -phunter2 db", "mysql -u root -p#{@flag} db"},
        {"a tool given by its path", "/usr/bin/mysqldump -phunter2",
         "/usr/bin/mysqldump -p#{@flag}"},
        {"a tool after another command", "sudo docker exec db mysql -phunter2",
         "sudo docker exec db mysql -p#{@flag}"},
        {"a tool run in a container named after it", "docker exec -it mysql mysql -phunter2",
         "docker exec -it mysql mysql -p#{@flag}"},
        {"a flag in quotes with its value", ~s(mysql "-phunter2" db), ~s(mysql "-p#{@flag}" db)},
        {"a flag in quotes before its value", ~s(sshpass "-p" 'hunter2' ssh h),
         ~s(sshpass "-p" #{@flag} ssh h)},
        {"a user option in quotes", ~s(curl "-ubob:hunter2" h), ~s(curl "-ubob:#{@user}" h)},
        {"a flag in escaped quotes", ~S(bash -c "mysql \"-phunter2\""),
         ~s(bash -c "mysql \\"-p#{@flag}\\"")},
        {"a value joined over two lines", "dump --password hun\\\nter2 db",
         "dump --password #{@flag} db"},
        {"openssl's -pass", "openssl enc -pass pass:x", "openssl enc -pass #{@flag}"},
        {"sshpass -p", "sshpass -p hunter2 ssh host", "sshpass -p #{@flag} ssh host"},
        {"sshpass -p attached", "sshpass -phunter2 ssh host", "sshpass -p#{@flag} ssh host"},
        {"redis-cli -a", "redis-cli -a hunter2 ping", "redis-cli -a #{@flag} ping"},
        {"docker login -p", "docker login -u bob -p hunter2 host",
         "docker login -u bob -p #{@flag} host"},
        {"curl -u", "curl -u bob:hunter2 host", "curl -u bob:#{@user} host"},
        {"curl -u attached", "curl -ubob:hunter2 host", "curl -ubob:#{@user} host"},
        {"curl -u among other flags", "curl -sSu 'bob:hun ter2' host",
         "curl -sSu 'bob:#{@user}' host"},
        {"curl --user", "curl --user bob:hunter2 host", "curl --user bob:#{@user} host"},
        {"curl --user=", ~s(curl --user="bob:hunter2" host), ~s(curl --user="bob:#{@user}" host)},
        {"curl --proxy-user", "curl --proxy-user bob:hunter2 host",
         "curl --proxy-user bob:#{@user} host"},
        {"curl -u with a token and no password", "curl -u abcdefgh12345678: host",
         "curl -u #{@user} host"},
        {"HTTPie -a", "http -a bob:hunter2 host", "http -a bob:#{@user} host"},
        {"a command in double quotes", ~s(bash -c "mysql -phunter2 db" x),
         ~s(bash -c "mysql -p#{@flag} db" x)},
        {"a command in single quotes", ~s(bash -c 'dump --password "hun ter2" db'),
         "bash -c 'dump --password #{@flag} db'"},
        {"escaped quotes inside a command", ~S(sh -c "dump --password \"hun ter2\" db"),
         ~s(sh -c "dump --password #{@flag} db")},
        {"a command after a pipe", "echo x | sshpass -p hunter2 ssh h",
         "echo x | sshpass -p #{@flag} ssh h"},
        {"a flag after an apostrophe", "don't run dump --password hunter2",
         "don't run dump --password #{@flag}"}
      ] do
    test "redacts #{name}" do
      kind = if unquote(clean) =~ @user, do: :user_option, else: :password_flag

      assert CommandFlags.redact(unquote(command)) == {unquote(clean), [kind]}
      assert CommandFlags.redact(unquote(clean)) == {unquote(clean), []}
    end
  end

  for command <- [
        "docker run -p 80:80 web",
        "docker run --name mongo -p 27017:27017 mongo",
        "docker run --name db mongo -p 127.0.0.1:27017:27017/tcp",
        "docker run --name mysql -p3306:3306 mysql",
        "docker run --name curl -u 1000:1000 img",
        "docker exec mongo mkdir -p /data/db",
        "docker compose exec mysql ls -plah",
        "docker compose run login -p 80:80",
        "sshpass -e ssh -p 2222 u@h",
        "sshpass -e rsync -e \"ssh -p 2222\" a b",
        "ansible --ask-pass host",
        "ffmpeg -pass 1 -i a",
        "deploy --revoke-token t1 --show-token reports",
        "generate --eos-token 5",
        "awk '{print $1}' f",
        "echo $(date) $HOME ${X}",
        "mix test --only x\\\n  --seed 0",
        "docker login -u bob --password-stdin r.example.test",
        "docker build --secret id=npm,src=.npmrc .",
        "psql -h host -p 5432",
        "ssh -p 2222 host",
        "mkdir -p a/b",
        "mysql -p db",
        "mysql -p db; ls -phidden",
        "curl -o out.txt -u bob host",
        "curl -u bob: host",
        "curl -u bob:none host",
        "dump --password --verbose db",
        "dump --password $(cat file)",
        "dump --password '' db",
        "psql --no-password db",
        "deploy --bypass now --compass north",
        "the --password flag is missing",
        "git commit -m \"Fix the --password flag\"",
        "tar -xzf a.tgz && ls -la 'my dir'"
      ] do
    test "leaves #{command} unchanged" do
      assert CommandFlags.redact(unquote(command)) == {unquote(command), []}
    end
  end

  test "names both kinds in one command" do
    assert {_clean, [:password_flag, :user_option]} =
             CommandFlags.redact("curl -u a:b host && dump --password hunter2")
  end
end
