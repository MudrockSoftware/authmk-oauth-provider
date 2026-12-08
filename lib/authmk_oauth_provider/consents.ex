defmodule AuthmkOAuthProvider.Consents do
  @moduledoc """
  What a user has let a realm's clients see: the consents authmk's OAuth
  provider stores (`oauth_consents`), listed and revoked for the account
  and admin consoles.

  Revoking a consent also ends the user's tokens for that client, so the
  client must ask again.
  """

  import Ecto.Query, only: [from: 2, dynamic: 2]

  alias Authmk.Store
  alias AuthmkOAuthProvider.Clients
  alias AuthmkOAuthProvider.Realms.Realm

  @type consent :: %{
          client_id: String.t(),
          client_name: String.t() | nil,
          scopes: [String.t()],
          granted_at: DateTime.t()
        }

  @doc "A user's consents to the realm's clients, by client."
  @spec list(Realm.t(), String.t()) :: [consent()]
  def list(%Realm{} = realm, user_id) do
    ctx = Clients.ctx(realm)
    consents = Store.module(ctx, :oauth_consent)
    clients = Store.module(ctx, :oauth_client)

    Store.list(
      ctx,
      :oauth_consent,
      from(consent in consents,
        join: client in ^clients,
        on: client.id == consent.oauth_client_id,
        where: consent.user_id == ^user_id and client.reference_id == ^realm.id,
        order_by: client.client_id,
        select: %{
          client_id: client.client_id,
          client_name: client.name,
          scopes: consent.scopes,
          granted_at: consent.inserted_at
        }
      )
    )
    |> Enum.map(&%{&1 | scopes: String.split(&1.scopes, " ", trim: true)})
  end

  @doc """
  Revokes a user's consent to one of the realm's clients, with the access
  and refresh tokens the client has for them. `:ok` even when there was
  none.
  """
  @spec revoke(Realm.t(), String.t(), String.t()) :: :ok
  def revoke(%Realm{} = realm, user_id, client_id) do
    case Clients.get(realm, client_id) do
      nil ->
        :ok

      client ->
        ctx = Clients.ctx(realm)
        by = dynamic([r], r.user_id == ^user_id and r.oauth_client_id == ^client.id)

        for model <- [:oauth_consent, :oauth_access_token, :oauth_refresh_token],
            do: Store.delete_all(ctx, model, by)

        :ok
    end
  end
end
