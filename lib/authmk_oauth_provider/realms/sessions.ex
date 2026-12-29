defmodule AuthmkOAuthProvider.Realms.Sessions do
  @moduledoc """
  Sign-ins per realm.

  authmk's sessions are server-wide: one cookie, whichever realm the user
  signed in through. Each sign-in through a realm adds a realm session to
  the authmk session, and a realm's clients count the user as signed in
  only while it is within the realm's lifetimes: younger than
  `session_max_lifespan` and used in the last `session_idle_timeout`
  (with "remember me", the `remember_me_*` lifetimes when the realm sets
  them). After that the realm asks the user to sign in again.

  Signing in through another realm starts a new authmk session, which
  takes over the realm sessions of the browser's previous one (for the
  same user), so the user stays signed in to the realms they were.
  """

  import Ecto.Query

  alias AuthmkOAuthProvider.{LoginAlerts, Realms, Repo}
  alias AuthmkOAuthProvider.Realms.{Realm, RealmSession}

  @doc """
  Records a sign-in through `realm` on the new authmk `session`. Realm
  sessions of `previous` (the browser's earlier authmk session, when it was
  the same user's) move to the new session; the realm signed in to starts
  afresh.
  """
  @spec record(String.t(), struct(), boolean(), %{id: String.t(), user_id: String.t()} | nil) ::
          :ok
  def record(realm_id, session, remember_me, previous \\ nil) do
    now = now()

    Repo.transact(fn ->
      if previous != nil and previous.user_id == session.user_id and previous.id != session.id do
        Repo.update_all(
          from(rs in RealmSession,
            where: rs.session_id == ^previous.id and rs.realm_id != ^realm_id
          ),
          set: [session_id: session.id]
        )
      end

      Repo.delete_all(
        from(rs in RealmSession, where: rs.session_id == ^session.id and rs.realm_id == ^realm_id)
      )

      Repo.insert!(%RealmSession{
        realm_id: realm_id,
        session_id: session.id,
        user_id: session.user_id,
        remember_me: remember_me,
        authenticated_at: now,
        last_seen_at: now
      })

      {:ok, :ok}
    end)

    :ok
  end

  @doc """
  The realm session of `session` in `realm` while it is within the realm's
  lifetimes, marked as used now; `nil` otherwise (and an expired one is
  deleted).
  """
  @spec current(Realm.t(), struct() | nil) :: RealmSession.t() | nil
  def current(_realm, nil), do: nil

  def current(%Realm{} = realm, session) do
    case Repo.get_by(RealmSession, realm_id: realm.id, session_id: session.id) do
      nil ->
        nil

      realm_session ->
        now = now()

        if alive?(realm, realm_session, now) do
          touch(realm_session, now)
        else
          Repo.delete(realm_session)
          nil
        end
    end
  end

  defp alive?(realm, realm_session, now) do
    {idle, max} = lifetimes(realm, realm_session.remember_me)

    DateTime.diff(now, realm_session.authenticated_at) < max and
      DateTime.diff(now, realm_session.last_seen_at) < idle
  end

  @doc "The idle timeout and maximum lifespan, in seconds, for a realm session."
  @spec lifetimes(Realm.t(), boolean()) :: {pos_integer(), pos_integer()}
  def lifetimes(%Realm{remember_me: true} = realm, true) do
    {realm.remember_me_idle_timeout || realm.session_idle_timeout,
     realm.remember_me_max_lifespan || realm.session_max_lifespan}
  end

  def lifetimes(%Realm{} = realm, _remember_me),
    do: {realm.session_idle_timeout, realm.session_max_lifespan}

  # Written at most once a minute per session.
  defp touch(realm_session, now) do
    if DateTime.diff(now, realm_session.last_seen_at) >= 60 do
      Repo.update_all(from(rs in RealmSession, where: rs.id == ^realm_session.id),
        set: [last_seen_at: now]
      )

      %{realm_session | last_seen_at: now}
    else
      realm_session
    end
  end

  @doc "The realm's sessions, newest first; `user_id:` for one user's."
  @spec list(Realm.t(), keyword()) :: [RealmSession.t()]
  def list(%Realm{id: realm_id}, opts \\ []) do
    query =
      from(rs in RealmSession,
        where: rs.realm_id == ^realm_id,
        order_by: [desc: rs.authenticated_at]
      )

    query =
      case opts[:user_id] do
        nil -> query
        user_id -> where(query, [rs], rs.user_id == ^user_id)
      end

    Repo.all(query)
  end

  @doc """
  Ends a realm session: the realm asks for a sign-in again. The authmk
  session and the user's sign-ins to other realms stay.
  """
  @spec revoke(Realm.t(), String.t()) :: :ok
  def revoke(%Realm{id: realm_id}, realm_session_id) do
    Repo.delete_all(
      from(rs in RealmSession, where: rs.id == ^realm_session_id and rs.realm_id == ^realm_id)
    )

    :ok
  end

  @doc """
  Where realm sessions are: the browser and system (from fixed lists, never
  the User-Agent's own text) and IP address of their authmk sessions, by
  realm session id.
  """
  @spec devices([RealmSession.t()]) :: %{
          String.t() => %{browser: String.t(), ip_address: String.t() | nil}
        }
  def devices([]), do: %{}

  def devices(realm_sessions) do
    ids = Enum.map(realm_sessions, & &1.session_id)
    sessions = Authmk.Store.module(Realms.ctx(), :session)

    found =
      from(s in sessions, where: s.id in ^ids, select: {s.id, s.user_agent, s.ip_address})
      |> Repo.all()
      |> Map.new(fn {id, agent, ip} ->
        {id, %{browser: LoginAlerts.describe_browser(agent), ip_address: ip}}
      end)

    Map.new(
      realm_sessions,
      &{&1.id, Map.get(found, &1.session_id, %{browser: "-", ip_address: nil})}
    )
  end

  @doc "Ends every session of a user in the realm."
  @spec revoke_user(Realm.t(), String.t()) :: :ok
  def revoke_user(%Realm{id: realm_id}, user_id) do
    Repo.delete_all(
      from(rs in RealmSession, where: rs.user_id == ^user_id and rs.realm_id == ^realm_id)
    )

    :ok
  end

  defp now, do: DateTime.utc_now(:second)
end
