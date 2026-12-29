defmodule AuthmkOAuthProvider.Consents do
  @moduledoc """
  What a user has let a realm's clients see, for the account and admin
  consoles: authmk's OAuth provider consents, in the realm.

  Revoking a consent also ends the user's tokens for that client, so the
  client must ask again.
  """

  alias Authmk.Plugins.OAuthProvider
  alias AuthmkOAuthProvider.Auth
  alias AuthmkOAuthProvider.Realms.Realm

  @type consent :: %{
          client_id: String.t(),
          client_name: String.t() | nil,
          scopes: [String.t()],
          granted_at: DateTime.t()
        }

  @doc "A user's consents to the realm's clients, by client."
  @spec list(Realm.t(), String.t()) :: [consent()]
  def list(%Realm{id: realm_id}, user_id) do
    Auth
    |> OAuthProvider.list_consents(user_id, tenant: realm_id)
    |> Enum.map(
      &%{
        client_id: &1.client_id,
        client_name: &1.client_name,
        scopes: &1.scopes,
        granted_at: &1.created_at
      }
    )
    |> Enum.sort_by(& &1.client_id)
  end

  @doc """
  Revokes a user's consent to one of the realm's clients, with the access
  and refresh tokens the client has for them. `:ok` even when there was
  none.
  """
  @spec revoke(Realm.t(), String.t(), String.t()) :: :ok
  def revoke(%Realm{id: realm_id}, user_id, client_id) do
    case OAuthProvider.revoke_consent(Auth, user_id, client_id, tenant: realm_id) do
      :ok -> :ok
      {:error, %Authmk.Error{code: :consent_not_found}} -> :ok
    end
  end
end
