defmodule AuthmkOAuthProvider.Config.Secret do
  @moduledoc """
  A secret from the config file: given inline (`key`), read from a file
  (`key_file`), or read from an environment variable (`key_env`).

  `inspect/1` never shows the value, so a secret cannot end up in logs or
  crash reports by accident. Read it with `value/1` where it is needed.
  """

  @derive {Inspect, only: [:source]}
  @enforce_keys [:value, :source]
  defstruct [:value, :source]

  @type source :: :inline | {:file, Path.t()} | {:env, String.t()}
  @type t :: %__MODULE__{value: String.t(), source: source()}

  @doc "The secret's value."
  @spec value(t()) :: String.t()
  def value(%__MODULE__{value: value}), do: value
end
