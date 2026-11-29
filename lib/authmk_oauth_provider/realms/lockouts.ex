defmodule AuthmkOAuthProvider.Realms.Lockouts do
  @moduledoc """
  Brute-force protection: users locked out of a realm after failed
  sign-ins through it, by its `AuthmkOAuthProvider.Realms.BruteForcePolicy`.

  A locked-out user's sign-ins through the realm fail the way a wrong
  password does, so the lockout doesn't tell an attacker the password was
  right. Other realms keep their own counts.
  """

  import Ecto.Query

  alias AuthmkOAuthProvider.{Realms, Repo}
  alias AuthmkOAuthProvider.Realms.{BruteForcePolicy, LoginFailure, Realm}

  @doc "Whether the user is locked out of the realm now."
  @spec locked?(Realm.t(), String.t()) :: boolean()
  def locked?(%Realm{id: realm_id}, user_id) do
    case Repo.get_by(LoginFailure, realm_id: realm_id, user_id: user_id) do
      nil -> false
      failure -> locked_now?(failure, now())
    end
  end

  defp locked_now?(%LoginFailure{permanently_locked: true}, _now), do: true
  defp locked_now?(%LoginFailure{locked_until: nil}, _now), do: false

  defp locked_now?(%LoginFailure{locked_until: until}, now),
    do: DateTime.compare(until, now) == :gt

  @doc "The lockout state of a user in the realm, or `nil` when they have no failures."
  @spec get(Realm.t(), String.t()) :: LoginFailure.t() | nil
  def get(%Realm{id: realm_id}, user_id),
    do: Repo.get_by(LoginFailure, realm_id: realm_id, user_id: user_id)

  @doc "Counts a failed sign-in, and locks the user out when the policy says so."
  @spec record_failure(Realm.t(), String.t()) :: :ok
  def record_failure(%Realm{} = realm, user_id) do
    policy = Realms.brute_force_policy(realm)

    if policy.enabled do
      {:ok, _failure} =
        Repo.transact(fn ->
          failure =
            Repo.get_by(LoginFailure, realm_id: realm.id, user_id: user_id) ||
              %LoginFailure{realm_id: realm.id, user_id: user_id}

          failure
          |> next(policy, now())
          |> Repo.insert_or_update()
        end)
    end

    :ok
  end

  defp next(%LoginFailure{} = failure, %BruteForcePolicy{} = policy, now) do
    failure =
      if failure.last_failure_at != nil and
           DateTime.diff(now, failure.last_failure_at) > policy.failure_reset and
           not locked_now?(failure, now),
         do: %{failure | failures: 0, temporary_lockouts: 0, locked_until: nil},
         else: failure

    failures = failure.failures + 1
    changes = %{failures: failures, last_failure_at: now}

    changes =
      if rem(failures, policy.max_failures) == 0,
        do: Map.merge(changes, lockout(failure, policy, failures, now)),
        else: changes

    Ecto.Changeset.change(failure, changes)
  end

  defp lockout(failure, policy, failures, now) do
    if policy.permanent_lockout and failure.temporary_lockouts >= policy.max_temporary_lockouts do
      %{permanently_locked: true}
    else
      wait = min(policy.wait_increment * div(failures, policy.max_failures), policy.max_wait)

      %{
        temporary_lockouts: failure.temporary_lockouts + 1,
        locked_until: DateTime.add(now, wait)
      }
    end
  end

  @doc "Forgets a user's failed sign-ins in the realm, after one succeeds."
  @spec reset(Realm.t(), String.t()) :: :ok
  def reset(%Realm{id: realm_id}, user_id) do
    Repo.delete_all(
      from(failure in LoginFailure,
        where: failure.realm_id == ^realm_id and failure.user_id == ^user_id
      )
    )

    :ok
  end

  @doc "Lifts a user's lockout in the realm, temporary or permanent: for admins."
  @spec unlock(Realm.t(), String.t()) :: :ok
  def unlock(realm, user_id), do: reset(realm, user_id)

  defp now, do: DateTime.utc_now(:second)
end
