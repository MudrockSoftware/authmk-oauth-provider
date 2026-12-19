defmodule AuthmkOAuthProvider.Locales do
  @moduledoc """
  The languages the server's pages and emails are translated into
  (`priv/gettext/<locale>`), and choosing one for a request.

  A realm offers some of them (`Realms.LocalizationSettings`); a request
  gets the first of these that the realm offers: the `locale` parameter
  (the language picker), `ui_locales` (OpenID Connect), the `locale`
  cookie, the browser's `Accept-Language`, and finally the realm's
  default.
  """

  @names %{"en" => "English", "tr" => "Türkçe"}
  @html_lang %{"en" => "en-GB"}

  @doc "Every locale there are translations for."
  @spec available() :: [String.t()]
  def available, do: Map.keys(@names) |> Enum.sort()

  @doc "A locale's name, in its own language."
  @spec name(String.t()) :: String.t()
  def name(locale), do: Map.get(@names, locale, locale)

  @doc "The `lang` attribute for a locale (British English for `en`)."
  @spec html_lang(String.t()) :: String.t()
  def html_lang(locale), do: Map.get(@html_lang, locale, locale)

  @doc """
  The first of `candidates` (locale tags, in order of preference) that is
  in `supported`, matching `en-GB` to `en`; otherwise `default`.
  """
  @spec pick([String.t()], [String.t()], String.t()) :: String.t()
  def pick(candidates, supported, default) do
    Enum.find_value(candidates, default, fn tag ->
      tag = String.downcase(tag)
      primary = tag |> String.split(["-", "_"], parts: 2) |> hd()
      Enum.find(supported, &(&1 == tag)) || Enum.find(supported, &(&1 == primary))
    end)
  end

  @doc """
  The locale for a request (`conn`, or `nil` without one) in a realm with
  `settings` (`Realms.LocalizationSettings`): the first of `preferred`
  (explicit choices, best first), the `locale` cookie, and the tags in
  `Accept-Language` that the realm supports, or its default.
  """
  @spec for_request(Plug.Conn.t() | nil, [term()], map()) :: String.t()
  def for_request(conn, preferred, settings) do
    candidates = preferred ++ if(conn, do: from_conn(conn), else: [])

    candidates
    |> Enum.filter(&is_binary/1)
    |> pick(settings.supported_locales, settings.default_locale)
  end

  defp from_conn(conn) do
    cookies = Plug.Conn.fetch_cookies(conn).cookies

    accept =
      case Plug.Conn.get_req_header(conn, "accept-language") do
        [header | _] -> String.slice(header, 0, 500)
        [] -> nil
      end

    [cookies[cookie()] | parse_accept_language(accept)]
  end

  @doc "The cookie that keeps the language picker's choice."
  @spec cookie() :: String.t()
  def cookie, do: "locale"

  @doc """
  The tags in an `Accept-Language` header, best first. Tags with `q=0`
  are left out; at most 20 are read.
  """
  @spec parse_accept_language(String.t() | nil) :: [String.t()]
  def parse_accept_language(nil), do: []

  def parse_accept_language(header) do
    header
    |> String.split(",", trim: true)
    |> Enum.take(20)
    |> Enum.flat_map(&weighted/1)
    |> Enum.sort_by(fn {_tag, q} -> q end, :desc)
    |> Enum.map(fn {tag, _q} -> tag end)
  end

  defp weighted(part) do
    case String.split(String.trim(part), ";", parts: 2) do
      [tag] -> tag_with(tag, 1.0)
      [tag, params] -> tag_with(tag, quality(params))
    end
  end

  defp tag_with(tag, q) do
    if q > 0 and Regex.match?(~r/\A[A-Za-z]{1,8}(-[A-Za-z0-9]{1,8})*\z/, tag),
      do: [{tag, q}],
      else: []
  end

  defp quality(params) do
    with "q=" <> value <- String.trim(params),
         {q, ""} <- Float.parse(if(String.contains?(value, "."), do: value, else: value <> ".0")) do
      q
    else
      _invalid -> 1.0
    end
  end
end
