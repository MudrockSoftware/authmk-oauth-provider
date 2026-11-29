defmodule AuthmkOAuthProvider.ConfigTest do
  use ExUnit.Case, async: true

  alias AuthmkOAuthProvider.Config
  alias AuthmkOAuthProvider.Config.Secret

  @secret String.duplicate("s", 64)

  defp parse(toml), do: Config.parse(toml, "/srv/app")

  defp with_secret(toml), do: ~s([server]\nsecret_key_base = "#{@secret}"\n) <> toml

  defp messages({:error, errors}), do: Enum.map(errors, &Exception.message/1)

  describe "parse/2" do
    test "fills in defaults" do
      assert {:ok, config} = parse(~s([server]\nsecret_key_base = "#{@secret}"))

      assert config.server.public_url == "http://localhost:4000"
      assert config.http == %{enabled: true, ip: {127, 0, 0, 1}, port: 4000}
      assert config.https.enabled == false
      assert config.proxy.trusted == []
      assert config.management == %{enabled: true, ip: {127, 0, 0, 1}, port: 9000}
      assert config.log.format == :text

      assert %{adapter: :sqlite, path: "/var/lib/authmk_oauth_provider/data.db", url: nil} =
               config.database

      assert config.database.timeout == 15_000
      assert config.log.level == :info
    end

    test "reads every type" do
      toml = """
      [server]
      public_url = "https://id.example.com"
      secret_key_base = "#{@secret}"

      [http]
      ip = "::"
      port = 8080

      [database]
      path = "data/app.db"
      pool_size = 3
      timeout = "2m"

      [log]
      level = "debug"
      """

      assert {:ok, config} = parse(toml)
      assert config.server.public_url == "https://id.example.com"
      assert config.http == %{enabled: true, ip: {0, 0, 0, 0, 0, 0, 0, 0}, port: 8080}
      assert config.database.path == "/srv/app/data/app.db"
      assert config.database.pool_size == 3
      assert config.database.timeout == 120_000
      assert config.log.level == :debug
    end

    test "requires secret_key_base" do
      assert messages(parse("")) == ["server.secret_key_base: is required"]
    end

    test "names the key path of every problem" do
      toml = """
      [server]
      public_url = "ftp://id.example.com"
      secret_key_base = "short"
      colour = "blue"

      [http]
      port = 0

      [database]
      adapter = "oracle"
      timeout = "soon"
      """

      assert messages(parse(toml)) == [
               "server.colour: unknown key",
               ~s(server.public_url: expected a http or https URL, got "ftp://id.example.com"),
               "server.secret_key_base: must be at least 64 bytes long",
               "http.port: expected an integer from 1 to 65535, got 0",
               ~s(database.adapter: expected one of "sqlite", "postgres", "mysql", got "oracle"),
               ~s(database.timeout: expected a duration such as "500ms", "30s", "5m", "1h", or "1d", got "soon")
             ]
    end

    test "rejects a public URL with a trailing slash" do
      toml = ~s([server]\npublic_url = "https://id.example.com/"\nsecret_key_base = "#{@secret}")
      assert messages(parse(toml)) == [~s(server.public_url: must not end with "/")]
    end

    test "reports TOML syntax errors" do
      assert [message] = messages(parse("[server"))
      assert message =~ "invalid TOML"
    end

    test "needs a URL for PostgreSQL and MySQL" do
      toml = ~s([server]\nsecret_key_base = "#{@secret}"\n[database]\nadapter = "postgres")
      assert messages(parse(toml)) == ["database.url: is required for postgres"]
    end

    test "needs two connections for PostgreSQL and MySQL migrations" do
      toml =
        with_secret(~s([database]\nadapter = "mysql"\nurl = "mysql://u:p@db/app"\npool_size = 1))

      assert messages(parse(toml)) == ["database.pool_size: must be at least 2 for mysql"]
    end
  end

  describe "listeners" do
    test "read trusted proxies as networks" do
      toml = with_secret(~s([proxy]\ntrusted = ["10.0.0.0/8", "::1"]))
      assert {:ok, config} = parse(toml)

      assert Enum.map(config.proxy.trusted, &AuthmkOAuthProvider.CIDR.to_string/1) ==
               ["10.0.0.0/8", "::1/128"]

      assert messages(parse(with_secret(~s([proxy]\ntrusted = ["10.0.0.0/33", "x"])))) == [
               ~s(proxy.trusted.0: expected an address or network such as "10.0.0.0/8", got "10.0.0.0/33"),
               ~s(proxy.trusted.1: expected an address or network such as "10.0.0.0/8", got "x")
             ]
    end

    test "need http or https" do
      assert messages(parse(with_secret("[http]\nenabled = false"))) ==
               ["http.enabled: http or https must be enabled"]
    end

    test "cannot share a port" do
      toml = with_secret(~s([http]\nip = "0.0.0.0"\nport = 9000))
      assert messages(parse(toml)) == ["management.port: 9000 is already used by [http]"]

      toml = with_secret(~s([http]\nip = "127.0.0.2"\nport = 9000))
      assert {:ok, _config} = parse(toml)
    end

    test "https needs a certificate and key" do
      assert messages(parse(with_secret("[https]\nenabled = true"))) == [
               "https.certificate_file: is required when https is enabled",
               "https.key_file: is required when https is enabled"
             ]
    end

    @tag :tmp_dir
    test "https checks the certificate and key", %{tmp_dir: dir} do
      {cert, key} = AuthmkOAuthProvider.TLSHelpers.write_pair(dir)

      toml =
        with_secret(
          ~s([https]\nenabled = true\ncertificate_file = "#{cert}"\nkey_file = "#{key}")
        )

      assert {:ok, config} = parse(toml)
      assert config.https.reload_interval == 60_000

      {_cert, other_key} = AuthmkOAuthProvider.TLSHelpers.write_pair(Path.join(dir, "other"))

      toml =
        with_secret(
          ~s([https]\nenabled = true\ncertificate_file = "#{cert}"\nkey_file = "#{other_key}")
        )

      assert [message] = messages(parse(toml))
      assert message =~ "https: #{other_key} is not the key of the certificate"
    end
  end

  describe "email" do
    test "is off by default" do
      assert {:ok, config} = parse(with_secret(""))

      assert %{delivery: :none, port: 587, security: :starttls, realm_servers: false} =
               config.email
    end

    test "smtp needs a sender and a server" do
      assert messages(parse(with_secret(~s([email]\ndelivery = "smtp")))) == [
               "email.from_address: is required for smtp",
               "email.host: is required for smtp"
             ]
    end

    test "checks addresses and host names" do
      toml = """
      [email]
      delivery = "smtp"
      from_address = "not an address"
      host = "smtp..example.com"
      security = "ssl"
      """

      assert [address, host, security] = messages(parse(with_secret(toml)))
      assert address =~ "email.from_address: expected an email address"
      assert host =~ "email.host: expected a host name or IP address"
      assert security =~ "email.security: expected one of"
    end

    test "reads an SMTP server, with its password redacted in dumps" do
      toml = """
      [email]
      delivery = "smtp"
      from_address = "no-reply@id.example.com"
      host = "2001:db8::25"
      port = 465
      security = "tls"
      username = "mailer"
      password = "smtp secret"
      """

      assert {:ok, config} = parse(with_secret(toml))
      assert %{host: "2001:db8::25", port: 465, security: :tls} = config.email
      assert Secret.value(config.email.password) == "smtp secret"

      dump = Config.dump(config)
      refute dump =~ "smtp secret"
      assert dump =~ ~s(password = "<redacted>")
      assert dump =~ ~s(host = "2001:db8::25")
    end
  end

  describe "dump/1" do
    @tag :tmp_dir
    test "prints every setting, and can be read back", %{tmp_dir: dir} do
      path = Path.join(dir, "secret")
      File.write!(path, @secret)

      toml = """
      [server]
      secret_key_base_file = "#{path}"

      [proxy]
      trusted = ["10.0.0.0/8"]

      [database]
      timeout = "90s"
      """

      assert {:ok, config} = parse(toml)
      dump = Config.dump(config)

      assert dump =~ ~s(secret_key_base_file = "#{path}")
      assert dump =~ ~s(trusted = ["10.0.0.0/8"])
      assert dump =~ ~s(timeout = "90s")
      assert dump =~ ~s(level = "info")
      assert Config.parse(dump, "/srv/app") == {:ok, config}
    end

    test "redacts inline secrets" do
      assert {:ok, config} = parse(~s([server]\nsecret_key_base = "#{@secret}"))
      dump = Config.dump(config)
      refute dump =~ @secret
      assert dump =~ ~s(secret_key_base = "<redacted>")
    end
  end

  describe "secrets" do
    @tag :tmp_dir
    test "come from a file, without the trailing newline", %{tmp_dir: dir} do
      path = Path.join(dir, "secret")
      File.write!(path, @secret <> "\n")

      assert {:ok, config} = parse(~s([server]\nsecret_key_base_file = "#{path}"))
      assert Secret.value(config.server.secret_key_base) == @secret
      assert config.server.secret_key_base.source == {:file, path}
    end

    test "come from an environment variable" do
      name = "AUTHMK_OAUTH_PROVIDER_TEST_SECRET_#{System.unique_integer([:positive])}"
      System.put_env(name, @secret)
      on_exit(fn -> System.delete_env(name) end)

      assert {:ok, config} = parse(~s([server]\nsecret_key_base_env = "#{name}"))
      assert Secret.value(config.server.secret_key_base) == @secret
    end

    test "can be given only one way" do
      toml = ~s([server]\nsecret_key_base = "#{@secret}"\nsecret_key_base_env = "X")

      assert messages(parse(toml)) == [
               "server.secret_key_base: set only one of secret_key_base, secret_key_base_file, secret_key_base_env"
             ]
    end

    test "report a missing file or variable without the value" do
      assert [file_error] =
               messages(parse(~s([server]\nsecret_key_base_file = "/nonexistent/secret")))

      assert file_error =~ "server.secret_key_base_file: cannot read /nonexistent/secret"

      assert messages(parse(~s([server]\nsecret_key_base_env = "AUTHMK_OAUTH_PROVIDER_UNSET"))) ==
               [
                 "server.secret_key_base_env: environment variable AUTHMK_OAUTH_PROVIDER_UNSET is not set"
               ]
    end

    test "are never shown by inspect" do
      assert {:ok, config} = parse(~s([server]\nsecret_key_base = "#{@secret}"))
      refute inspect(config) =~ @secret
    end
  end

  test "the example, dev, test, and container files are valid" do
    root = Path.expand("../..", __DIR__)
    System.put_env("AUTHMK_OAUTH_PROVIDER_EXAMPLE_SECRET", @secret)
    on_exit(fn -> System.delete_env("AUTHMK_OAUTH_PROVIDER_EXAMPLE_SECRET") end)

    example =
      root
      |> Path.join("config.example.toml")
      |> File.read!()
      |> String.replace(
        ~s(secret_key_base_file = "/etc/authmk_oauth_provider/secret_key_base"),
        ~s(secret_key_base_env = "AUTHMK_OAUTH_PROVIDER_EXAMPLE_SECRET")
      )

    assert {:ok, _config} = Config.parse(example, root)
    assert {:ok, _config} = Config.load(Path.join(root, "config/dev.toml"))
    assert {:ok, _config} = Config.load(Path.join(root, "config/test.toml"))
    assert {:ok, _config} = Config.load(Path.join(root, "config/test.postgres.toml"))
    assert {:ok, _config} = Config.load(Path.join(root, "config/test.mysql.toml"))

    System.put_env("SECRET_KEY_BASE", @secret)
    on_exit(fn -> System.delete_env("SECRET_KEY_BASE") end)
    assert {:ok, _config} = Config.load(Path.join(root, "packaging/container.toml"))
  end
end
