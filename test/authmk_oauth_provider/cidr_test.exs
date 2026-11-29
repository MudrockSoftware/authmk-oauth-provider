defmodule AuthmkOAuthProvider.CIDRTest do
  use ExUnit.Case, async: true

  alias AuthmkOAuthProvider.CIDR

  defp networks(strings), do: Enum.map(strings, &elem(CIDR.parse(&1), 1))

  test "parses networks and bare addresses, clearing host bits" do
    assert {:ok, cidr} = CIDR.parse("10.1.2.3/8")
    assert CIDR.to_string(cidr) == "10.0.0.0/8"
    assert {:ok, cidr} = CIDR.parse("2001:db8::1/32")
    assert CIDR.to_string(cidr) == "2001:db8::/32"
    assert {:ok, cidr} = CIDR.parse("192.0.2.7")
    assert CIDR.to_string(cidr) == "192.0.2.7/32"
    assert {:ok, %CIDR{prefix: 0}} = CIDR.parse("0.0.0.0/0")
  end

  test "rejects bad networks" do
    for bad <- [
          "10.0.0.0/33",
          "::/129",
          "10.0.0.0/-1",
          "10.0.0.0/8/8",
          "10.0.0/8",
          "x",
          "10.0.0.0/a"
        ] do
      assert CIDR.parse(bad) == :error, bad
    end
  end

  test "checks membership" do
    trusted = networks(["10.0.0.0/8", "192.0.2.1", "2001:db8::/32"])

    assert CIDR.member?(trusted, {10, 200, 3, 4})
    assert CIDR.member?(trusted, {192, 0, 2, 1})
    refute CIDR.member?(trusted, {192, 0, 2, 2})
    assert CIDR.member?(trusted, {0x2001, 0xDB8, 0, 0, 0, 0, 0, 5})
    refute CIDR.member?(trusted, {0x2001, 0xDB9, 0, 0, 0, 0, 0, 5})
    # IPv4-mapped IPv6, as dual-stack listeners report IPv4 peers.
    assert CIDR.member?(trusted, {0, 0, 0, 0, 0, 0xFFFF, 0x0A01, 0x0203})
    refute CIDR.member?([], {10, 0, 0, 1})
  end
end
