defmodule AuthmkOAuthProvider.Hostname do
  @moduledoc """
  Host names given by operators and realm admins (SMTP servers, ...).
  """

  @label ~r/\A[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\z/i

  @doc """
  Whether `host` is a DNS name (letters, digits, and hyphens in labels of
  up to 63 characters, 253 in all) or an IPv4 or IPv6 address.
  """
  @spec valid?(String.t()) :: boolean()
  def valid?(host) when is_binary(host) do
    ip?(host) or dns_name?(host)
  end

  defp ip?(host), do: match?({:ok, _ip}, :inet.parse_strict_address(String.to_charlist(host)))

  defp dns_name?(host) do
    byte_size(host) <= 253 and host |> String.split(".") |> Enum.all?(&Regex.match?(@label, &1))
  end
end
