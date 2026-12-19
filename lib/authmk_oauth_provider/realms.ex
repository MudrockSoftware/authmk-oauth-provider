defmodule AuthmkOAuthProvider.Realms do
  @moduledoc """
  Realms: created, renamed, disabled, and deleted at runtime.

  A realm is an authmk organization (`Authmk.Plugins.Organization`) plus
  the realm's settings (`Realms.Realm`, `Realms.PasswordPolicy`,
  `Realms.BruteForcePolicy`). The realm's id is its organization's id.
  Users are server-wide and join realms as members (`Realms.Members`).

  The `master` realm is created when the server first starts
  (`ensure_master/0`); it can't be renamed, disabled, or deleted.
  """

  import Ecto.Query

  alias Authmk.Context
  alias Authmk.Plugins.{JWT, Organization}
  alias AuthmkOAuthProvider.{Auth, Config, Repo}

  alias AuthmkOAuthProvider.Realms.{
    Branding,
    BruteForcePolicy,
    EmailSettings,
    LocalizationSettings,
    LoginSettings,
    OAuthSettings,
    PasswordPolicy,
    Realm
  }

  @master "master"

  @doc "The name of the master realm."
  @spec master() :: String.t()
  def master, do: @master

  @doc "The realm with this id, or `nil`."
  @spec get(String.t()) :: Realm.t() | nil
  def get(id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> Repo.get(Realm, id)
      :error -> nil
    end
  end

  @doc "The realm with this name, or `nil`."
  @spec get_by_name(String.t()) :: Realm.t() | nil
  def get_by_name(name) when is_binary(name), do: Repo.get_by(Realm, name: String.downcase(name))

  @doc "Every realm, by name."
  @spec list() :: [Realm.t()]
  def list, do: Repo.all(from(realm in Realm, order_by: realm.name))

  @doc "The realm's password policy."
  @spec password_policy(Realm.t()) :: PasswordPolicy.t()
  def password_policy(%Realm{id: id}), do: Repo.get!(PasswordPolicy, id)

  @doc "The realm's brute-force policy."
  @spec brute_force_policy(Realm.t()) :: BruteForcePolicy.t()
  def brute_force_policy(%Realm{id: id}), do: Repo.get!(BruteForcePolicy, id)

  @doc "The realm's email settings (empty ones when the realm has none)."
  @spec email_settings(Realm.t()) :: EmailSettings.t()
  def email_settings(%Realm{id: id}),
    do: Repo.get(EmailSettings, id) || %EmailSettings{realm_id: id}

  @doc "The realm's languages (the defaults when the realm has none)."
  @spec localization_settings(Realm.t()) :: LocalizationSettings.t()
  def localization_settings(%Realm{id: id}),
    do: Repo.get(LocalizationSettings, id) || %LocalizationSettings{realm_id: id}

  @doc "Changes a realm's languages."
  @spec update_localization_settings(Realm.t(), map()) ::
          {:ok, LocalizationSettings.t()} | {:error, Ecto.Changeset.t()}
  def update_localization_settings(%Realm{} = realm, attrs) do
    realm
    |> localization_settings()
    |> LocalizationSettings.changeset(attrs)
    |> Repo.insert_or_update()
  end

  @doc "The realm's login settings (the defaults when the realm has none)."
  @spec login_settings(Realm.t() | String.t()) :: LoginSettings.t()
  def login_settings(%Realm{id: id}), do: login_settings(id)

  def login_settings(id) when is_binary(id),
    do: Repo.get(LoginSettings, id) || %LoginSettings{realm_id: id}

  @doc "Changes a realm's login settings."
  @spec update_login_settings(Realm.t(), map()) ::
          {:ok, LoginSettings.t()} | {:error, Ecto.Changeset.t()}
  def update_login_settings(%Realm{} = realm, attrs) do
    realm
    |> login_settings()
    |> LoginSettings.changeset(attrs)
    |> Repo.insert_or_update()
  end

  @doc "The realm's branding (none when the realm has set none)."
  @spec branding(Realm.t()) :: Branding.t()
  def branding(%Realm{id: id}), do: Repo.get(Branding, id) || %Branding{realm_id: id}

  @doc "Changes a realm's branding."
  @spec update_branding(Realm.t(), map()) :: {:ok, Branding.t()} | {:error, Ecto.Changeset.t()}
  def update_branding(%Realm{} = realm, attrs) do
    realm
    |> branding()
    |> Branding.changeset(attrs)
    |> Repo.insert_or_update()
  end

  @doc "The realm's OAuth settings (the defaults when the realm has none)."
  @spec oauth_settings(Realm.t() | String.t()) :: OAuthSettings.t()
  def oauth_settings(%Realm{id: id}), do: oauth_settings(id)

  def oauth_settings(id) when is_binary(id),
    do: Repo.get(OAuthSettings, id) || %OAuthSettings{realm_id: id}

  @doc "Changes a realm's OAuth settings."
  @spec update_oauth_settings(Realm.t(), map()) ::
          {:ok, OAuthSettings.t()} | {:error, Ecto.Changeset.t()}
  def update_oauth_settings(%Realm{} = realm, attrs) do
    realm
    |> oauth_settings()
    |> OAuthSettings.changeset(attrs)
    |> Repo.insert_or_update()
  end

  @doc """
  Creates a realm from `attrs` (`Realm` fields; `name` is required), with
  its organization and default policies.
  """
  @spec create(map()) :: {:ok, Realm.t()} | {:error, Ecto.Changeset.t()}
  def create(attrs) do
    changeset = Realm.changeset(%Realm{}, attrs)

    with {:ok, _valid} <- Ecto.Changeset.apply_action(changeset, :insert) do
      Repo.transact(fn -> insert(changeset) end)
    end
  end

  defp insert(changeset) do
    name = Ecto.Changeset.get_field(changeset, :name)
    display_name = Ecto.Changeset.get_field(changeset, :display_name) || name

    with :ok <- name_free(changeset, name),
         {:ok, organization} <-
           store(Authmk.Store.insert(ctx(), :organization, %{name: display_name, slug: name})),
         {:ok, realm} <- Repo.insert(Ecto.Changeset.change(changeset, id: organization.id)),
         {:ok, _policy} <- Repo.insert(%PasswordPolicy{realm_id: realm.id}),
         {:ok, _policy} <- Repo.insert(%BruteForcePolicy{realm_id: realm.id}),
         :ok <- create_keys(realm) do
      {:ok, realm}
    end
  end

  # The realm's signing keys, one per algorithm, made now so its JWKS is
  # complete before it signs anything. authmk makes a key the first time it
  # signs with it, so each signs an empty token here.
  defp create_keys(%Realm{id: id}) do
    ctx = %{ctx() | tenant: id}

    Enum.each(JWT.algorithms(ctx), fn algorithm ->
      {:ok, _token} = JWT.sign_claims(ctx, %{}, %{}, algorithm)
    end)
  end

  # The organization's slug is unique too: check first, so a taken name is a
  # changeset error rather than an authmk one.
  defp name_free(changeset, name) do
    if Repo.exists?(from(realm in Realm, where: realm.name == ^name)),
      do: Ecto.Changeset.add_error(changeset, :name, "has already been taken") |> invalid(),
      else: :ok
  end

  defp invalid(changeset), do: {:error, %{changeset | action: :insert}}

  # authmk errors inside a transaction roll it back, as a changeset error.
  defp store({:ok, record}), do: {:ok, record}

  defp store({:error, error}),
    do: {:error, Ecto.Changeset.add_error(Ecto.Changeset.change(%Realm{}), :name, error.message)}

  @doc """
  Changes a realm's settings. A new name renames its organization too. The
  master realm keeps its name and stays enabled.
  """
  @spec update(Realm.t(), map()) :: {:ok, Realm.t()} | {:error, Ecto.Changeset.t()}
  def update(%Realm{} = realm, attrs) do
    changeset = realm |> Realm.changeset(attrs) |> protect_master(realm)

    Repo.transact(fn ->
      with {:ok, updated} <- Repo.update(changeset),
           :ok <- sync_organization(realm, updated) do
        {:ok, updated}
      end
    end)
  end

  defp protect_master(changeset, %Realm{name: @master}) do
    changeset
    |> Ecto.Changeset.validate_change(:name, fn :name, _name ->
      [name: "the master realm can't be renamed"]
    end)
    |> Ecto.Changeset.validate_change(:enabled, fn :enabled, enabled ->
      if enabled, do: [], else: [enabled: "the master realm can't be disabled"]
    end)
  end

  defp protect_master(changeset, _realm), do: changeset

  defp sync_organization(%Realm{name: name, display_name: display}, %Realm{
         name: name,
         display_name: display
       }),
       do: :ok

  defp sync_organization(_before, %Realm{} = realm) do
    attrs = %{slug: realm.name, name: realm.display_name || realm.name}

    case Organization.update_organization(Auth, realm.id, attrs) do
      {:ok, _organization} -> :ok
      {:error, error} -> Repo.rollback(error)
    end
  end

  @doc "Changes a realm's password policy."
  @spec update_password_policy(Realm.t(), map()) ::
          {:ok, PasswordPolicy.t()} | {:error, Ecto.Changeset.t()}
  def update_password_policy(%Realm{} = realm, attrs),
    do: realm |> password_policy() |> PasswordPolicy.changeset(attrs) |> Repo.update()

  @doc "Changes a realm's brute-force policy."
  @spec update_brute_force_policy(Realm.t(), map()) ::
          {:ok, BruteForcePolicy.t()} | {:error, Ecto.Changeset.t()}
  def update_brute_force_policy(%Realm{} = realm, attrs),
    do: realm |> brute_force_policy() |> BruteForcePolicy.changeset(attrs) |> Repo.update()

  @doc """
  Changes a realm's email settings. Its own SMTP server only when the server
  allows it (`[email] realm_servers`).
  """
  @spec update_email_settings(Realm.t(), map()) ::
          {:ok, EmailSettings.t()} | {:error, Ecto.Changeset.t()}
  def update_email_settings(%Realm{} = realm, attrs) do
    realm
    |> email_settings()
    |> EmailSettings.changeset(attrs, Config.get().email.realm_servers)
    |> Repo.insert_or_update()
  end

  @doc """
  Deletes a realm: its settings, memberships, OAuth clients and their
  tokens and consents, and signing keys. Its users stay, in their other
  realms. The master realm can't be deleted.
  """
  @spec delete(Realm.t()) :: :ok | {:error, :master_realm}
  def delete(%Realm{name: @master}), do: {:error, :master_realm}

  def delete(%Realm{id: id}) do
    ctx = ctx()

    {:ok, :ok} =
      Repo.transact(fn ->
        # Tokens and consents go with their clients (foreign keys).
        Repo.delete_all(
          from(client in Authmk.Store.module(ctx, :oauth_client),
            where: client.reference_id == ^id
          )
        )

        Repo.delete_all(from(key in Authmk.Store.module(ctx, :jwks), where: key.tenant == ^id))

        # The realm's own tables go with it (foreign keys).
        {:ok, _organization} = Organization.delete_organization(Auth, id)
        {:ok, :ok}
      end)

    :ok
  end

  @doc """
  Creates the master realm if there isn't one. Run at startup, after the
  migrations.
  """
  @spec ensure_master() :: {:ok, Realm.t()} | {:error, Ecto.Changeset.t()}
  def ensure_master do
    case get_by_name(@master) do
      nil -> create(%{name: @master, display_name: "Master"})
      realm -> {:ok, realm}
    end
  end

  @doc false
  # An authmk context for server-side work, without a request.
  @spec ctx() :: Context.t()
  def ctx, do: Context.new(Auth.config())
end
