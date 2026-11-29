defmodule AuthmkOAuthProvider.StandaloneTest do
  # Captures standard error, which is global: not async.
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias AuthmkOAuthProvider.Standalone

  test "is off outside the single binary" do
    assert Standalone.command() == nil
  end

  test "runs the server without arguments, and commands otherwise" do
    assert Standalone.command([]) == :server

    assert {:run, version} = Standalone.command(["version"])
    assert capture_io(fn -> assert version.() == 0 end) =~ ~r/^authmk_oauth_provider \d/

    assert {:run, ctl} = Standalone.command(["ctl", "version"])
    assert capture_io(fn -> assert ctl.() == 0 end) =~ "authmk_oauth_provider"

    assert {:run, help} = Standalone.command(["help"])
    assert capture_io(fn -> assert help.() == 0 end) =~ "Usage: authmk_oauth_provider"

    assert {:run, unknown} = Standalone.command(["frobnicate"])
    assert capture_io(:stderr, fn -> assert unknown.() == 64 end) =~ "Usage:"
  end

  @tag :tmp_dir
  test "reads the parent process from /proc", %{tmp_dir: dir} do
    assert {:ok, ppid} = Standalone.parent_pid()
    assert ppid > 0

    # A command name with ") " in it.
    stat = Path.join(dir, "stat")
    File.write!(stat, "123 (odd) name) S 456 123 123 0 -1")
    assert Standalone.parent_pid(stat) == {:ok, 456}

    File.write!(stat, "garbage")
    assert Standalone.parent_pid(stat) == :error
    assert Standalone.parent_pid(Path.join(dir, "missing")) == :error
  end
end
