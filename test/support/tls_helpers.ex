defmodule AuthmkOAuthProvider.TLSHelpers do
  @moduledoc false
  # Self-signed certificates for tests, written as PEM files.

  @doc """
  Writes `cert.pem` and `key.pem` into `dir` and returns their paths.
  `key` is an `:public_key` key spec: `{:rsa, 2048, 65_537}`,
  `{:namedCurve, :secp256r1}`, or `{:namedCurve, :ed25519}`.
  """
  def write_pair(dir, key \\ {:namedCurve, :secp256r1}) do
    File.mkdir_p!(dir)

    %{cert: cert, key: private_key} =
      :public_key.pkix_test_root_cert(~c"localhost", key: key_option(key), digest: :sha256)

    cert_file = Path.join(dir, "cert.pem")
    key_file = Path.join(dir, "key.pem")
    File.write!(cert_file, :public_key.pem_encode([{:Certificate, cert, :not_encrypted}]))

    File.write!(
      key_file,
      :public_key.pem_encode([:public_key.pem_entry_encode(key_type(private_key), private_key)])
    )

    {cert_file, key_file}
  end

  # EC and EdDSA keys are passed as keys, RSA as a spec.
  defp key_option({:namedCurve, _curve} = spec), do: :public_key.generate_key(spec)
  defp key_option(spec), do: spec

  defp key_type(key) when elem(key, 0) == :RSAPrivateKey, do: :RSAPrivateKey
  defp key_type(key) when elem(key, 0) == :ECPrivateKey, do: :ECPrivateKey
end
