defmodule AuthmkOAuthProvider.CLITest do
  # Captures standard error, which is global: not async.
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias AuthmkOAuthProvider.{CLI, Realms}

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
