defmodule AuthmkOAuthProvider.CLITest do
  # Captures standard error, which is global: not async.
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias AuthmkOAuthProvider.{CLI, Clients, Realms}

  @moduletag :tmp_dir
  @secret String.duplicate("s", 64)

  defp write_config(dir, extra \\ "") do
    path = Path.join(dir, "config.toml")

    File.write!(path, """
    [server]
    secret_key_base = "#{@secret}"

    [database]
    path = "data/app.db"
    #{extra}
    """)

    path
  end

  defp run(argv) do
    parent = self()

    stdout =
      capture_io(fn ->
        stderr = capture_io(:stderr, fn -> send(parent, {:status, CLI.run(argv)}) end)
        send(parent, {:stderr, stderr})
      end)

    assert_received {:status, status}
    assert_received {:stderr, stderr}
    {status, stdout, stderr}
  end

  test "config check accepts a valid file and names the problems in an invalid one", %{
    tmp_dir: dir
  } do
    path = write_config(dir)
    assert {0, "#{path}: OK\n", ""} == run(["config", "check", path])
    assert {0, "#{path}: OK\n", ""} == run(["--config", path, "config", "check"])

    bad = Path.join(dir, "bad.toml")
    File.write!(bad, "[http]\nport = 0\n")
    assert {1, "", stderr} = run(["config", "check", bad])
    assert stderr =~ "#{bad}: invalid"
    assert stderr =~ "  http.port: expected an integer from 1 to 65535, got 0"
    assert stderr =~ "  server.secret_key_base: is required"
  end

  test "config show prints the config without secrets", %{tmp_dir: dir} do
    path = write_config(dir)
    assert {0, stdout, ""} = run(["config", "show", path])
    assert stdout =~ "[server]\n"
    assert stdout =~ ~s(secret_key_base = "<redacted>")
    refute stdout =~ @secret
    assert stdout =~ ~s(path = "#{Path.join(dir, "data/app.db")}")
  end

  test "migrate creates and migrates the database", %{tmp_dir: dir} do
    path = write_config(dir)
    assert {0, stdout, ""} = run(["--config", path, "migrate"])
    assert stdout =~ "database migrated"
    assert File.exists?(Path.join(dir, "data/app.db"))
  end

  test "admin create makes an admin of the master realm", %{tmp_dir: dir} do
    path = write_config(dir)
    password_file = Path.join(dir, "password")
    File.write!(password_file, "an admin password\n")

    args = ["--config", path, "admin", "create", "root@example.com"]

    assert {0, "root@example.com: admin of the master realm (created)\n", ""} =
             run(args ++ ["--username", "root", "--password-file", password_file])

    master = Realms.get_by_name("master")
    user = Authmk.Testing.get_user_by(AuthmkOAuthProvider.Auth, email: "root@example.com")
    assert user.role == "admin"
    assert user.username == "root"
    assert Realms.Members.get(master, user.id).role == "owner"

    # Again: nothing changes.
    assert {0, "root@example.com: admin of the master realm (unchanged)\n", ""} =
             run(args ++ ["--password-file", password_file])

    assert {1, "", "admin create failed: " <> _} =
             run([
               "--config",
               path,
               "admin",
               "create",
               "not-an-email",
               "--password-file",
               password_file
             ])

    assert {1, "", "admin create failed: cannot read" <> _} =
             run(args ++ ["--password-file", Path.join(dir, "missing")])

    assert {2, "", "unknown command: admin create" <> _} = run(args ++ ["--bogus"])
  end

  test "realms, members, and clients", %{tmp_dir: dir} do
    path = write_config(dir)
    password_file = Path.join(dir, "password")
    File.write!(password_file, "an admin password\n")
    config = ["--config", path]

    assert {0, "realm acme created\n", ""} =
             run(config ++ ["realm", "create", "acme", "--display-name", "Acme Corp"])

    assert {1, "", "realm create failed: name has already been taken\n"} =
             run(config ++ ["realm", "create", "acme"])

    assert {0, list, ""} = run(config ++ ["realm", "list"])
    assert list =~ "acme\tenabled\tAcme Corp\n"
    assert list =~ "master\tenabled"

    {0, _out, ""} =
      run(config ++ ["admin", "create", "root@example.com", "--password-file", password_file])

    assert {0, "root@example.com: member of acme\n", ""} =
             run(config ++ ["member", "add", "acme", "root@example.com"])

    assert {1, "", "no user with the email nobody@example.com\n"} =
             run(config ++ ["member", "add", "acme", "nobody@example.com"])

    assert {1, "", "no realm named initech\n"} = run(config ++ ["client", "list", "initech"])

    assert {0, created, ""} =
             run(
               config ++
                 [
                   "client",
                   "create",
                   "acme",
                   "grafana-web",
                   "--name",
                   "Grafana",
                   "--redirect-uri",
                   "https://grafana.test/login/generic_oauth",
                   "--redirect-uri",
                   "https://grafana.test/other",
                   "--web-origin",
                   "+"
                 ]
             )

    assert ["client grafana-web created in realm acme", "secret: " <> secret, ""] =
             String.split(created, "\n")

    client = Clients.get(Realms.get_by_name("acme"), "grafana-web")
    assert length(client.redirect_uris) == 2
    assert client.web_origins == ["+"]

    assert {0, "client spa-portal created in realm acme\n", ""} =
             run(
               config ++
                 [
                   "client",
                   "create",
                   "acme",
                   "spa-portal",
                   "--public",
                   "--redirect-uri",
                   "http://localhost:5173/cb"
                 ]
             )

    assert {1, "", "client create failed: " <> _} =
             run(
               config ++
                 ["client", "create", "acme", "bad-client", "--redirect-uri", "http://x.test"]
             )

    assert {0, listed, ""} = run(config ++ ["client", "list", "acme"])
    assert listed =~ "grafana-web\tconfidential\tenabled\tGrafana\n"
    assert listed =~ "spa-portal\tpublic\tenabled"

    assert {0, "secret: " <> rotated, ""} =
             run(config ++ ["client", "rotate-secret", "acme", "grafana-web"])

    refute String.trim(rotated) == secret
    assert {1, "", _} = run(config ++ ["client", "rotate-secret", "acme", "spa-portal"])

    assert {1, "", "no client nope-nope" <> _} =
             run(config ++ ["client", "delete", "acme", "nope-nope"])

    assert {0, "client spa-portal deleted\n", ""} =
             run(config ++ ["client", "delete", "acme", "spa-portal"])

    assert {2, "", _} = run(config ++ ["client", "create", "acme", "x-client", "--bogus"])
    assert {2, "", _} = run(config ++ ["realm", "create", "x", "--bogus"])
  end

  test "health reports a server that is not running", %{tmp_dir: dir} do
    path = write_config(dir, "\n[management]\nport = 1\n")
    assert {1, "", stderr} = run(["--config", path, "health"])
    assert stderr =~ "cannot reach http://127.0.0.1:1/health/ready"

    path = write_config(dir, "\n[management]\nenabled = false\n")
    assert {1, "", "the management listener is off" <> _} = run(["--config", path, "health"])
  end

  test "version, help, and unknown commands" do
    assert {0, "authmk_oauth_provider " <> _, ""} = run(["version"])
    assert {0, "Usage: " <> _, ""} = run(["help"])
    assert {2, "", "unknown command: frobnicate" <> _} = run(["frobnicate"])
  end
end
