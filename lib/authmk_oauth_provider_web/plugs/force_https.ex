defmodule AuthmkOAuthProviderWeb.Plugs.ForceHTTPS do
  @moduledoc """
  When `[server] public_url` is an `https` URL: redirects plain HTTP
  requests to it and sends `Strict-Transport-Security` (`Plug.SSL`).

  Runs after `AuthmkOAuthProviderWeb.Plugs.TrustedProxies`, so a request
  that reached a trusted TLS-terminating proxy over HTTPS counts as HTTPS.
  """

  @behaviour Plug

  alias AuthmkOAuthProvider.Config

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, opts) do
    public_url = Keyword.get_lazy(opts, :public_url, fn -> Config.get().server.public_url end)

    case URI.parse(public_url) do
      %URI{scheme: "https", host: host, port: port} ->
        # Redirects go to the public host, never to the Host header.
        host = if port == 443, do: host, else: "#{host}:#{port}"
        Plug.SSL.call(conn, Plug.SSL.init(host: host, hsts: true, expires: 31_536_000))

      _http ->
        conn
    end
  end
end
