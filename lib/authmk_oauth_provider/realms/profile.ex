defmodule AuthmkOAuthProvider.Realms.Profile do
  @moduledoc """
  A realm's declarative user profile: the attributes it keeps for its users
  (`Realms.UserAttribute`), what registration, the account console, and
  admins can do with each, and the users' values.

  Users are server-wide, but attribute values belong to a realm: a realm
  sees only its own, and they go when the user leaves it. Values are text,
  checked against the attribute's kind and validators when set.

  Values are set through a context (`:registration`, `:account`,
  `:admin`), and a context can only change what the attribute lets it.
  Unknown attributes are refused, never stored.
  """

  import Ecto.Query

  alias AuthmkOAuthProvider.Realms.{Members, Realm, UserAttribute, UserAttributeValue}
  alias AuthmkOAuthProvider.Repo

  @contexts [:registration, :account, :admin]
  @max_values 100

  @type values :: %{String.t() => [String.t()]}
  @type errors :: %{String.t() => [String.t()]}

  ## Attributes

  @doc "The realm's attributes, in order, with their options."
  @spec attributes(Realm.t()) :: [UserAttribute.t()]
  def attributes(%Realm{id: realm_id}) do
    Repo.all(
      from(attribute in UserAttribute,
        where: attribute.realm_id == ^realm_id,
        order_by: [asc: attribute.position, asc: attribute.name],
        preload: :options
      )
    )
  end

  @doc "The realm's attribute with this name (ignoring case), or `nil`."
  @spec get_attribute(Realm.t(), String.t()) :: UserAttribute.t() | nil
  def get_attribute(%Realm{} = realm, name) when is_binary(name) do
    name = String.downcase(name)
    Enum.find(attributes(realm), &(String.downcase(&1.name) == name))
  end

  @doc "Adds an attribute to the realm's profile, after its last one by default."
  @spec create_attribute(Realm.t(), map()) ::
          {:ok, UserAttribute.t()} | {:error, Ecto.Changeset.t()}
  def create_attribute(%Realm{id: realm_id} = realm, attrs) do
    position =
      Repo.one(
        from(attribute in UserAttribute,
          where: attribute.realm_id == ^realm_id,
          select: count(attribute.id)
        )
      )

    %UserAttribute{realm_id: realm_id, position: position, options: []}
    |> UserAttribute.changeset(attrs)
    |> unique_name(realm, nil)
    |> Repo.insert()
  end

  @doc "Changes an attribute. Users' values are checked against it when next set."
  @spec update_attribute(UserAttribute.t(), map()) ::
          {:ok, UserAttribute.t()} | {:error, Ecto.Changeset.t()}
  def update_attribute(%UserAttribute{} = attribute, attrs) do
    attribute
    |> Repo.preload(:options)
    |> UserAttribute.changeset(attrs)
    |> unique_name(%Realm{id: attribute.realm_id}, attribute.id)
    |> Repo.update()
  end

  @doc "Removes an attribute from the profile, with every user's values of it."
  @spec delete_attribute(UserAttribute.t()) :: :ok
  def delete_attribute(%UserAttribute{} = attribute) do
    Repo.delete!(attribute)
    :ok
  end

  # Unique per realm ignoring case, on every adapter (MySQL's collation
  # ignores case; SQLite and PostgreSQL don't).
  defp unique_name(changeset, %Realm{id: realm_id}, id) do
    name = Ecto.Changeset.get_field(changeset, :name)

    query =
      from(attribute in UserAttribute,
        where:
          attribute.realm_id == ^realm_id and fragment("lower(?)", attribute.name) == ^lower(name)
      )

    query = if id, do: where(query, [attribute], attribute.id != ^id), else: query
    taken? = is_binary(name) and Repo.exists?(query)

    if taken?,
      do: Ecto.Changeset.add_error(changeset, :name, "has already been taken"),
      else: changeset
  end

  defp lower(name) when is_binary(name), do: String.downcase(name)
  defp lower(_name), do: ""

  ## Values

  @doc "A user's values in the realm, by attribute name."
  @spec values(Realm.t(), String.t()) :: values()
  def values(%Realm{} = realm, user_id) do
    names = Map.new(attributes(realm), &{&1.id, &1.name})

    Repo.all(
      from(value in UserAttributeValue,
        where: value.realm_id == ^realm.id and value.user_id == ^user_id,
        order_by: [asc: value.position]
      )
    )
    |> Enum.group_by(&Map.fetch!(names, &1.attribute_id), & &1.value)
  end

  @doc """
  Checks `params` (attribute name => a value or a list of values) for a
  user in `context`, against the user's `current` values. Attributes not in
  `params` keep their current values; an empty value or list clears one.

  `{:ok, values}` with every value after the change, or `{:error, errors}`
  by attribute name.
  """
  @spec validate(Realm.t(), UserAttribute.context(), map(), values()) ::
          {:ok, values()} | {:error, errors()}
  def validate(%Realm{} = realm, context, params, current \\ %{})
      when context in @contexts and is_map(params) do
    attributes = attributes(realm)
    by_name = Map.new(attributes, &{&1.name, &1})

    unknown =
      for {name, _value} <- params, not Map.has_key?(by_name, name), into: %{} do
        {to_string(name), ["is not an attribute of this realm"]}
      end

    {values, errors} =
      Enum.reduce(attributes, {%{}, unknown}, fn attribute, {values, errors} ->
        case check(attribute, context, Map.fetch(params, attribute.name), current) do
          {:ok, []} -> {values, errors}
          {:ok, list} -> {Map.put(values, attribute.name, list), errors}
          {:error, messages} -> {values, Map.put(errors, attribute.name, messages)}
        end
      end)

    if errors == %{}, do: {:ok, values}, else: {:error, errors}
  end

  @doc """
  Sets a member's values in `context` (see `validate/4`).
  `{:error, :not_member}` for a user who isn't in the realm.
  """
  @spec put(Realm.t(), String.t(), UserAttribute.context(), map()) ::
          {:ok, values()} | {:error, errors() | :not_member}
  def put(%Realm{} = realm, user_id, context, params) do
    current = values(realm, user_id)

    with :ok <- member(realm, user_id),
         {:ok, new} <- validate(realm, context, params, current) do
      store(realm, user_id, current, new)
      {:ok, new}
    end
  end

  defp member(realm, user_id),
    do: if(Members.get(realm, user_id), do: :ok, else: {:error, :not_member})

  defp store(realm, user_id, current, new) do
    ids = Map.new(attributes(realm), &{&1.name, &1.id})

    changed =
      for name <- Enum.uniq(Map.keys(current) ++ Map.keys(new)),
          current[name] != new[name],
          do: name

    {:ok, :ok} =
      Repo.transact(fn ->
        for name <- changed,
            do: replace_values(realm, user_id, Map.fetch!(ids, name), Map.get(new, name, []))

        {:ok, :ok}
      end)
  end

  defp replace_values(realm, user_id, attribute_id, values) do
    Repo.delete_all(
      from(value in UserAttributeValue,
        where: value.attribute_id == ^attribute_id and value.user_id == ^user_id
      )
    )

    for {value, position} <- Enum.with_index(values) do
      Repo.insert!(%UserAttributeValue{
        realm_id: realm.id,
        attribute_id: attribute_id,
        user_id: user_id,
        position: position,
        value: value
      })
    end
  end

  @doc "Deletes a user's values in the realm (when they leave it)."
  @spec delete_values(Realm.t() | String.t(), String.t()) :: :ok
  def delete_values(%Realm{id: realm_id}, user_id), do: delete_values(realm_id, user_id)

  def delete_values(realm_id, user_id) do
    Repo.delete_all(
      from(value in UserAttributeValue,
        where: value.realm_id == ^realm_id and value.user_id == ^user_id
      )
    )

    :ok
  end

  ## Checks

  defp check(attribute, context, given, current) do
    existing = Map.get(current, attribute.name, [])

    case {Map.fetch!(attribute, context), given} do
      {_permission, :error} ->
        required(attribute, context, existing)

      {:hidden, {:ok, _value}} ->
        {:error, ["can't be set here"]}

      {:read_only, {:ok, value}} ->
        with {:ok, list} <- normalize(attribute, value), do: unchanged(list, existing)

      {_editable, {:ok, value}} ->
        with {:ok, list} <- normalize(attribute, value),
             {:ok, list} <- check_values(attribute, list) do
          required(attribute, context, list)
        end
    end
  end

  defp unchanged(list, list), do: {:ok, list}
  defp unchanged(_list, _existing), do: {:error, ["can't be changed here"]}

  defp required(attribute, context, list) do
    if list == [] and Map.fetch!(attribute, context) == :required,
      do: {:error, ["is required"]},
      else: {:ok, list}
  end

  # Strings, trimmed, without empty ones.
  defp normalize(attribute, value) when is_binary(value), do: normalize(attribute, [value])

  defp normalize(attribute, values) when is_list(values) do
    if Enum.all?(values, &(is_binary(&1) and String.valid?(&1))) do
      list = values |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))

      cond do
        not attribute.multivalued and length(list) > 1 -> {:error, ["takes one value"]}
        length(list) > @max_values -> {:error, ["takes at most #{@max_values} values"]}
        Enum.uniq(list) != list -> {:error, ["has repeated values"]}
        true -> {:ok, list}
      end
    else
      {:error, ["must be text"]}
    end
  end

  defp normalize(_attribute, nil), do: {:ok, []}
  defp normalize(_attribute, _value), do: {:error, ["must be text"]}

  defp check_values(attribute, list) do
    regex = attribute.pattern && elem(UserAttribute.compile(attribute.pattern), 1)

    list
    |> Enum.reduce_while({:ok, []}, fn value, {:ok, acc} ->
      case check_value(attribute, regex, value) do
        {:ok, value} -> {:cont, {:ok, [value | acc]}}
        {:error, message} -> {:halt, {:error, [message]}}
      end
    end)
    |> case do
      {:ok, acc} -> {:ok, Enum.reverse(acc)}
      error -> error
    end
  end

  defp check_value(attribute, regex, value) do
    with :ok <- check_size(attribute, value),
         {:ok, value} <- check_kind(attribute, value),
         :ok <- check_pattern(attribute, regex, value) do
      check_option(attribute, value)
    end
  end

  @control ~r/[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]/u

  defp check_size(attribute, value) do
    cond do
      Regex.match?(@control, value) -> {:error, "must not contain control characters"}
      byte_size(value) > UserAttribute.max_value_length() -> {:error, "is too long"}
      true -> check_length(attribute, String.length(value))
    end
  end

  defp check_length(attribute, length) do
    cond do
      attribute.min_length && length < attribute.min_length ->
        {:error, "must be at least #{attribute.min_length} characters"}

      attribute.max_length && length > attribute.max_length ->
        {:error, "must be at most #{attribute.max_length} characters"}

      true ->
        :ok
    end
  end

  defp check_kind(%UserAttribute{kind: :text}, value), do: {:ok, value}

  defp check_kind(%UserAttribute{kind: :email}, value) do
    if Authmk.Email.valid?(value), do: {:ok, value}, else: {:error, "must be an email address"}
  end

  defp check_kind(%UserAttribute{kind: :url}, value) do
    case URI.new(value) do
      {:ok, %URI{scheme: scheme, host: host}}
      when scheme in ["http", "https"] and is_binary(host) and host != "" ->
        {:ok, value}

      _invalid ->
        {:error, "must be an http or https URL"}
    end
  end

  defp check_kind(%UserAttribute{kind: :integer} = attribute, value) do
    case Integer.parse(value) do
      {integer, ""} -> check_range(attribute, integer)
      _invalid -> {:error, "must be a whole number"}
    end
  end

  defp check_kind(%UserAttribute{kind: :date}, value) do
    case Date.from_iso8601(value) do
      {:ok, date} -> {:ok, Date.to_iso8601(date)}
      {:error, _reason} -> {:error, "must be a date (YYYY-MM-DD)"}
    end
  end

  defp check_range(attribute, integer) do
    cond do
      attribute.min_value && integer < attribute.min_value ->
        {:error, "must be at least #{attribute.min_value}"}

      attribute.max_value && integer > attribute.max_value ->
        {:error, "must be at most #{attribute.max_value}"}

      true ->
        {:ok, Integer.to_string(integer)}
    end
  end

  defp check_pattern(_attribute, nil, _value), do: :ok

  defp check_pattern(attribute, regex, value) do
    if UserAttribute.matches?(regex, value),
      do: :ok,
      else: {:error, attribute.pattern_error || "is not in the expected format"}
  end

  defp check_option(%UserAttribute{options: []}, value), do: {:ok, value}

  defp check_option(%UserAttribute{options: options}, value) do
    if Enum.any?(options, &(&1.value == value)),
      do: {:ok, value},
      else: {:error, "is not one of the allowed values"}
  end
end
