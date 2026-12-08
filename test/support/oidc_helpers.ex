defmodule AuthmkOAuthProviderWeb.OIDCHelpers do
  @moduledoc "A relying party's view of a realm, for tests: sign-in, the code flow, tokens."

  import Phoenix.ConnTest
  import Plug.Conn

  @endpoint AuthmkOAuthProviderWeb.Endpoint

  @origin "http://localhost:4002"
  @verifier "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"

  @doc "The server's public URL in tests."
  def base_url, do: @origin

  @doc "A path under `/realms/{realm}/protocol/openid-connect/`."
  def protocol(realm, path), do: "/realms/#{realm}/protocol/openid-connect/#{path}"

  @doc "A PKCE verifier and its S256 challenge."
  def pkce,
    do: {@verifier, :sha256 |> :crypto.hash(@verifier) |> Base.url_encode64(padding: false)}

  @doc "Signs a realm member in with their password, through the realm."
  def sign_in(conn, realm, email, password \\ AuthmkOAuthProvider.RealmsFixtures.password()) do
    conn
    |> put_req_header("origin", @origin)
    |> post("/realms/#{realm}/auth/sign-in/email", %{email: email, password: password})
    |> recycle()
  end

  @doc "HTTP Basic client authentication."
  def basic(conn, client_id, secret) do
    put_req_header(conn, "authorization", "Basic " <> Base.encode64(client_id <> ":" <> secret))
  end

  @doc "The Location header."
  def location(conn), do: conn |> get_resp_header("location") |> hd()

  @doc """
  The authorization request (`params` over the defaults) for a signed-in
  conn. Returns the query of the redirect back to the client.
  """
  def authorize(conn, realm, client_id, redirect_uri, params \\ %{}) do
    {_verifier, challenge} = pkce()

    defaults = %{
      response_type: "code",
      client_id: client_id,
      redirect_uri: redirect_uri,
      scope: "openid",
      state: "xyz",
      code_challenge: challenge,
      code_challenge_method: "S256"
    }

    conn
    |> get(protocol(realm, "auth"), Map.merge(defaults, Map.new(params)))
    |> location()
  end

  @doc "Trades a code for tokens, as a client with a secret (or a public one: `secret` nil)."
  def redeem(realm, client_id, secret, redirect_uri, code) do
    {verifier, _challenge} = pkce()
    conn = build_conn()
    conn = if secret, do: basic(conn, client_id, secret), else: conn

    params = %{
      grant_type: "authorization_code",
      code: code,
      redirect_uri: redirect_uri,
      code_verifier: verifier
    }

    params = if secret, do: params, else: Map.put(params, :client_id, client_id)
    post(conn, protocol(realm, "token"), params)
  end

  @doc "The code flow for a signed-in conn: the token response (decoded)."
  def tokens(conn, realm, client, redirect_uri, params \\ %{}) do
    query = conn |> authorize(realm, client.client_id, redirect_uri, params) |> URI.parse()
    code = URI.decode_query(query.query || "")["code"] || raise "no code: #{URI.to_string(query)}"

    realm
    |> redeem(client.client_id, client.secret, redirect_uri, code)
    |> json_response(200)
  end

  @doc "A JWT's claims, unverified."
  def claims(jwt), do: JOSE.JWT.peek_payload(jwt).fields

  @doc "A JWT's protected header."
  def header(jwt), do: jwt |> JOSE.JWS.peek_protected() |> JSON.decode!()
end
