defmodule AuthmkOAuthProvider.Clients.SpaceList do
  @moduledoc """
  A list of strings that can't hold spaces (URLs, origins), stored as
  space-separated text, as authmk stores its clients' lists.
  """

  use Ecto.Type

  @impl true
  def type, do: :string

  @impl true
  def cast(list) when is_list(list) do
    if Enum.all?(list, &(is_binary(&1) and &1 != "" and not String.contains?(&1, [" ", "\n"]))),
      do: {:ok, Enum.uniq(list)},
      else: :error
  end

  def cast(text) when is_binary(text), do: {:ok, String.split(text, ~r/\s+/, trim: true)}
  def cast(_other), do: :error

  @impl true
  def load(nil), do: {:ok, []}
  def load(text) when is_binary(text), do: {:ok, String.split(text, " ", trim: true)}

  @impl true
  def dump([]), do: {:ok, nil}
  def dump(list) when is_list(list), do: {:ok, Enum.join(list, " ")}
  def dump(_other), do: :error
end
