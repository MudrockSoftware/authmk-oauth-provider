defmodule AuthmkOAuthProvider.CIDR do
  @moduledoc """
  An IP network: an address and a prefix length, as in `10.0.0.0/8` or
  `2001:db8::/32`. A bare address is a network of one host.

  IPv4-mapped IPv6 addresses (`::ffff:192.0.2.1`), which dual-stack
  listeners report for IPv4 clients, match IPv4 networks.
  """

  import Bitwise

  @enforce_keys [:address, :prefix]
  defstruct [:address, :prefix]

  @type t :: %__MODULE__{address: :inet.ip_address(), prefix: non_neg_integer()}

  @doc ~s(Parses "10.0.0.0/8", "::1/128", or a bare address such as "192.0.2.1".)
  @spec parse(String.t()) :: {:ok, t()} | :error
  def parse(string) when is_binary(string) do
    case String.split(string, "/") do
      [address] -> parse(address, nil)
      [address, prefix] -> parse(address, prefix)
      _other -> :error
    end
  end

  defp parse(address, prefix) do
    with {:ok, ip} <- :inet.parse_strict_address(String.to_charlist(address)),
         {:ok, prefix} <- prefix(prefix, bits(ip)) do
      # Host bits are cleared, so "10.1.2.3/8" means 10.0.0.0/8.
      {:ok, %__MODULE__{address: mask(ip, prefix), prefix: prefix}}
    else
      _error -> :error
    end
  end

  defp prefix(nil, bits), do: {:ok, bits}

  defp prefix(string, bits) do
    case Integer.parse(string) do
      {prefix, ""} when prefix >= 0 and prefix <= bits -> {:ok, prefix}
      _other -> :error
    end
  end

  @doc "Returns whether `ip` is inside one of `networks`."
  @spec member?([t()], :inet.ip_address()) :: boolean()
  def member?(networks, ip) do
    ip = unmap(ip)
    Enum.any?(networks, &contains?(&1, ip))
  end

  defp contains?(%__MODULE__{address: address, prefix: prefix}, ip) do
    bits(address) == bits(ip) and mask(ip, prefix) == address
  end

  @doc "Formats a network as `\"10.0.0.0/8\"`."
  @spec to_string(t()) :: String.t()
  def to_string(%__MODULE__{address: address, prefix: prefix}),
    do: "#{:inet.ntoa(address)}/#{prefix}"

  @doc "Turns an IPv4-mapped IPv6 address into the IPv4 address."
  @spec unmap(:inet.ip_address()) :: :inet.ip_address()
  def unmap({0, 0, 0, 0, 0, 0xFFFF, high, low}),
    do: {high >>> 8, high &&& 0xFF, low >>> 8, low &&& 0xFF}

  def unmap(ip), do: ip

  defp bits(ip) when tuple_size(ip) == 4, do: 32
  defp bits(ip) when tuple_size(ip) == 8, do: 128

  defp mask(ip, prefix) do
    {size, width} = if tuple_size(ip) == 4, do: {32, 8}, else: {128, 16}
    integer = ip |> Tuple.to_list() |> Enum.reduce(0, &(&2 <<< width ||| &1))
    masked = integer &&& bnot((1 <<< (size - prefix)) - 1)

    for(shift <- (size - width)..0//-width, do: masked >>> shift &&& (1 <<< width) - 1)
    |> List.to_tuple()
  end
end
