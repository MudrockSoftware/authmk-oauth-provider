defmodule AuthmkOAuthProvider.Scopes do
  @moduledoc """
  The scopes clients may ask for, in every realm (authmk's `scopes`).
  A client can be limited to some of them; claim mappers can be tied to
  one (`AuthmkOAuthProvider.Mappers`).
  """

  @scopes ~w(openid profile email address phone offline_access roles web-origins acr basic)

  @doc "Every scope, in the order discovery lists them."
  @spec all() :: [String.t()]
  def all, do: @scopes
end
