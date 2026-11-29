defmodule AuthmkOAuthProvider.TLS do
  @moduledoc """
  Checks the HTTPS listener's certificate and key files.

  The listener reads the files by path through OTP's `:ssl`, which caches
  them. `AuthmkOAuthProvider.TLS.Reloader` notices when the files change
  (for example after a renewal), checks the new pair, and clears that
  cache, so new connections get the new certificate without a restart.
  """

  require Record

  Record.defrecordp(
    :certificate,
    :OTPCertificate,
    Record.extract(:OTPCertificate, from_lib: "public_key/include/public_key.hrl")
  )

  Record.defrecordp(
    :tbs,
    :OTPTBSCertificate,
    Record.extract(:OTPTBSCertificate, from_lib: "public_key/include/public_key.hrl")
  )

  Record.defrecordp(
    :public_key_info,
    :OTPSubjectPublicKeyInfo,
    Record.extract(:OTPSubjectPublicKeyInfo, from_lib: "public_key/include/public_key.hrl")
  )

  @doc """
  Checks that `cert_file` holds a certificate chain (server certificate
  first) and `key_file` the unencrypted private key that belongs to it.
  Returns `{:error, reason}` with a sentence for the operator otherwise.
  """
  @spec check(Path.t(), Path.t()) :: :ok | {:error, String.t()}
  def check(cert_file, key_file) do
    with {:ok, cert_pem} <- read(cert_file),
         {:ok, key_pem} <- read(key_file),
         {:ok, cert} <- decode_certificate(cert_pem, cert_file),
         {:ok, key} <- decode_private_key(key_pem, key_file) do
      if matches?(cert, key),
        do: :ok,
        else: {:error, "#{key_file} is not the key of the certificate in #{cert_file}"}
    end
  end

  defp read(path) do
    case File.read(path) do
      {:ok, data} -> {:ok, data}
      {:error, reason} -> {:error, "cannot read #{path}: #{:file.format_error(reason)}"}
    end
  end

  defp decode_certificate(pem, path) do
    case for({:Certificate, der, :not_encrypted} <- :public_key.pem_decode(pem), do: der) do
      [der | _chain] -> {:ok, :public_key.pkix_decode_cert(der, :otp)}
      [] -> {:error, "#{path} holds no PEM certificate"}
    end
  rescue
    _error -> {:error, "#{path} holds an invalid certificate"}
  end

  @key_types [:RSAPrivateKey, :ECPrivateKey, :PrivateKeyInfo]

  defp decode_private_key(pem, path) do
    case for(
           {type, _der, _cipher} = entry <- :public_key.pem_decode(pem),
           type in @key_types,
           do: entry
         ) do
      [{_type, _der, :not_encrypted} = entry | _rest] ->
        {:ok, :public_key.pem_entry_decode(entry)}

      [_encrypted | _rest] ->
        {:error, "#{path} holds an encrypted key; give an unencrypted one"}

      [] ->
        {:error, "#{path} holds no PEM private key"}
    end
  rescue
    _error -> {:error, "#{path} holds an invalid private key"}
  end

  # Signs a test message with the key and verifies it with the
  # certificate's public key: works for RSA, EC, and EdDSA alike.
  defp matches?(cert, key) do
    public_key = public_key(cert)
    message = "authmk_oauth_provider key check"
    digest = if eddsa?(key), do: :none, else: :sha256
    signature = :public_key.sign(message, digest, key)
    :public_key.verify(message, digest, signature, public_key)
  rescue
    _error -> false
  end

  defp public_key(cert) do
    info = cert |> certificate(:tbsCertificate) |> tbs(:subjectPublicKeyInfo)
    with_curve(public_key_info(info, :subjectPublicKey), public_key_info(info, :algorithm))
  end

  # EC keys need their curve: in the algorithm parameters, or, for EdDSA,
  # the algorithm itself.
  defp with_curve({:ECPoint, _point} = point, {:PublicKeyAlgorithm, oid, :asn1_NOVALUE}),
    do: {point, {:namedCurve, oid}}

  defp with_curve({:ECPoint, _point} = point, {:PublicKeyAlgorithm, _oid, params}),
    do: {point, params}

  defp with_curve(key, _algorithm), do: key

  defp eddsa?({:ECPrivateKey, _version, _key, {:namedCurve, curve}, _public, _attributes}),
    do: curve in [{1, 3, 101, 112}, {1, 3, 101, 113}]

  defp eddsa?(_key), do: false

  @doc """
  The newest modification time of `files`, in seconds; `nil` if one
  cannot be read.
  """
  @spec mtime([Path.t()]) :: integer() | nil
  def mtime(files) do
    Enum.reduce_while(files, 0, fn file, newest ->
      case File.stat(file, time: :posix) do
        {:ok, %File.Stat{mtime: mtime}} -> {:cont, max(newest, mtime)}
        {:error, _reason} -> {:halt, nil}
      end
    end)
  end
end
