defmodule AuthmkOAuthProvider.Emails do
  @moduledoc """
  Sends authmk's emails (email verification, password reset, email change,
  account deletion, sign-in links and codes, new sign-in alerts) for the realm they are about, from our own templates
  (`AuthmkOAuthProviderWeb.EmailTemplates`): in the recipient's language,
  with the realm's branding.

  The sender is the realm's (`Realms.EmailSettings`) or the server's
  (`[email] from_address`); the name defaults to the realm's display name.
  They go through the realm's own SMTP server when it has one and the
  server allows it (`[email] realm_servers`), otherwise through the
  server's (`[email] delivery = "smtp"`). With neither, nothing is sent
  and a warning is logged.

  The SMTP server's certificate is verified against the system's CA
  certificates. Logs never carry addresses, links, or the SMTP server's
  replies (they can quote addresses): only what kind of email it was and
  why it wasn't sent.

  `config/dev.exs` and `config/test.exs` pin the mailer's adapter
  (`Swoosh.Adapters.Local`, `Swoosh.Adapters.Test`), which then wins over
  all of the above.
  """

  require Logger

  alias Authmk.Context
  alias AuthmkOAuthProvider.{Config, Locales, Mailer, Realms}
  alias AuthmkOAuthProvider.Realms.{EmailSettings, Realm, Resolver}
  alias AuthmkOAuthProviderWeb.EmailTemplates

  @type kind ::
          :verification
          | :reset_password
          | :change_email
          | :change_email_confirmation
          | :delete_account
          | :magic_link
          | :email_code
          | :login_alert

  @doc """
  Sends an email of `kind` with the data authmk's callback got. `:ok`, or
  `{:error, reason}` when it wasn't sent (already logged).
  """
  @spec deliver(kind(), map(), Context.t()) :: :ok | {:error, :disabled | :failed}
  def deliver(kind, data, %Context{} = ctx) do
    realm = Resolver.context_realm(ctx)
    settings = realm && Realms.email_settings(realm)
    email_config = Config.get().email

    # config/dev.exs and config/test.exs pin an adapter: it wins.
    opts = if pinned?(), do: [], else: transport(email_config, settings)

    case opts do
      :none ->
        Logger.warning("#{kind} email not sent: no SMTP server ([email] delivery is \"none\")")
        {:error, :disabled}

      opts ->
        kind
        |> build(data, ctx, realm, sender(email_config, realm, settings))
        |> reply_to(settings)
        |> Mailer.deliver(opts)
        |> result(kind)
    end
  end

  # Our own templates: in the recipient's language (the page's `locale`
  # field, the locale cookie, Accept-Language, the realm's default), with
  # the realm's branding.
  defp build(kind, data, ctx, realm, from) do
    {name, branding, locale} = presentation(realm, ctx)

    email =
      case kind do
        :email_code ->
          EmailTemplates.render_code(kind, data.otp, name, branding, locale)

        :change_email_confirmation ->
          details = [new_email: data.new_email]
          EmailTemplates.render(kind, data.url, name, branding, locale, details)

        _link ->
          EmailTemplates.render(kind, data.url, name, branding, locale, data[:details] || [])
      end

    to = recipient(kind, data)

    Swoosh.Email.new(to: to, from: from, subject: email.subject)
    |> Swoosh.Email.text_body(email.text)
    |> Swoosh.Email.html_body(email.html)
  end

  defp recipient(:change_email, data), do: data.new_email
  defp recipient(kind, data) when kind in [:magic_link, :email_code], do: data.email
  defp recipient(_kind, data), do: data.user.email

  defp presentation(nil, _ctx),
    do:
      {Config.get().email.from_name || URI.parse(Config.get().server.public_url).host, nil, "en"}

  defp presentation(%Realm{} = realm, ctx) do
    preferred = [page_locale(ctx.raw_params)]
    locale = Locales.for_request(ctx.conn, preferred, Realms.localization_settings(realm))
    {realm_name(realm), Realms.branding(realm), locale}
  end

  defp page_locale(%{"locale" => locale}), do: locale
  defp page_locale(_params), do: nil

  defp reply_to(email, %EmailSettings{reply_to: address}) when is_binary(address),
    do: Swoosh.Email.reply_to(email, address)

  defp reply_to(email, _settings), do: email

  defp result({:ok, _receipt}, _kind), do: :ok

  defp result({:error, reason}, kind) do
    Logger.warning("#{kind} email not sent: #{describe(reason)}")
    {:error, :failed}
  end

  # gen_smtp's errors: {type, host, message}. The message is the server's
  # reply, which can quote addresses: only the type is logged.
  defp describe({type, _host, _message}) when is_atom(type), do: "SMTP #{type}"
  defp describe({type, _message}) when is_atom(type), do: "SMTP #{type}"
  defp describe(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp describe(_reason), do: "the mailer failed"

  @doc """
  The sender: `{name, address}`, or the address alone. The realm's address
  and name come first, then the server's; a realm's name defaults to its
  display name.
  """
  @spec sender(map(), Realm.t() | nil, EmailSettings.t() | nil) ::
          {String.t(), String.t()} | String.t()
  def sender(email_config, realm, settings) do
    settings = settings || %EmailSettings{}
    address = settings.from_address || email_config.from_address || fallback_address()
    name = settings.from_name || realm_name(realm) || email_config.from_name

    if name, do: {name, address}, else: address
  end

  defp realm_name(nil), do: nil
  defp realm_name(%Realm{} = realm), do: realm.display_name || realm.name

  # Only reachable with a pinned adapter (development): [email] requires
  # from_address for smtp.
  defp fallback_address, do: "no-reply@" <> URI.parse(Config.get().server.public_url).host

  @doc """
  The mailer options for a realm's emails (`settings`, or `nil` outside a
  realm): its own SMTP server, the server's, or `:none`.
  """
  @spec transport(map(), EmailSettings.t() | nil) :: keyword() | :none
  def transport(email_config, settings) do
    cond do
      settings != nil and settings.smtp_host != nil and email_config.realm_servers ->
        smtp(
          settings.smtp_host,
          settings.smtp_port,
          settings.smtp_security,
          settings.smtp_username,
          EmailSettings.smtp_password(settings),
          email_config.timeout
        )

      email_config.delivery == :smtp ->
        smtp(
          email_config.host,
          email_config.port,
          email_config.security,
          email_config.username,
          email_config.password && Config.Secret.value(email_config.password),
          email_config.timeout
        )

      true ->
        :none
    end
  end

  defp pinned?,
    do: Keyword.has_key?(Application.get_env(:authmk_oauth_provider, Mailer, []), :adapter)

  @doc false
  @spec smtp(String.t(), pos_integer(), atom(), String.t() | nil, String.t() | nil, pos_integer()) ::
          keyword()
  def smtp(host, port, security, username, password, timeout) do
    [
      adapter: Swoosh.Adapters.SMTP,
      relay: host,
      port: port,
      # The relay is the server to talk to, not a domain to look up.
      no_mx_lookups: true,
      retries: 1,
      timeout: timeout
    ] ++ credentials(username, password) ++ security(security, host)
  end

  defp credentials(nil, _password), do: [auth: :never]

  defp credentials(username, password),
    do: [auth: :always, username: username, password: password || ""]

  defp security(:starttls, host), do: [ssl: false, tls: :always, tls_options: tls_options(host)]
  defp security(:tls, host), do: [ssl: true, tls: :never, sockopts: tls_options(host)]
  defp security(:none, _host), do: [ssl: false, tls: :never]

  defp tls_options(host) do
    [
      versions: [:"tlsv1.2", :"tlsv1.3"],
      verify: :verify_peer,
      cacerts: :public_key.cacerts_get(),
      depth: 10,
      customize_hostname_check: [match_fun: :public_key.pkix_verify_hostname_match_fun(:https)]
    ] ++ server_name(host)
  end

  # No SNI for an IP address; the certificate is checked against the
  # address then.
  defp server_name(host) do
    case :inet.parse_strict_address(String.to_charlist(host)) do
      {:ok, _ip} -> []
      {:error, _reason} -> [server_name_indication: String.to_charlist(host)]
    end
  end
end
