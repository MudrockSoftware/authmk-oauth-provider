defmodule AuthmkOAuthProvider.Realms.UserAttribute do
  @moduledoc """
  An attribute of a realm's user profile (`AuthmkOAuthProvider.Realms.Profile`).

    * `name`: how clients and mappers refer to it; letters, digits, `_`,
      `.`, and `-`, starting with a letter. Unique per realm, ignoring case.
    * `display_name`: the label on forms (the name when not set).
    * `kind`: `:text`, `:email`, `:url`, `:integer`, or `:date`
      (`YYYY-MM-DD`). Values are checked and stored as text.
    * `multivalued`: whether a user can have several values (up to 100).
    * `registration`, `account`, `admin`: what each context can do with it.
      Registration: `:hidden`, `:optional`, `:required`. The account console:
      `:hidden`, `:read_only`, `:optional`, `:required`. Admins:
      `:read_only`, `:optional`, `:required`.
    * Validators, each optional: `min_length` and `max_length` (in
      characters), `min_value` and `max_value` (integers), `pattern` (a
      regular expression the whole value must match, with `pattern_error`
      as the message), and `options` (the only values allowed).
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias AuthmkOAuthProvider.Realms.UserAttributeOption

  @primary_key {:id, Ecto.UUID, autogenerate: [version: 7]}
  @foreign_key_type Ecto.UUID
  @timestamps_opts [type: :utc_datetime]

  @type t :: %__MODULE__{}
  @type context :: :registration | :account | :admin

  @max_value_length 2048
  @max_options 200

  # Names the user record and tokens already use.
  @reserved ~w(id sub username email email_verified password name)

  schema "realm_user_attributes" do
    field :realm_id, Ecto.UUID
    field :name, :string
    field :display_name, :string
    field :position, :integer, default: 0
    field :kind, Ecto.Enum, values: [:text, :email, :url, :integer, :date], default: :text
    field :multivalued, :boolean, default: false
    field :registration, Ecto.Enum, values: [:hidden, :optional, :required], default: :hidden

    field :account, Ecto.Enum,
      values: [:hidden, :read_only, :optional, :required],
      default: :read_only

    field :admin, Ecto.Enum, values: [:read_only, :optional, :required], default: :optional
    field :min_length, :integer
    field :max_length, :integer
    field :min_value, :integer
    field :max_value, :integer
    field :pattern, :string
    field :pattern_error, :string

    has_many :options, UserAttributeOption,
      foreign_key: :attribute_id,
      on_replace: :delete,
      preload_order: [asc: :position]

    # The allowed values as strings, for forms and the API.
    field :option_values, {:array, :string}, virtual: true

    timestamps()
  end

  @fields [
    :name,
    :display_name,
    :position,
    :kind,
    :multivalued,
    :registration,
    :account,
    :admin,
    :min_length,
    :max_length,
    :min_value,
    :max_value,
    :pattern,
    :pattern_error,
    :option_values
  ]

  @doc "The longest value any attribute takes, in bytes."
  @spec max_value_length() :: pos_integer()
  def max_value_length, do: @max_value_length

  @doc """
  Changes to an attribute. Its options must be preloaded. `option_values`
  replaces them.
  """
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(attribute, attrs) do
    attribute
    |> cast(attrs, @fields)
    |> validate_required([:name, :position, :kind, :multivalued, :registration, :account, :admin])
    |> validate_format(:name, ~r/\A[A-Za-z][A-Za-z0-9_.-]{0,63}\z/,
      message: "must start with a letter and use only letters, digits, _, ., and -"
    )
    |> validate_change(:name, fn :name, name ->
      if String.downcase(name) in @reserved, do: [name: "is reserved"], else: []
    end)
    |> validate_length(:display_name, max: 255)
    |> validate_length(:pattern_error, max: 255)
    |> validate_length(:pattern, max: 255)
    |> validate_number(:position, greater_than_or_equal_to: 0)
    |> validate_number(:min_length, greater_than_or_equal_to: 0)
    |> validate_number(:max_length, greater_than: 0, less_than_or_equal_to: @max_value_length)
    |> validate_order(:min_length, :max_length)
    |> validate_order(:min_value, :max_value)
    |> validate_change(:pattern, &validate_pattern/2)
    |> put_options()
  end

  defp validate_order(changeset, min, max) do
    case {get_field(changeset, min), get_field(changeset, max)} do
      {low, high} when is_integer(low) and is_integer(high) and low > high ->
        add_error(changeset, max, "must not be less than #{min}")

      _ok ->
        changeset
    end
  end

  defp validate_pattern(:pattern, pattern) do
    case compile(pattern) do
      {:ok, _regex} -> []
      :error -> [pattern: "is not a valid regular expression"]
    end
  end

  defp put_options(changeset) do
    case fetch_change(changeset, :option_values) do
      {:ok, values} -> put_options(changeset, Enum.map(values || [], &String.trim/1))
      :error -> changeset
    end
  end

  defp put_options(changeset, values) do
    cond do
      length(values) > @max_options ->
        add_error(changeset, :option_values, "allows at most #{@max_options} options")

      Enum.any?(values, &(&1 == "" or String.length(&1) > 255)) ->
        add_error(changeset, :option_values, "must be 1 to 255 characters each")

      Enum.uniq(values) != values ->
        add_error(changeset, :option_values, "must not repeat")

      true ->
        options =
          values
          |> Enum.with_index()
          |> Enum.map(fn {value, i} -> %UserAttributeOption{value: value, position: i} end)

        put_assoc(changeset, :options, options)
    end
  end

  @doc """
  Compiles a `pattern` for matching whole values. Patterns come from realm
  admins: matching runs with PCRE's match limits (`matches?/2`).
  """
  @spec compile(String.t()) :: {:ok, :re.mp()} | :error
  def compile(pattern) do
    # Compiled alone first, so it can't close the anchoring group itself.
    with {:ok, _alone} <- :re.compile(pattern, [:unicode, :ucp]),
         {:ok, regex} <- :re.compile("\\A(?:" <> pattern <> ")\\z", [:unicode, :ucp]) do
      {:ok, regex}
    else
      {:error, _reason} -> :error
    end
  end

  @doc """
  Whether `value` matches a compiled pattern. A pattern that needs too much
  work to decide (catastrophic backtracking) doesn't match.
  """
  @spec matches?(:re.mp(), String.t()) :: boolean()
  def matches?(regex, value) do
    :re.run(value, regex, [{:capture, :none}, {:match_limit, 100_000}]) == :match
  end
end
