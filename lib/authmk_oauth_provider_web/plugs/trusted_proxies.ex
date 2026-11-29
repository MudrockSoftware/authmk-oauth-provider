defmodule AuthmkOAuthProviderWeb.Plugs.TrustedProxies do
  @moduledoc """
  Takes the client's address, scheme, host, and port from `X-Forwarded-*`
  headers, but only when the request comes from a proxy listed in
  `[proxy] trusted`.

    * `X-Forwarded-For`: read from the right, skipping trusted proxies;
      the first other address is the client. If every address is
      trusted, the leftmost one is.
    * `X-Forwarded-Proto` (`http` or `https`), `X-Forwarded-Host`, and
      `X-Forwarded-Port`: the last value, as set by the nearest proxy.

  From any other peer the headers are removed, so nothing later in the
  pipeline can be fooled by a client that sends them itself.
  """

  @behaviour Plug

  import Plug.Conn

  alias AuthmkOAuthProvider.{CIDR, Config}

  @headers ["x-forwarded-for", "x-forwarded-proto", "x-forwarded-host", "x-forwarded-port"]

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, opts) do
    trusted = Keyword.get_lazy(opts, :trusted, fn -> Config.get().proxy.trusted end)

    if trusted != [] and CIDR.member?(trusted, conn.remote_ip),
      do: rewrite(conn, trusted),
      else: strip(conn)
  end

  defp strip(conn), do: %{conn | req_headers: Enum.reject(conn.req_headers, &forwarded?/1)}

  defp forwarded?({name, _value}), do: name in @headers

  defp rewrite(conn, trusted) do
    conn
    |> remote_ip(trusted)
    |> scheme()
    |> host()
    |> port()
  end

  defp remote_ip(conn, trusted) do
    addresses =
      conn
      |> get_req_header("x-forwarded-for")
      |> Enum.flat_map(&String.split(&1, ","))
      |> Enum.map(&parse_ip/1)

    if addresses == [] or Enum.member?(addresses, :error),
      do: conn,
      else: %{conn | remote_ip: client(Enum.reverse(addresses), trusted)}
  end

  defp client([last], _trusted), do: last

  defp client([address | rest], trusted),
    do: if(CIDR.member?(trusted, address), do: client(rest, trusted), else: address)

  defp parse_ip(string) do
    case :inet.parse_strict_address(String.to_charlist(String.trim(string))) do
      {:ok, ip} -> CIDR.unmap(ip)
      {:error, _reason} -> :error
    end
  end

  defp scheme(conn) do
    case last(conn, "x-forwarded-proto") do
      "https" -> %{conn | scheme: :https, port: 443}
      "http" -> %{conn | scheme: :http, port: 80}
      _other -> conn
    end
  end

  # A host name or address, with an optional port (which is ignored here;
  # X-Forwarded-Port sets the port).
  defp host(conn) do
    with value when is_binary(value) <- last(conn, "x-forwarded-host"),
         [_all, host] <- Regex.run(~r/\A(\[[0-9a-fA-F:.]+\]|[a-zA-Z0-9.-]+)(?::\d+)?\z/, value) do
      %{conn | host: host |> String.trim_leading("[") |> String.trim_trailing("]")}
    else
      _other -> conn
    end
  end

  defp port(conn) do
    with value when is_binary(value) <- last(conn, "x-forwarded-port"),
         {port, ""} when port in 1..65_535 <- Integer.parse(value) do
      %{conn | port: port}
    else
      _other -> conn
    end
  end

  defp last(conn, header) do
    case get_req_header(conn, header) do
      [] -> nil
      values -> values |> List.last() |> String.split(",") |> List.last() |> String.trim()
    end
  end
end
