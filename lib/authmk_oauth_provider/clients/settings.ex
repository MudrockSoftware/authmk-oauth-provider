defmodule AuthmkOAuthProvider.Clients.Settings do
  @moduledoc """
  A realm client's settings beyond its OAuth registration (which authmk
  keeps in `oauth_clients`).

    * `kind`: `:confidential` (authenticates with a secret or signed
      assertions), `:public` (no secret: browser and native apps), or
      `:bearer_only` (an API: it checks tokens, but never gets any).
    * `standard_flow`: the authorization code flow. `service_accounts`: the
      client credentials grant, for confidential clients.
    * `web_origins`: the origins the client's browser code runs on, put in
      its access tokens' `allowed-origins` claim (with the `web-origins`
      scope). `"+"` means the origins of its redirect URIs.
    * Token lifetimes in seconds, and the signing algorithm of its tokens;
      `nil` takes the realm's (`AuthmkOAuthProvider.Realms.OAuthSettings`).
    * `require_par`: authorization requests must be pushed first (RFC 9126).

  Clients made through dynamic registration have no settings until an admin
  changes them, and get the defaults below.
  """

  use Ecto.Schema

  import Ecto.Changeset

  @primary_key {:client_id, Ecto.UUID, autogenerate: false}
  @timestamps_opts [type: :utc_datetime]

  @type t :: %__MODULE__{}

  @algorithms ["RS256", "ES256", "EdDSA"]
  @day 86_400

  schema "realm_client_settings" do
    field :realm_id, Ecto.UUID
    field :kind, Ecto.Enum, values: [:confidential, :public, :bearer_only], default: :confidential
    field :web_origins, AuthmkOAuthProvider.Clients.SpaceList, default: []
    field :standard_flow, :boolean, default: true
    field :service_accounts, :boolean, default: false
    field :access_token_lifespan, :integer
    field :id_token_lifespan, :integer
    field :refresh_token_lifespan, :integer
    field :code_lifespan, :integer
    field :signing_algorithm, :string
    field :require_par, :boolean, default: false

    timestamps()
  end

  @fields ~w(web_origins standard_flow service_accounts access_token_lifespan id_token_lifespan
             refresh_token_lifespan code_lifespan signing_algorithm require_par)a

  @doc "The signing algorithms a client may choose."
  @spec algorithms() :: [String.t()]
  def algorithms, do: @algorithms

  @doc "Changes to a client's settings. Its kind is set when it is made."
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(settings, attrs) do
    settings
    |> cast(attrs, @fields)
    |> validate_required([:kind, :standard_flow, :service_accounts, :require_par])
    |> validate_web_origins()
    |> validate_number(:access_token_lifespan, greater_than: 0, less_than_or_equal_to: @day)
    |> validate_number(:id_token_lifespan, greater_than: 0, less_than_or_equal_to: @day)
    |> validate_number(:refresh_token_lifespan, greater_than: 0)
    |> validate_number(:code_lifespan, greater_than: 0, less_than_or_equal_to: 600)
    |> validate_inclusion(:signing_algorithm, @algorithms)
    |> validate_kind()
  end

  defp validate_web_origins(changeset) do
    validate_change(changeset, :web_origins, fn :web_origins, origins ->
      case Enum.reject(origins, &(&1 == "+" or origin?(&1))) do
        [] -> []
        [bad | _] -> [web_origins: "#{bad} is not an origin (scheme://host[:port])"]
      end
    end)
  end

  @doc "Whether `value` is an http(s) origin, without a path."
  @spec origin?(String.t()) :: boolean()
  def origin?(value) do
    case URI.new(value) do
      {:ok, %URI{scheme: scheme, host: host, path: nil, query: nil, fragment: nil}}
      when scheme in ["http", "https"] and host not in [nil, ""] ->
        String.length(value) <= 2_000

      _other ->
        false
    end
  end

  defp validate_kind(changeset) do
    case get_field(changeset, :kind) do
      :bearer_only ->
        changeset
        |> put_change(:standard_flow, false)
        |> put_change(:service_accounts, false)

      :public ->
        validate_change(changeset, :service_accounts, &public_service_accounts/2)

      :confidential ->
        changeset
    end
  end

  defp public_service_accounts(:service_accounts, true),
    do: [service_accounts: "needs a confidential client"]

  defp public_service_accounts(:service_accounts, _off), do: []

  @doc """
  The grants the settings allow, or `:any` for clients without settings
  (authmk's registration decides).
  """
  @spec grants(t() | nil) :: :any | [String.t()]
  def grants(nil), do: :any

  def grants(%__MODULE__{} = settings) do
    if(settings.standard_flow, do: ["authorization_code", "refresh_token"], else: []) ++
      if(settings.service_accounts, do: ["client_credentials"], else: [])
  end
end
