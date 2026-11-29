defmodule AuthmkOAuthProvider.TLSTest do
  use ExUnit.Case, async: true

  alias AuthmkOAuthProvider.{TLS, TLSHelpers}

  @moduletag :tmp_dir

  test "accepts a certificate with its own key", %{tmp_dir: dir} do
    for {name, spec} <- [
          rsa: {:rsa, 2048, 65_537},
          ec: {:namedCurve, :secp256r1},
          ed25519: {:namedCurve, :ed25519}
        ] do
      {cert, key} = TLSHelpers.write_pair(Path.join(dir, "#{name}"), spec)
      assert TLS.check(cert, key) == :ok
    end
  end

  test "rejects another key", %{tmp_dir: dir} do
    {cert, _key} = TLSHelpers.write_pair(Path.join(dir, "a"))
    {_cert, key} = TLSHelpers.write_pair(Path.join(dir, "b"))
    assert {:error, message} = TLS.check(cert, key)
    assert message =~ "is not the key of the certificate"
  end

  test "names files that are missing or hold no PEM data", %{tmp_dir: dir} do
    {cert, key} = TLSHelpers.write_pair(dir)
    empty = Path.join(dir, "empty.pem")
    File.write!(empty, "")

    assert {:error, "cannot read /nonexistent.pem: no such file or directory"} =
             TLS.check("/nonexistent.pem", key)

    assert TLS.check(empty, key) == {:error, "#{empty} holds no PEM certificate"}
    assert TLS.check(cert, empty) == {:error, "#{empty} holds no PEM private key"}
    assert TLS.check(cert, cert) == {:error, "#{cert} holds no PEM private key"}
  end

  @tag :capture_log
  test "reloads changed files and keeps going on a bad pair", %{tmp_dir: dir} do
    {cert, key} = TLSHelpers.write_pair(dir)
    ref = :telemetry_test.attach_event_handlers(self(), [[:authmk_oauth_provider, :tls, :reload]])

    config = %{certificate_file: cert, key_file: key, reload_interval: 3_600_000}
    pid = start_supervised!({TLS.Reloader, config})

    # Unchanged files: nothing happens.
    :ok = TLS.Reloader.check_now(pid)
    refute_received {[:authmk_oauth_provider, :tls, :reload], ^ref, _, _}

    # A key that does not match: reported, and the old files stay in use.
    {_cert, other_key} = TLSHelpers.write_pair(Path.join(dir, "other"))
    File.cp!(other_key, key)
    touch_later([key])
    :ok = TLS.Reloader.check_now(pid)

    assert_received {[:authmk_oauth_provider, :tls, :reload], ^ref, %{count: 1},
                     %{result: :error}}

    # A renewed pair.
    {new_cert, new_key} = TLSHelpers.write_pair(Path.join(dir, "new"))
    File.cp!(new_cert, cert)
    File.cp!(new_key, key)
    touch_later([cert, key])
    :ok = TLS.Reloader.check_now(pid)
    assert_received {[:authmk_oauth_provider, :tls, :reload], ^ref, %{count: 1}, %{result: :ok}}
  end

  # Modification times have one-second resolution.
  defp touch_later(files) do
    time = System.os_time(:second) + 5
    Enum.each(files, &File.touch!(&1, time))
  end
end
