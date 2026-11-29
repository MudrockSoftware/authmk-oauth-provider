defmodule AuthmkOAuthProvider.ConfigTest do
  use ExUnit.Case, async: true

  alias AuthmkOAuthProvider.Config
  alias AuthmkOAuthProvider.Config.Secret

  @secret String.duplicate("s", 64)

  defp parse(toml), do: Config.parse(toml, "/srv/app")

  defp messages({:error, errors}), do: Enum.map(errors, &Exception.message/1)

  describe "parse/2" do
    test "fills in defaults" do
      assert {:ok, config} = parse(~s([server]\nsecret_key_base = "#{@secret}"))

      assert config.server.public_url == "http://localhost:4000"
      assert config.http == %{ip: {127, 0, 0, 1}, port: 4000}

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
      assert config.http == %{ip: {0, 0, 0, 0, 0, 0, 0, 0}, port: 8080}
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

  test "the example file and the dev and test files are valid" do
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
  end
end
