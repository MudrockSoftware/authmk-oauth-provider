defmodule AuthmkOAuthProvider.Realms.EmailSettings do
  @moduledoc """
  How a realm's emails are sent. Every field is optional: what a realm
  leaves out comes from the server's `[email]` settings.

    * `from_address`, `from_name`, `reply_to`: the sender. The name is the
      realm's display name when not set.
    * `smtp_host`, `smtp_port`, `smtp_security`, `smtp_username`,
      `smtp_password`: an SMTP server of the realm's own, used only when the
      server allows it (`[email] realm_servers`). The password is stored
      encrypted with authmk's secret.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Authmk.Crypto
  alias AuthmkOAuthProvider.{Auth, Hostname}

  @primary_key {:realm_id, Ecto.UUID, autogenerate: false}
  @timestamps_opts [type: :utc_datetime]

  @type t :: %__MODULE__{}

  @purpose "realm-smtp-password"

  schema "realm_email_settings" do
    field :from_address, :string
    field :from_name, :string
    field :reply_to, :string
    field :smtp_host, :string
    field :smtp_port, :integer, default: 587
    field :smtp_security, Ecto.Enum, values: [:starttls, :tls, :none], default: :starttls
    field :smtp_username, :string
    field :smtp_password, :string, virtual: true, redact: true
    field :smtp_password_encrypted, :string, redact: true

    timestamps()
  end

  @sender [:from_address, :from_name, :reply_to]
  @smtp [:smtp_host, :smtp_port, :smtp_security, :smtp_username, :smtp_password]

  # Header values: no line breaks or other control characters.
  @header ~r/\A[^\x00-\x1f\x7f]*\z/u

  @doc """
  Changes to a realm's email settings. `realm_servers?` is whether the
  server lets realms use their own SMTP servers (`[email] realm_servers`);
  when it doesn't, SMTP settings can only be cleared. Clearing `smtp_host`
  clears the rest of the SMTP settings.
  """
  @spec changeset(t(), map(), boolean()) :: Ecto.Changeset.t()
  def changeset(settings, attrs, realm_servers?) do
    settings
    |> cast(attrs, @sender ++ @smtp)
    |> validate_address(:from_address)
    |> validate_address(:reply_to)
    |> validate_length(:from_name, max: 100)
    |> validate_format(:from_name, @header, message: "must not contain control characters")
    |> validate_smtp(realm_servers?)
  end

  defp validate_address(changeset, field) do
    validate_change(changeset, field, fn ^field, address ->
      if Authmk.Email.valid?(address), do: [], else: [{field, "must be an email address"}]
    end)
  end

  defp validate_smtp(changeset, realm_servers?) do
    cond do
      get_field(changeset, :smtp_host) == nil ->
        changeset
        |> force_change(:smtp_username, nil)
        |> force_change(:smtp_password_encrypted, nil)
        |> delete_change(:smtp_password)

      not realm_servers? ->
        reject_smtp_changes(changeset)

      true ->
        changeset
        |> validate_required([:smtp_port, :smtp_security])
        |> validate_change(:smtp_host, &validate_host/2)
        |> validate_number(:smtp_port, greater_than: 0, less_than: 65_536)
        |> validate_length(:smtp_username, max: 255)
        |> validate_length(:smtp_password, max: 512, count: :bytes)
        |> encrypt_password()
    end
  end

  defp validate_host(:smtp_host, host),
    do: if(Hostname.valid?(host), do: [], else: [smtp_host: "must be a host name or IP address"])

  defp reject_smtp_changes(changeset) do
    if Enum.any?(@smtp, &Map.has_key?(changeset.changes, &1)),
      do: add_error(changeset, :smtp_host, "realms can't use their own SMTP server here"),
      else: changeset
  end

  defp encrypt_password(changeset) do
    case get_change(changeset, :smtp_password) do
      nil ->
        changeset

      password ->
        put_change(
          changeset,
          :smtp_password_encrypted,
          Crypto.encrypt(Auth.config(), @purpose, password)
        )
    end
  end

  @doc """
  The stored SMTP password, or `nil` when there is none or it can't be
  read (authmk's secret changed since it was set).
  """
  @spec smtp_password(t()) :: String.t() | nil
  def smtp_password(%__MODULE__{smtp_password_encrypted: nil}), do: nil

  def smtp_password(%__MODULE__{smtp_password_encrypted: encrypted}) do
    case Crypto.decrypt(Auth.config(), @purpose, encrypted) do
      {:ok, password} -> password
      :error -> nil
    end
  end
end
