defmodule AuthmkOAuthProvider.Claims do
  @moduledoc """
  What a realm's tokens say, beyond authmk's protocol claims, in the shape
  relying parties already expect.

  ID tokens and user info (`claims/1`, authmk's `claims` option):

    * `profile`: `preferred_username` (the username, or else the email),
      and the standard claims the realm's user profile defines as
      attributes: `given_name`, `family_name`, `middle_name`, `nickname`,
      `website`, `gender`, `birthdate`, `zoneinfo`, `locale`;
    * `phone`: `phone_number` and `phone_number_verified`;
    * `address`: `address`, from the attributes `formatted`, `street`,
      `locality`, `region`, `postal_code`, and `country`.

  JWT access tokens (`access_token_claims/1`): `typ` (`Bearer`), the same
  user claims, `preferred_username` `service-account-{client_id}` for
  client credentials tokens, and `allowed-origins` (the client's web
  origins) with the `web-origins` scope, and with the `roles` scope the
  roles the user holds in the realm (`AuthmkOAuthProvider.Roles.effective/2`):
  `realm_access` (`{"roles": [...]}`) and `resource_access` (the same, by
  client id). Empty ones are left out.

  The realm's claim mappers then add theirs (`AuthmkOAuthProvider.Mappers`),
  and win over the claims above.

  The realm is the client's (`reference_id`). Claims an attribute doesn't
  have are left out.
  """

  alias AuthmkOAuthProvider.{Clients, Mappers, Realms, Roles}
  alias AuthmkOAuthProvider.Realms.{Profile, Realm}

  @profile ~w(given_name family_name middle_name nickname website gender birthdate zoneinfo
              locale)
  @phone ~w(phone_number phone_number_verified)
  @address %{
    "formatted" => "formatted",
    "street" => "street_address",
    "locality" => "locality",
    "region" => "region",
    "postal_code" => "postal_code",
    "country" => "country"
  }

  @doc "The claims every standard scope can add, for discovery."
  @spec supported() :: [String.t()]
  def supported, do: ["preferred_username" | @profile] ++ @phone ++ ["address"]

  @doc "Extra claims for ID tokens and user info."
  @spec claims(%{user: map(), client: map(), scopes: [String.t()]}) :: map()
  def claims(%{user: user, client: client, scopes: scopes}) do
    case realm(client) do
      nil ->
        %{}

      realm ->
        realm
        |> user_claims(user, scopes)
        |> Mappers.merge(Mappers.claims(realm, client, user, scopes, :id_token))
    end
  end

  @doc "Extra claims for JWT access tokens."
  @spec access_token_claims(map()) :: map()
  def access_token_claims(%{user: user, client: client, scopes: scopes}) do
    realm = realm(client)

    %{"typ" => "Bearer"}
    |> Map.merge(subject_claims(realm, user, client, scopes))
    |> Map.merge(origins(client, scopes))
    |> Map.merge(roles(realm, user, scopes))
    |> Mappers.merge(mapped(realm, client, user, scopes))
  end

  defp mapped(nil, _client, _user, _scopes), do: %{}

  defp mapped(realm, client, user, scopes),
    do: Mappers.claims(realm, client, user, scopes, :access_token)

  defp roles(%Realm{} = realm, %{id: user_id}, scopes) do
    if "roles" in scopes do
      %{realm: realm_roles, clients: clients} = Roles.effective(realm, user_id)

      %{}
      |> merge_if(realm_roles != [], fn -> %{"realm_access" => %{"roles" => realm_roles}} end)
      |> merge_if(clients != %{}, fn ->
        %{"resource_access" => Map.new(clients, fn {id, names} -> {id, %{"roles" => names}} end)}
      end)
    else
      %{}
    end
  end

  defp roles(_realm, _user, _scopes), do: %{}

  defp subject_claims(nil, _user, _client, _scopes), do: %{}

  defp subject_claims(_realm, nil, client, _scopes),
    do: %{"preferred_username" => "service-account-" <> client.client_id}

  defp subject_claims(realm, user, _client, scopes) do
    realm
    |> user_claims(user, scopes)
    |> Map.merge(
      if("profile" in scopes, do: %{"name" => user.name}, else: %{})
      |> Map.merge(
        if("email" in scopes,
          do: %{"email" => user.email, "email_verified" => user.email_verified},
          else: %{}
        )
      )
    )
    |> reject_nil()
  end

  defp user_claims(realm, user, scopes) do
    wanted? = &(&1 in scopes)
    values = if Enum.any?(~w(profile phone address), wanted?), do: Profile.values(realm, user.id)

    %{}
    |> merge_if(wanted?.("profile"), fn ->
      Map.put(single(values, @profile), "preferred_username", username(user))
    end)
    |> merge_if(wanted?.("phone"), fn -> phone(values) end)
    |> merge_if(wanted?.("address"), fn -> address(values) end)
    |> reject_nil()
  end

  defp username(user), do: Map.get(user, :username) || user.email

  defp single(values, names) do
    for name <- names, value = first(values, name), value != nil, into: %{}, do: {name, value}
  end

  defp phone(values) do
    values
    |> single(@phone)
    |> Map.update("phone_number_verified", nil, &(&1 in ["true", true]))
    |> reject_nil()
  end

  defp address(values) do
    address =
      for {attribute, claim} <- @address,
          value = first(values, attribute),
          value != nil,
          into: %{},
          do: {claim, value}

    if address == %{}, do: %{}, else: %{"address" => address}
  end

  defp first(values, name) do
    case Map.get(values, name) do
      [value | _] -> value
      _none -> nil
    end
  end

  defp origins(client, scopes) do
    if "web-origins" in scopes do
      settings = Clients.settings(client.reference_id, client.client_id)
      web_origins = if settings, do: settings.web_origins, else: []
      redirect_uris = String.split(client.redirect_uris || "", " ", trim: true)
      %{"allowed-origins" => Clients.allowed_origins(web_origins, redirect_uris)}
    else
      %{}
    end
  end

  defp realm(%{reference_id: id}) when is_binary(id) do
    case Realms.get(id) do
      %Realm{} = realm -> realm
      nil -> nil
    end
  end

  defp realm(_client), do: nil

  defp merge_if(claims, true, more), do: Map.merge(claims, more.())
  defp merge_if(claims, false, _more), do: claims

  defp reject_nil(map), do: Map.reject(map, fn {_key, value} -> is_nil(value) end)
end
