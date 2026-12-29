defmodule AuthmkOAuthProvider.AdminEvents do
  @moduledoc """
  What admins do in the admin console, kept in authmk's audit log under
  the realm they changed (its tenant), and read back for the console's
  events page. Event names start with `admin.` (`admin.user.disabled`,
  ...). Sign-ins and other authmk events are in the same log.
  """

  alias Authmk.Plugins.AuditLog
  alias AuthmkOAuthProvider.Auth
  alias AuthmkOAuthProvider.Realms.Realm

  @doc """
  Records an admin's change to a realm. `metadata` names what changed
  (ids, names; never secrets or passwords); `:user_id` is the user it was
  about, if any.
  """
  @spec record(Realm.t(), map(), String.t(), map(), keyword()) :: :ok
  def record(%Realm{id: realm_id}, admin, action, metadata \\ %{}, opts \\ []) do
    AuditLog.log(Auth, "admin." <> action,
      actor: admin,
      user_id: opts[:user_id],
      organization_id: realm_id,
      tenant: realm_id,
      metadata: metadata
    )
  end

  @doc "A realm's events, newest first: `:event` filters by name, `:limit` (at most 100)."
  @spec list(Realm.t(), keyword()) :: %{events: [map()], total: non_neg_integer()}
  def list(%Realm{id: realm_id}, filters \\ []),
    do: AuditLog.list_events(Auth, Keyword.merge(filters, tenant: realm_id))
end
