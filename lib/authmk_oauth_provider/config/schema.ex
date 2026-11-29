defmodule AuthmkOAuthProvider.Config.Schema do
  @moduledoc false
  # Validates decoded TOML (string-keyed maps) against a schema and returns
  # atom-keyed maps. Atoms come from the schema only, never from the input.
  #
  # A schema is a list of fields: {key :: atom, type, opts}
  #
  # Types:
  #   :string                  - a non-empty string
  #   :email                   - an email address (`Authmk.Email.valid?/1`)
  #   :hostname                - a DNS name or an IP address
  #   :boolean
  #   {:integer, min, max}
  #   {:enum, [atom]}          - the input string must equal one of the atom names
  #   :duration                - milliseconds, from "500ms", "30s", "5m", "1h", "1d"
  #   :byte_size               - bytes, from an integer or "512K", "25M", "1G"
  #   {:url, schemes}          - an absolute URL with one of the schemes, without
  #                              a trailing "/", kept as a string
  #   :absolute_path
  #   :path                    - a non-empty path, relative or absolute
  #   :ip_address              - an :inet tuple, from "127.0.0.1" or "::"
  #   :cidr                    - an AuthmkOAuthProvider.CIDR, from "10.0.0.0/8",
  #                              "::1/128", or a bare address (one host)
  #   {:list, type}            - an array of values of `type`
  #   :secret                  - a Config.Secret from `key`, `key_file`, or `key_env`
  #   {:section, [field]}      - a nested table
  #
  # Options:
  #   default: value or zero-arity function (defaults are validated too)
  #   required: true
  #   min_length: n            - for :secret, the shortest value in bytes

  alias AuthmkOAuthProvider.CIDR
  alias AuthmkOAuthProvider.Config.{Error, Secret}

  @type field :: {atom(), term(), keyword()}

  @spec validate(term(), [field()], [String.t()]) :: {:ok, map()} | {:error, [Error.t()]}
  def validate(input, fields, path \\ [])

  def validate(input, fields, path) when is_map(input) do
    known = MapSet.new(Enum.flat_map(fields, &input_keys/1))

    unknown_errors =
      for key <- input |> Map.keys() |> Enum.sort(), not MapSet.member?(known, key) do
        %Error{path: path ++ [key], reason: "unknown key"}
      end

    {values, field_errors} =
      Enum.reduce(fields, {%{}, []}, fn {key, _type, _opts} = field, {values, errors} ->
        case validate_field(input, field, path) do
          {:ok, value} -> {Map.put(values, key, value), errors}
          {:error, new_errors} -> {values, errors ++ new_errors}
        end
      end)

    case unknown_errors ++ field_errors do
      [] -> {:ok, values}
      errors -> {:error, errors}
    end
  end

  def validate(_input, _fields, path),
    do: {:error, [%Error{path: path, reason: "expected a table"}]}

  defp input_keys({key, :secret, _opts}) do
    name = Atom.to_string(key)
    [name, name <> "_file", name <> "_env"]
  end

  defp input_keys({key, _type, _opts}), do: [Atom.to_string(key)]

  defp validate_field(input, {key, :secret, opts}, path) do
    name = Atom.to_string(key)

    given =
      for suffix <- ["", "_file", "_env"], Map.has_key?(input, name <> suffix) do
        {suffix, Map.fetch!(input, name <> suffix)}
      end

    case given do
      [] ->
        missing(:secret, opts, path ++ [name])

      [{suffix, value}] ->
        secret(suffix, value, opts, path ++ [name <> suffix])

      _several ->
        {:error,
         [
           %Error{
             path: path ++ [name],
             reason: "set only one of #{name}, #{name}_file, #{name}_env"
           }
         ]}
    end
  end

  defp validate_field(input, {key, type, opts}, path) do
    name = Atom.to_string(key)

    case {Map.fetch(input, name), type} do
      {:error, {:section, fields}} -> validate(%{}, fields, path ++ [name])
      {:error, _type} -> missing(type, opts, path ++ [name])
      {{:ok, value}, _type} -> check(type, value, path ++ [name])
    end
  end

  defp missing(type, opts, path) do
    cond do
      Keyword.has_key?(opts, :default) ->
        value =
          case Keyword.fetch!(opts, :default) do
            fun when is_function(fun, 0) -> fun.()
            value -> value
          end

        with {:error, errors} <- check(type, value, path) do
          {:error, Enum.map(errors, &%{&1 | reason: &1.reason <> " (default value)"})}
        end

      Keyword.get(opts, :required, false) ->
        {:error, [%Error{path: path, reason: "is required"}]}

      true ->
        {:ok, nil}
    end
  end

  # Secrets: the value is never part of an error message.
  defp secret(suffix, value, opts, path) when is_binary(value) and value != "" do
    min_length = Keyword.get(opts, :min_length, 1)

    case read_secret(suffix, value) do
      {:ok, secret, _source} when byte_size(secret) < min_length ->
        error(path, "must be at least #{min_length} bytes long")

      {:ok, secret, source} ->
        {:ok, %Secret{value: secret, source: source}}

      {:error, reason} ->
        error(path, reason)
    end
  end

  defp secret(_suffix, _value, _opts, path), do: error(path, "expected a non-empty string")

  defp read_secret("", value), do: {:ok, value, :inline}

  defp read_secret("_file", path) do
    if Path.type(path) == :absolute do
      case File.read(path) do
        # A trailing newline is how most editors and `echo` end the file.
        {:ok, contents} -> {:ok, String.trim_trailing(contents, "\n"), {:file, path}}
        {:error, reason} -> {:error, "cannot read #{path}: #{:file.format_error(reason)}"}
      end
    else
      {:error, "expected an absolute path"}
    end
  end

  defp read_secret("_env", name) do
    case System.get_env(name) do
      nil -> {:error, "environment variable #{name} is not set"}
      value -> {:ok, value, {:env, name}}
    end
  end

  defp check({:section, fields}, value, path), do: validate(value, fields, path)

  defp check(:string, value, _path) when is_binary(value) and value != "", do: {:ok, value}

  defp check(:string, value, path),
    do: error(path, "expected a non-empty string, got #{inspect(value)}")

  defp check(:email, value, path) when is_binary(value) do
    if Authmk.Email.valid?(value),
      do: {:ok, value},
      else: error(path, "expected an email address, got #{inspect(value)}")
  end

  defp check(:email, value, path),
    do: error(path, "expected an email address, got #{inspect(value)}")

  defp check(:hostname, value, path) when is_binary(value) do
    if AuthmkOAuthProvider.Hostname.valid?(value),
      do: {:ok, value},
      else: error(path, "expected a host name or IP address, got #{inspect(value)}")
  end

  defp check(:hostname, value, path),
    do: error(path, "expected a host name or IP address, got #{inspect(value)}")

  defp check(:boolean, value, _path) when is_boolean(value), do: {:ok, value}

  defp check(:boolean, value, path),
    do: error(path, "expected true or false, got #{inspect(value)}")

  defp check({:integer, min, max}, value, _path)
       when is_integer(value) and value >= min and value <= max,
       do: {:ok, value}

  defp check({:integer, min, max}, value, path),
    do: error(path, "expected an integer from #{min} to #{max}, got #{inspect(value)}")

  defp check({:enum, values}, value, path) when is_binary(value) do
    case Enum.find(values, &(Atom.to_string(&1) == value)) do
      nil -> error(path, "expected one of #{enum_names(values)}, got #{inspect(value)}")
      atom -> {:ok, atom}
    end
  end

  defp check({:enum, values}, value, path) when is_atom(value) and not is_boolean(value) do
    if value in values,
      do: {:ok, value},
      else: check({:enum, values}, Atom.to_string(value), path)
  end

  defp check({:enum, values}, value, path),
    do: error(path, "expected one of #{enum_names(values)}, got #{inspect(value)}")

  defp check(:duration, value, path) when is_binary(value) do
    case Regex.run(~r/\A(\d+)(ms|s|m|h|d)\z/, value) do
      [_all, number, unit] ->
        {:ok, String.to_integer(number) * unit_ms(unit)}

      nil ->
        error(
          path,
          ~s(expected a duration such as "500ms", "30s", "5m", "1h", or "1d", got #{inspect(value)})
        )
    end
  end

  defp check(:duration, value, path),
    do: error(path, ~s(expected a duration such as "30s", got #{inspect(value)}))

  defp check(:byte_size, value, _path) when is_integer(value) and value >= 0, do: {:ok, value}

  defp check(:byte_size, value, path) when is_binary(value) do
    case Regex.run(~r/\A(\d+)([KMG]?)\z/, value) do
      [_all, number, unit] ->
        {:ok, String.to_integer(number) * unit_bytes(unit)}

      nil ->
        error(path, ~s(expected a size such as "512K", "25M", or "1G", got #{inspect(value)}))
    end
  end

  defp check(:byte_size, value, path),
    do: error(path, ~s(expected a size such as "25M", got #{inspect(value)}))

  defp check({:url, schemes}, value, path) when is_binary(value) do
    case URI.new(value) do
      {:ok, %URI{scheme: scheme, host: host, query: nil, fragment: nil} = uri}
      when is_binary(host) and host != "" ->
        cond do
          scheme not in schemes ->
            error(path, "expected a #{Enum.join(schemes, " or ")} URL, got #{inspect(value)}")

          String.ends_with?(value, "/") ->
            error(path, ~s(must not end with "/"))

          true ->
            {:ok, URI.to_string(uri)}
        end

      _invalid ->
        error(path, "expected an absolute URL without query or fragment, got #{inspect(value)}")
    end
  end

  defp check({:url, _schemes}, value, path),
    do: error(path, "expected a URL, got #{inspect(value)}")

  defp check(:absolute_path, value, path) when is_binary(value) do
    if Path.type(value) == :absolute,
      do: {:ok, value},
      else: error(path, "expected an absolute path, got #{inspect(value)}")
  end

  defp check(:absolute_path, value, path),
    do: error(path, "expected an absolute path, got #{inspect(value)}")

  defp check(:path, value, _path) when is_binary(value) and value != "", do: {:ok, value}
  defp check(:path, value, path), do: error(path, "expected a path, got #{inspect(value)}")

  defp check(:ip_address, value, path) when is_binary(value) do
    case :inet.parse_strict_address(String.to_charlist(value)) do
      {:ok, address} -> {:ok, address}
      {:error, _reason} -> error(path, "expected an IP address, got #{inspect(value)}")
    end
  end

  defp check(:ip_address, value, _path) when is_tuple(value), do: {:ok, value}

  defp check(:ip_address, value, path),
    do: error(path, "expected an IP address, got #{inspect(value)}")

  defp check(:cidr, value, path) when is_binary(value) do
    case CIDR.parse(value) do
      {:ok, cidr} ->
        {:ok, cidr}

      :error ->
        error(
          path,
          ~s(expected an address or network such as "10.0.0.0/8", got #{inspect(value)})
        )
    end
  end

  defp check(:cidr, value, path),
    do:
      error(path, ~s(expected an address or network such as "10.0.0.0/8", got #{inspect(value)}))

  defp check({:list, type}, values, path) when is_list(values) do
    {items, errors} =
      values
      |> Enum.with_index()
      |> Enum.reduce({[], []}, fn {value, index}, {items, errors} ->
        case check(type, value, path ++ [Integer.to_string(index)]) do
          {:ok, item} -> {[item | items], errors}
          {:error, new_errors} -> {items, errors ++ new_errors}
        end
      end)

    if errors == [], do: {:ok, Enum.reverse(items)}, else: {:error, errors}
  end

  defp check({:list, _type}, value, path),
    do: error(path, "expected an array, got #{inspect(value)}")

  defp unit_ms("ms"), do: 1
  defp unit_ms("s"), do: 1_000
  defp unit_ms("m"), do: 60_000
  defp unit_ms("h"), do: 3_600_000
  defp unit_ms("d"), do: 86_400_000

  defp unit_bytes(""), do: 1
  defp unit_bytes("K"), do: 1_024
  defp unit_bytes("M"), do: 1_048_576
  defp unit_bytes("G"), do: 1_073_741_824

  defp enum_names(values), do: Enum.map_join(values, ", ", &inspect(Atom.to_string(&1)))

  defp error(path, reason), do: {:error, [%Error{path: path, reason: reason}]}
end
