defmodule AuthmkOAuthProvider.Clients do
  @moduledoc """
  A realm's OAuth clients: made, changed, turned off, and deleted by
  admins.

  authmk's OAuth provider keeps each client's registration (`oauth_clients`,
  with the realm as tenant: `client_id` is unique per realm, and the secret
  is stored hashed). The realm's settings for it are in
  `realm_client_settings` (`Clients.Settings`). `Clients.Client` is both
  together.

  Attributes (string or atom keys):

    * `client_id` (default: a random one), `name`, `client_uri`, `logo_uri`;
    * `kind`: `"confidential"` (default), `"public"`, or `"bearer_only"`.
      Set when the client is made;
    * `token_endpoint_auth_method` for confidential clients:
      `client_secret_basic` (default), `client_secret_post`, or
      `private_key_jwt` (with `jwks_uri`);
    * `redirect_uris`, `post_logout_redirect_uris`, `web_origins`, `scopes`
      (default: every scope the server knows), `backchannel_logout_uri`;
    * `standard_flow`, `service_accounts`, `consent_required`,
      `require_pkce` (confidential clients only may turn it off), `enabled`;
    * token lifetimes, `signing_algorithm`, `require_par`
      (`Clients.Settings`).
  """

  import Ecto.Query, only: [from: 2]

  alias Authmk.{Context, Store}
  alias Authmk.Plugins.OAuthProvider
  # authmk has no public server-side API for changing a client or rotating
  # its secret yet (ROADMAP §3, A21): until then, its own functions.
  alias Authmk.Plugins.OAuthProvider.Clients, as: Registrations
  alias AuthmkOAuthProvider.{Auth, Realms, Repo}
  alias AuthmkOAuthProvider.Clients.{Client, Settings}
  alias AuthmkOAuthProvider.Realms.Realm
  alias Ecto.Changeset

  @kinds %{"confidential" => :confidential, "public" => :public, "bearer_only" => :bearer_only}
  @secret_methods ["client_secret_basic", "client_secret_post", "private_key_jwt"]

  @doc "The realm's clients, by `client_id`."
  @spec list(Realm.t()) :: [Client.t()]
  def list(%Realm{} = realm) do
    ctx = ctx(realm)

    records =
      Store.list(
        ctx,
        :oauth_client,
        from(c in Store.module(ctx, :oauth_client),
          where: c.reference_id == ^realm.id,
          order_by: c.client_id
        )
      )

    settings =
      Repo.all(from(s in Settings, where: s.realm_id == ^realm.id))
      |> Map.new(&{&1.client_id, &1})

    Enum.map(records, &Client.new(&1, settings[&1.id]))
  end

  @doc "The realm's client with this `client_id`, or `nil`."
  @spec get(Realm.t(), String.t()) :: Client.t() | nil
  def get(%Realm{} = realm, client_id) when is_binary(client_id) do
    case record(realm, client_id) do
      nil -> nil
      record -> Client.new(record, Repo.get(Settings, record.id))
    end
  end

  @doc """
  The settings of a realm's client by `client_id`, or `nil` when it has
  none (or doesn't exist). One query: for request hooks.
  """
  @spec settings(String.t(), String.t()) :: Settings.t() | nil
  def settings(realm_id, client_id) when is_binary(realm_id) and is_binary(client_id) do
    module = Store.module(Realms.ctx(), :oauth_client)

    Repo.one(
      from(s in Settings,
        join: c in ^module,
        on: c.id == s.client_id,
        where: c.reference_id == ^realm_id and c.client_id == ^client_id
      )
    )
  end

  def settings(_realm_id, _client_id), do: nil

  @doc """
  Makes a client in the realm. Returns it with its `secret` (confidential
  and bearer-only clients that use one), which is never shown again.
  """
  @spec create(Realm.t(), map()) :: {:ok, Client.t()} | {:error, Changeset.t()}
  def create(%Realm{} = realm, attrs) do
    attrs = stringify(attrs)
    kind = Map.get(@kinds, attrs["kind"] || "confidential")

    changeset =
      %Settings{realm_id: realm.id, kind: kind || :confidential}
      |> Settings.changeset(attrs)
      |> validate_kind(attrs["kind"], kind)

    with {:ok, settings} <- Changeset.apply_action(changeset, :insert) do
      Repo.transact(fn -> insert(realm, attrs, settings, changeset) end)
    end
  end

  defp insert(realm, attrs, settings, changeset) do
    opts = [
      tenant: realm.id,
      client_id: attrs["client_id"],
      skip_consent: attrs["consent_required"] not in [true, "true"]
    ]

    with {:ok, metadata} <- metadata(attrs, settings, %{}, changeset),
         {:ok, registered} <- registration(OAuthProvider.create_client(Auth, metadata, opts)),
         record = record(realm, registered.client_id),
         {:ok, _record} <- set_enabled_record(realm, record, attrs["enabled"]),
         {:ok, settings} <- Repo.insert(%{settings | client_id: record.id}) do
      client = Client.new(record(realm, record.client_id), settings)
      {:ok, %{client | secret: registered[:client_secret]}}
    else
      {:error, %Changeset{} = error} -> {:error, error}
      {:error, message} -> {:error, Changeset.add_error(changeset, :registration, message)}
    end
  end

  @doc "Changes a client. Its kind and `client_id` stay."
  @spec update(Client.t(), map()) :: {:ok, Client.t()} | {:error, Changeset.t()}
  def update(%Client{} = client, attrs) do
    attrs = stringify(attrs) |> Map.drop(["kind", "client_id", "token_endpoint_auth_method"])
    realm = Realms.get(client.realm_id)
    record = record(realm, client.client_id)
    changeset = Settings.changeset(client.settings, attrs)

    with {:ok, settings} <- Changeset.apply_action(changeset, :update) do
      Repo.transact(fn -> change(realm, record, client, attrs, settings, changeset) end)
    end
  end

  defp change(realm, record, client, attrs, settings, changeset) do
    ctx = ctx(realm)

    with {:ok, metadata} <- metadata(attrs, settings, current(client), changeset),
         {:ok, record} <- registration(Registrations.update(ctx, record, metadata)),
         {:ok, record} <- set_consent(ctx, record, attrs["consent_required"]),
         {:ok, record} <- set_enabled_record(realm, record, attrs["enabled"]),
         # Clients from dynamic registration get their settings now.
         {:ok, settings} <- Repo.insert_or_update(changeset) do
      {:ok, Client.new(record, settings)}
    else
      {:error, %Changeset{} = error} -> {:error, error}
      {:error, message} -> {:error, Changeset.add_error(changeset, :registration, message)}
    end
  end

  @doc "Turns a client on or off. Turned-off clients get no tokens, and theirs stop working."
  @spec set_enabled(Client.t(), boolean()) :: {:ok, Client.t()} | {:error, Changeset.t()}
  def set_enabled(%Client{} = client, enabled), do: update(client, %{"enabled" => enabled})

  @doc """
  A new secret for a client that uses one, returned in `secret`. The old
  one stops working at once.
  """
  @spec rotate_secret(Client.t()) :: {:ok, Client.t()} | {:error, :no_secret}
  def rotate_secret(%Client{} = client) do
    realm = Realms.get(client.realm_id)

    case Registrations.rotate_secret(ctx(realm), record(realm, client.client_id)) do
      {:ok, record, secret} -> {:ok, %{Client.new(record, client.settings) | secret: secret}}
      {:error, _code, _description} -> {:error, :no_secret}
    end
  end

  @doc "Deletes a client, with its tokens, consents, and settings."
  @spec delete(Client.t()) :: :ok
  def delete(%Client{} = client) do
    realm = Realms.get(client.realm_id)

    case record(realm, client.client_id) do
      nil ->
        :ok

      record ->
        {:ok, _record} = Store.delete(ctx(realm), :oauth_client, record)
        :ok
    end
  end

  @doc """
  authmk's `client_options`: a realm client's token lifetimes, signing
  algorithm, and whether it must push its authorization requests. What the
  client doesn't set comes from the realm (`Realms.OAuthSettings`).
  """
  @spec options(map(), Context.t()) :: keyword()
  def options(%{reference_id: realm_id} = client, _ctx) when is_binary(realm_id) do
    realm = Realms.oauth_settings(realm_id)
    settings = Repo.get(Settings, client.id) || %Settings{}
    access = settings.access_token_lifespan || realm.access_token_lifespan

    [
      access_token_expires_in: access,
      id_token_expires_in: settings.id_token_lifespan || realm.id_token_lifespan || access,
      code_expires_in: settings.code_lifespan || realm.code_lifespan,
      refresh_token_expires_in: settings.refresh_token_lifespan || realm.refresh_token_lifespan,
      signing_algorithm: settings.signing_algorithm,
      require_pushed_authorization_requests: settings.require_par
    ]
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
  end

  def options(_client, _ctx), do: []

  @doc """
  The origins of a client's browser code: its web origins, with `"+"`
  standing for the origins of its redirect URIs.
  """
  @spec allowed_origins([String.t()], [String.t()]) :: [String.t()]
  def allowed_origins(web_origins, redirect_uris) do
    web_origins
    |> Enum.flat_map(fn
      "+" -> Enum.flat_map(redirect_uris, &origin/1)
      origin -> [origin]
    end)
    |> Enum.uniq()
  end

  defp origin(uri) do
    case URI.parse(uri) do
      %URI{scheme: scheme, host: host, port: port} when scheme in ["http", "https"] ->
        default = URI.default_port(scheme)
        [scheme <> "://" <> host <> if(port == default, do: "", else: ":#{port}")]

      _other ->
        []
    end
  end

  ## authmk

  @doc false
  # An authmk context for server-side work on the realm's clients.
  @spec ctx(Realm.t()) :: Context.t()
  def ctx(%Realm{id: id}) do
    %{Realms.ctx() | tenant: id}
    |> Context.put_private(:oauth_provider_plugin, OAuthProvider)
  end

  defp record(%Realm{} = realm, client_id) do
    ctx = ctx(realm)

    Store.one(
      ctx,
      :oauth_client,
      from(c in Store.module(ctx, :oauth_client),
        where: c.reference_id == ^realm.id and c.client_id == ^client_id
      )
    )
  end

  # The client's registration as RFC 7591 metadata, for `update`.
  defp current(%Client{} = client) do
    %{
      "client_name" => client.name,
      "client_uri" => client.client_uri,
      "logo_uri" => client.logo_uri,
      "redirect_uris" => client.redirect_uris,
      "post_logout_redirect_uris" => client.post_logout_redirect_uris,
      "scopes" => client.scopes,
      "application_type" => client.application_type,
      "backchannel_logout_uri" => client.backchannel_logout_uri,
      "jwks_uri" => client.jwks_uri,
      "require_pkce" => client.require_pkce,
      "token_endpoint_auth_method" => client.token_endpoint_auth_method
    }
  end

  # Admin attributes -> authmk's registration metadata.
  defp metadata(attrs, %Settings{} = settings, current, changeset) do
    attrs = Map.merge(current, attrs)
    method = auth_method(settings.kind, attrs["token_endpoint_auth_method"])

    grants = registered_grants(settings)

    cond do
      method == nil ->
        {:error, Changeset.add_error(changeset, :token_endpoint_auth_method, "is not supported")}

      method == "none" and not settings.standard_flow ->
        {:error, Changeset.add_error(changeset, :standard_flow, "a public client needs it")}

      true ->
        {:ok,
         %{
           "client_name" => attrs["name"] || attrs["client_name"],
           "client_uri" => attrs["client_uri"],
           "logo_uri" => attrs["logo_uri"],
           "redirect_uris" => List.wrap(attrs["redirect_uris"]),
           "post_logout_redirect_uris" => List.wrap(attrs["post_logout_redirect_uris"]),
           "scope" => scope(attrs["scopes"]),
           "grant_types" => grants,
           "response_types" => if("authorization_code" in grants, do: ["code"], else: []),
           "token_endpoint_auth_method" => method,
           "application_type" => attrs["application_type"] || "web",
           "backchannel_logout_uri" => attrs["backchannel_logout_uri"],
           "jwks_uri" => attrs["jwks_uri"],
           "require_pkce" => attrs["require_pkce"] not in [false, "false"]
         }
         |> Map.reject(fn {_key, value} -> value in [nil, ""] end)}
    end
  end

  # authmk needs a grant: clients that get no tokens (bearer-only ones)
  # are refused them by Realms.Policy.
  defp registered_grants(settings) do
    case Settings.grants(settings) do
      [] -> ["client_credentials"]
      grants -> grants
    end
  end

  defp auth_method(:public, _method), do: "none"
  defp auth_method(_kind, nil), do: "client_secret_basic"
  defp auth_method(_kind, method) when method in @secret_methods, do: method
  defp auth_method(_kind, _method), do: nil

  defp scope(nil), do: nil
  defp scope([]), do: nil
  defp scope(scopes) when is_list(scopes), do: Enum.join(scopes, " ")
  defp scope(scopes) when is_binary(scopes), do: scopes

  defp validate_kind(changeset, given, nil) when not is_nil(given),
    do: Changeset.add_error(changeset, :kind, "must be confidential, public, or bearer_only")

  defp validate_kind(changeset, _given, _kind), do: changeset

  defp registration({:ok, result}), do: {:ok, result}
  defp registration({:error, %Authmk.Error{message: message}}), do: {:error, message}
  defp registration({:error, _code, description}), do: {:error, description}

  defp set_consent(_ctx, record, nil), do: {:ok, record}

  defp set_consent(ctx, record, required),
    do: Store.update(ctx, :oauth_client, record, %{skip_consent: required in [false, "false"]})

  defp set_enabled_record(_realm, record, nil), do: {:ok, record}

  defp set_enabled_record(realm, record, enabled) do
    ctx = ctx(realm)

    with {:ok, record} <-
           Store.update(ctx, :oauth_client, record, %{disabled: enabled in [false, "false"]}) do
      _ = Registrations.forget(ctx, record)
      {:ok, record}
    end
  end

  defp stringify(attrs), do: Map.new(attrs, fn {key, value} -> {to_string(key), value} end)
end
