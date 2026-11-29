defmodule AuthmkOAuthProvider.Realms.Passwords do
  @moduledoc """
  Realm password policies (`AuthmkOAuthProvider.Realms.PasswordPolicy`),
  checked when a password is set through the realm, and the password
  history they use.
  """

  import Ecto.Query

  alias Authmk.{Credentials, Error}
  alias Authmk.Plugins.HaveIBeenPwned
  alias AuthmkOAuthProvider.{Auth, Realms, Repo}
  alias AuthmkOAuthProvider.Realms.{PasswordHistory, PasswordPolicy, Realm}

  # Kept per user: the most any policy can ask for.
  @history_limit 24

  @doc """
  Checks `password` against the realm's policy. `user` is the user setting
  it, or `nil` with `identity` (`%{email: ..., username: ...}`) for a new
  one. `:ok`, or an authmk error naming the first rule it breaks.
  """
  @spec check(Realm.t(), struct() | nil, String.t(), map()) :: :ok | {:error, Error.t()}
  def check(%Realm{} = realm, user, password, identity \\ %{}) do
    policy = Realms.password_policy(realm)

    with :ok <- check_length(policy, password),
         :ok <- check_counts(policy, password),
         :ok <- check_identity(policy, password, identity_of(user, identity)),
         :ok <- check_history(policy, user, password) do
      check_breached(policy, password)
    end
  end

  defp identity_of(nil, identity), do: identity
  defp identity_of(user, _identity), do: %{email: user.email, username: Map.get(user, :username)}

  defp check_length(policy, password) do
    length = String.length(password)

    cond do
      length < policy.min_length ->
        error(:password_too_short, "Use at least #{policy.min_length} characters")

      length > policy.max_length ->
        error(:password_too_long, "Use at most #{policy.max_length} characters")

      true ->
        :ok
    end
  end

  @kinds [
    {:min_digits, ~r/\p{Nd}/u, "digits"},
    {:min_lowercase, ~r/\p{Ll}/u, "lowercase letters"},
    {:min_uppercase, ~r/\p{Lu}/u, "uppercase letters"},
    {:min_special, ~r/[^\p{L}\p{N}]/u, "symbols"}
  ]

  defp check_counts(policy, password) do
    Enum.reduce_while(@kinds, :ok, fn {field, regex, name}, :ok ->
      wanted = Map.fetch!(policy, field)

      if length(Regex.scan(regex, password)) < wanted,
        do: {:halt, error(:password_too_weak, "Use at least #{wanted} #{name}")},
        else: {:cont, :ok}
    end)
  end

  defp check_identity(policy, password, identity) do
    password = String.downcase(password)

    cond do
      policy.not_username and same?(password, identity[:username]) ->
        error(:password_is_username, "Don't use your username as your password")

      policy.not_email and same?(password, identity[:email]) ->
        error(:password_is_email, "Don't use your email address as your password")

      true ->
        :ok
    end
  end

  defp same?(_password, nil), do: false
  defp same?(password, value), do: password == String.downcase(value)

  defp check_history(%PasswordPolicy{history: 0}, _user, _password), do: :ok
  defp check_history(_policy, nil, _password), do: :ok

  defp check_history(policy, user, password) do
    hasher = Auth.config().password_hasher

    if Enum.any?(recent_hashes(user.id, policy.history), &hasher.verify(password, &1)),
      do: error(:password_recently_used, "Choose a password you haven't used recently"),
      else: :ok
  end

  # The user's last `count` passwords. Users whose password was set before
  # the history was kept have their current one at least.
  defp recent_hashes(user_id, count) do
    hashes =
      Repo.all(
        from(entry in PasswordHistory,
          where: entry.user_id == ^user_id,
          order_by: [desc: entry.inserted_at],
          limit: ^count,
          select: entry.password_hash
        )
      )

    case {hashes, Credentials.account(Realms.ctx(), user_id)} do
      {[], %{password: hash}} when is_binary(hash) -> [hash]
      {hashes, _account} -> hashes
    end
  end

  defp check_breached(%PasswordPolicy{breached: true}, password),
    do: HaveIBeenPwned.check(Auth, password)

  defp check_breached(_policy, _password), do: :ok

  @doc """
  Remembers a new password hash of the user, keeping the last
  #{@history_limit}.
  """
  @spec remember(String.t(), String.t()) :: :ok
  def remember(user_id, hash) do
    latest =
      Repo.one(
        from(entry in PasswordHistory,
          where: entry.user_id == ^user_id,
          order_by: [desc: entry.inserted_at],
          limit: 1,
          select: entry.password_hash
        )
      )

    if latest != hash do
      Repo.insert!(%PasswordHistory{
        user_id: user_id,
        password_hash: hash,
        inserted_at: DateTime.utc_now()
      })

      prune(user_id)
    end

    :ok
  end

  defp prune(user_id) do
    keep =
      from(entry in PasswordHistory,
        where: entry.user_id == ^user_id,
        order_by: [desc: entry.inserted_at],
        limit: @history_limit,
        select: entry.id
      )

    # MySQL can't use a LIMIT subquery in IN: read the ids first.
    ids = Repo.all(keep)

    Repo.delete_all(
      from(entry in PasswordHistory, where: entry.user_id == ^user_id and entry.id not in ^ids)
    )
  end

  defp error(code, message), do: {:error, Error.custom(code, 422, message)}
end
