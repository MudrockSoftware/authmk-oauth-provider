defmodule AuthmkOAuthProvider.Config.SchemaTest do
  use ExUnit.Case, async: true

  alias AuthmkOAuthProvider.Config.Schema

  defp validate(input, type, opts \\ []) do
    case Schema.validate(input, [{:key, type, opts}]) do
      {:ok, %{key: value}} -> {:ok, value}
      {:error, errors} -> {:error, Enum.map(errors, &Exception.message/1)}
    end
  end

  test "byte sizes" do
    assert validate(%{"key" => 512}, :byte_size) == {:ok, 512}
    assert validate(%{"key" => "512K"}, :byte_size) == {:ok, 524_288}
    assert validate(%{"key" => "25M"}, :byte_size) == {:ok, 26_214_400}
    assert validate(%{"key" => "1G"}, :byte_size) == {:ok, 1_073_741_824}
    assert {:error, [message]} = validate(%{"key" => "1T"}, :byte_size)
    assert message =~ "key: expected a size"
    assert {:error, [_message]} = validate(%{"key" => -1}, :byte_size)
  end

  test "durations" do
    assert validate(%{"key" => "500ms"}, :duration) == {:ok, 500}
    assert validate(%{"key" => "1h"}, :duration) == {:ok, 3_600_000}
    assert validate(%{"key" => "1d"}, :duration) == {:ok, 86_400_000}
    assert {:error, [_message]} = validate(%{"key" => 30}, :duration)
  end

  test "strings, booleans, and paths" do
    assert validate(%{"key" => "x"}, :string) == {:ok, "x"}
    assert {:error, [_message]} = validate(%{"key" => ""}, :string)
    assert {:error, [_message]} = validate(%{"key" => "yes"}, :boolean)
    assert validate(%{"key" => "/a"}, :absolute_path) == {:ok, "/a"}
    assert {:error, [_message]} = validate(%{"key" => "a"}, :absolute_path)
    assert {:error, [_message]} = validate(%{"key" => 1}, :path)
  end

  test "IP addresses" do
    assert validate(%{"key" => "192.0.2.1"}, :ip_address) == {:ok, {192, 0, 2, 1}}

    assert validate(%{"key" => "example.com"}, :ip_address) ==
             {:error, [~s(key: expected an IP address, got "example.com")]}
  end

  test "URLs" do
    assert validate(%{"key" => "https://a.example/x"}, {:url, ["https"]}) ==
             {:ok, "https://a.example/x"}

    assert {:error, [_message]} = validate(%{"key" => "https://a.example?x=1"}, {:url, ["https"]})
    assert {:error, [_message]} = validate(%{"key" => "/relative"}, {:url, ["https"]})
  end

  test "defaults, required keys, and bad defaults" do
    assert validate(%{}, :string, default: fn -> "lazy" end) == {:ok, "lazy"}
    assert validate(%{}, :string) == {:ok, nil}
    assert validate(%{}, :string, required: true) == {:error, ["key: is required"]}

    assert validate(%{}, {:integer, 1, 2}, default: 3) ==
             {:error, ["key: expected an integer from 1 to 2, got 3 (default value)"]}
  end

  test "sections must be tables" do
    assert validate(%{"key" => 1}, {:section, []}) == {:error, ["key: expected a table"]}
  end

  test "secrets must be non-empty strings, and files absolute paths" do
    assert validate(%{"key" => ""}, :secret) == {:error, ["key: expected a non-empty string"]}

    assert validate(%{"key_file" => "secret"}, :secret) ==
             {:error, ["key_file: expected an absolute path"]}
  end
end
