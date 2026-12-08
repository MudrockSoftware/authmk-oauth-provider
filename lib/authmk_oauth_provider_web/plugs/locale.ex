defmodule AuthmkOAuthProviderWeb.Plugs.Locale do
  @moduledoc """
  Picks the language of a realm's page (`AuthmkOAuthProvider.Locales`) for
  the realm in `conn.assigns.realm`, and sets it for gettext.

  A `locale` parameter (the language picker's links) is remembered in the
  `locale` cookie. Assigns `:locale`, `:html_lang`, and `:locale_links`
  (`{code, name, href, current?}` for the picker; empty when the realm
  offers one language).
  """

  @behaviour Plug

  import Plug.Conn

  alias AuthmkOAuthProvider.{Config, Locales, Realms}

  @cookie "locale"
  @max_age 365 * 86_400

  @impl true
  def init(opts), do: opts

  @impl true
  def call(%Plug.Conn{assigns: %{realm: realm}} = conn, _opts) do
    conn = fetch_cookies(conn)
    settings = Realms.localization_settings(realm)
    supported = settings.supported_locales
    chosen = conn.params["locale"]

    candidates =
      [chosen | ui_locales(conn.params["ui_locales"])] ++
        [conn.cookies[@cookie] | Locales.parse_accept_language(accept_language(conn))]

    locale =
      Locales.pick(Enum.filter(candidates, &is_binary/1), supported, settings.default_locale)

    Gettext.put_locale(AuthmkOAuthProviderWeb.Gettext, locale)

    conn
    |> remember(chosen, locale)
    |> assign(:locale, locale)
    |> assign(:html_lang, Locales.html_lang(locale))
    |> assign(:locale_links, links(conn, supported, locale))
  end

  defp ui_locales(value) when is_binary(value),
    do: value |> String.split(" ", trim: true) |> Enum.take(10)

  defp ui_locales(_value), do: []

  defp accept_language(conn) do
    case get_req_header(conn, "accept-language") do
      [header | _] -> String.slice(header, 0, 500)
      [] -> nil
    end
  end

  # Only a choice that took is remembered.
  defp remember(conn, chosen, chosen) when is_binary(chosen) do
    secure = String.starts_with?(Config.get().server.public_url, "https:")

    put_resp_cookie(conn, @cookie, chosen,
      max_age: @max_age,
      http_only: true,
      same_site: "Lax",
      secure: secure
    )
  end

  defp remember(conn, _chosen, _locale), do: conn

  defp links(_conn, [_one], _locale), do: []

  defp links(conn, supported, locale) do
    query = Map.delete(conn.query_params, "locale")

    for code <- supported do
      href = conn.request_path <> "?" <> URI.encode_query(Map.put(query, "locale", code))
      {code, Locales.name(code), href, code == locale}
    end
  end
end
