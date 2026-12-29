defmodule AuthmkOAuthProvider.LoginAlerts do
  @moduledoc """
  Emails about sign-ins from a browser a user hasn't signed in from
  before, where the realm asks for them (`Realms.LoginSettings`
  `login_alerts`).

  A realm's pages give each browser a random id in the `#{"aop_browser"}`
  cookie (`AuthmkOAuthProviderWeb.Plugs.RealmPage`). Every sign-in through
  a realm records the id's hash for the user (`known_browsers`); a sign-in
  from a browser whose id the user doesn't have yet sends the alert, unless
  it is the user's first sign-in anywhere. Sign-ins without the cookie
  (API clients) count as new browsers. The email goes out in the
  background, like authmk's own.

  The alert says when, from which browser and system (from the
  User-Agent), and from which IP address, and links to the account's
  security page.
  """

  import Ecto.Query

  alias AuthmkOAuthProvider.{Emails, Repo}
  alias AuthmkOAuthProvider.LoginAlerts.KnownBrowser
  alias AuthmkOAuthProvider.Realms
  alias AuthmkOAuthProvider.Realms.{Realm, Resolver}

  @cookie "aop_browser"
  @max_age 2 * 365 * 86_400

  @doc "The browser cookie's name."
  @spec cookie() :: String.t()
  def cookie, do: @cookie

  @doc "Gives the browser an id, unless it has one."
  @spec put_browser_id(Plug.Conn.t()) :: Plug.Conn.t()
  def put_browser_id(conn) do
    conn = Plug.Conn.fetch_cookies(conn)

    if valid_id?(conn.req_cookies[@cookie]) do
      conn
    else
      id = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

      Plug.Conn.put_resp_cookie(conn, @cookie, id,
        max_age: @max_age,
        http_only: true,
        secure: conn.scheme == :https,
        same_site: "Lax"
      )
    end
  end

  @doc """
  After a sign-in through `realm` (the new authmk `session`, the request's
  `conn`): records the browser, and sends the alert when it is new and the
  realm asks for alerts. Sending happens in the background.
  """
  @spec signed_in(Realm.t(), struct(), Authmk.Context.t()) :: :ok
  def signed_in(%Realm{} = realm, session, %Authmk.Context{conn: conn} = ctx) do
    hash = conn |> browser_id() |> hash()
    known = Repo.all(from(b in KnownBrowser, where: b.user_id == ^session.user_id))
    new? = known != [] and not Enum.any?(known, &(&1.browser_hash == hash))

    if hash, do: remember(session.user_id, hash)

    if new? and Realms.login_settings(realm).login_alerts, do: alert(realm, session, ctx)
    :ok
  end

  # Sent like authmk's own emails: in the background (`background`
  # option), through `AuthmkOAuthProvider.Auth.send_login_alert/2`.
  defp alert(realm, session, ctx) do
    case Repo.get(AuthmkOAuthProvider.Auth.User, session.user_id) do
      nil ->
        :ok

      user ->
        details = [
          {:time, Calendar.strftime(DateTime.utc_now(), "%Y-%m-%d %H:%M UTC")},
          {:browser, describe_browser(ctx.conn && user_agent(ctx.conn))},
          {:ip_address, session.ip_address || "-"}
        ]

        Authmk.Background.callback(ctx, :send_login_alert, %{
          user: user,
          url: Resolver.realm_url(realm) <> "/account/two-factor",
          details: details
        })
    end
  end

  @doc "Sends a login alert (`AuthmkOAuthProvider.Auth.send_login_alert/2`)."
  @spec deliver(map(), Authmk.Context.t()) :: :ok | {:error, term()}
  def deliver(data, ctx), do: Emails.deliver(:login_alert, data, ctx)

  defp remember(user_id, hash) do
    now = DateTime.utc_now(:second)

    Repo.insert!(
      %KnownBrowser{user_id: user_id, browser_hash: hash, last_seen_at: now},
      on_conflict: [set: [last_seen_at: now, updated_at: now]],
      conflict_target: [:user_id, :browser_hash]
    )
  end

  defp browser_id(nil), do: nil

  defp browser_id(conn) do
    id = Plug.Conn.fetch_cookies(conn).req_cookies[@cookie]
    if valid_id?(id), do: id
  end

  defp valid_id?(id), do: is_binary(id) and byte_size(id) == 43

  defp hash(nil), do: nil
  defp hash(id), do: :crypto.hash(:sha256, id) |> Base.encode16(case: :lower)

  defp user_agent(conn), do: conn |> Plug.Conn.get_req_header("user-agent") |> List.first()

  @browsers [
    {~r/Edg(e|A|iOS)?\//, "Edge"},
    {~r/OPR\/|Opera/, "Opera"},
    {~r/Firefox\/|FxiOS\//, "Firefox"},
    {~r/Chrome\/|CriOS\//, "Chrome"},
    {~r/Safari\//, "Safari"}
  ]

  @systems [
    {~r/Windows/, "Windows"},
    {~r/iPhone|iPad|iOS/, "iOS"},
    {~r/Android/, "Android"},
    {~r/Mac OS X|Macintosh/, "macOS"},
    {~r/CrOS/, "ChromeOS"},
    {~r/Linux/, "Linux"}
  ]

  @doc """
  "Firefox on Linux", from a User-Agent: names from fixed lists, never the
  header itself, so the email doesn't carry what a client made up.
  """
  @spec describe_browser(String.t() | nil) :: String.t()
  def describe_browser(user_agent) when is_binary(user_agent) do
    browser = find(@browsers, user_agent)
    system = find(@systems, user_agent)

    case {browser, system} do
      {nil, nil} -> "-"
      {browser, nil} -> browser
      {nil, system} -> system
      {browser, system} -> browser <> " / " <> system
    end
  end

  def describe_browser(_user_agent), do: "-"

  defp find(patterns, user_agent),
    do:
      Enum.find_value(patterns, fn {regex, name} ->
        if Regex.match?(regex, user_agent), do: name
      end)
end
