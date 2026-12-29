defmodule AuthmkOAuthProvider.Clients.Client do
  @moduledoc """
  A realm's OAuth client as admins see it: authmk's registration
  (`oauth_clients`) and the realm's settings for it
  (`AuthmkOAuthProvider.Clients.Settings`) together.

  `id` is authmk's record id; `client_id` is what relying parties send,
  unique within the realm. `secret` is set only right after the client is
  made or its secret is rotated: it is stored hashed and never shown again.
  """

  alias AuthmkOAuthProvider.Clients.Settings

  @enforce_keys [:id, :realm_id, :client_id]
  defstruct [
    :id,
    :realm_id,
    :client_id,
    :name,
    :kind,
    :token_endpoint_auth_method,
    :application_type,
    :client_uri,
    :logo_uri,
    :backchannel_logout_uri,
    :jwks_uri,
    :settings,
    :secret,
    :inserted_at,
    enabled: true,
    consent_required: false,
    require_pkce: true,
    redirect_uris: [],
    post_logout_redirect_uris: [],
    scopes: [],
    web_origins: [],
    standard_flow: true,
    service_accounts: false
  ]

  @type t :: %__MODULE__{}

  @doc "A client from authmk's record and the realm's settings (`nil`: none yet)."
  @spec new(struct(), Settings.t() | nil) :: t()
  def new(record, settings) do
    grants = list(record.grant_types)
    settings = settings || default_settings(record, grants)

    %__MODULE__{
      id: record.id,
      realm_id: record.reference_id,
      client_id: record.client_id,
      name: record.name,
      kind: settings.kind,
      token_endpoint_auth_method: record.token_endpoint_auth_method,
      application_type: record.application_type,
      client_uri: record.uri,
      logo_uri: record.icon,
      backchannel_logout_uri: record.backchannel_logout_uri,
      jwks_uri: record.jwks_uri,
      enabled: not record.disabled,
      consent_required: not record.skip_consent,
      require_pkce: record.require_pkce,
      redirect_uris: list(record.redirect_uris),
      post_logout_redirect_uris: list(record.post_logout_redirect_uris),
      scopes: list(record.scopes),
      web_origins: settings.web_origins || [],
      standard_flow: settings.standard_flow,
      service_accounts: settings.service_accounts,
      settings: settings,
      inserted_at: record.inserted_at
    }
  end

  # What a client without settings (from dynamic registration) does, from
  # its registration.
  defp default_settings(record, grants) do
    %Settings{
      client_id: record.id,
      realm_id: record.reference_id,
      kind: if(record.token_endpoint_auth_method == "none", do: :public, else: :confidential),
      standard_flow: "authorization_code" in grants,
      service_accounts: "client_credentials" in grants
    }
  end

  defp list(nil), do: []
  defp list(text), do: String.split(text, " ", trim: true)
end
