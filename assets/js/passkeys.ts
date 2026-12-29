// Passkeys (WebAuthn) on a realm's pages, through authmk's Passkey
// endpoints within the realm (`data-auth-path`, like /realms/acme/auth).
//
//   * [data-passkey="sign-in"]: a button signs in with a passkey, then goes
//     to `data-redirect`, or to `data-two-factor` when the passkey didn't
//     verify the user and 2FA is on.
//   * [data-passkey="register"]: a form adds a passkey to the signed-in
//     account (its `name` field names it), then goes to `data-redirect`.
//
// Both stay hidden where the browser has no WebAuthn. Error messages come
// from the page (`data-error-*`), in its language.

type Json = Record<string, unknown>

const fromBase64url = (value: string): ArrayBuffer => {
  const base64 = value.replace(/-/g, "+").replace(/_/g, "/")
  const padded = base64 + "=".repeat((4 - (base64.length % 4)) % 4)
  const binary = atob(padded)
  const bytes = new Uint8Array(binary.length)
  for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i)
  return bytes.buffer
}

const toBase64url = (buffer: ArrayBuffer | null): string | null => {
  if (buffer === null) return null
  let binary = ""
  for (const byte of new Uint8Array(buffer)) binary += String.fromCharCode(byte)
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "")
}

type Descriptor = {id: string; type: "public-key"; transports?: AuthenticatorTransport[]}

const descriptors = (list: unknown): PublicKeyCredentialDescriptor[] =>
  ((list as Descriptor[] | undefined) ?? []).map(item => ({...item, id: fromBase64url(item.id)}))

const creationOptions = (json: Json): PublicKeyCredentialCreationOptions => {
  const user = json.user as {id: string; name: string; displayName: string}

  return {
    ...(json as unknown as PublicKeyCredentialCreationOptions),
    challenge: fromBase64url(json.challenge as string),
    user: {...user, id: fromBase64url(user.id)},
    excludeCredentials: descriptors(json.excludeCredentials),
  }
}

const requestOptions = (json: Json): PublicKeyCredentialRequestOptions => ({
  ...(json as unknown as PublicKeyCredentialRequestOptions),
  challenge: fromBase64url(json.challenge as string),
  allowCredentials: descriptors(json.allowCredentials),
})

const registrationJSON = (credential: PublicKeyCredential): Json => {
  const response = credential.response as AuthenticatorAttestationResponse

  return {
    id: credential.id,
    rawId: toBase64url(credential.rawId),
    type: credential.type,
    authenticatorAttachment: credential.authenticatorAttachment,
    clientExtensionResults: credential.getClientExtensionResults(),
    response: {
      clientDataJSON: toBase64url(response.clientDataJSON),
      attestationObject: toBase64url(response.attestationObject),
      transports: response.getTransports?.() ?? [],
    },
  }
}

const authenticationJSON = (credential: PublicKeyCredential): Json => {
  const response = credential.response as AuthenticatorAssertionResponse

  return {
    id: credential.id,
    rawId: toBase64url(credential.rawId),
    type: credential.type,
    authenticatorAttachment: credential.authenticatorAttachment,
    clientExtensionResults: credential.getClientExtensionResults(),
    response: {
      clientDataJSON: toBase64url(response.clientDataJSON),
      authenticatorData: toBase64url(response.authenticatorData),
      signature: toBase64url(response.signature),
      userHandle: toBase64url(response.userHandle),
    },
  }
}

class PasskeyError extends Error {}

const post = async (url: string, body: Json): Promise<Json> => {
  const response = await fetch(url, {
    method: "POST",
    credentials: "same-origin",
    headers: {"content-type": "application/json", accept: "application/json"},
    body: JSON.stringify(body),
  })

  const json = (await response.json().catch(() => ({}))) as Json
  if (!response.ok) throw new PasskeyError(String((json.error as Json | undefined)?.code ?? ""))
  return json
}

// The page's message for what went wrong.
const showError = (root: HTMLElement, error: unknown) => {
  const target = root.querySelector<HTMLElement>("[data-passkey-error]")
  if (!target) return

  const cancelled = error instanceof DOMException && error.name === "NotAllowedError"
  target.textContent =
    (cancelled ? root.dataset.errorCancelled : root.dataset.errorFailed) ?? ""
  target.hidden = false
}

const busy = (root: HTMLElement, on: boolean) => {
  root.querySelectorAll<HTMLButtonElement>("button").forEach(button => {
    button.disabled = on
  })
}

const signIn = async (root: HTMLElement) => {
  const auth = root.dataset.authPath ?? ""
  const options = await post(`${auth}/passkey/generate-authenticate-options`, {})
  const credential = (await navigator.credentials.get({
    publicKey: requestOptions(options),
  })) as PublicKeyCredential | null

  if (!credential) throw new PasskeyError("cancelled")

  const rememberMe = document.querySelector<HTMLInputElement>("#sign-in-remember-me")?.checked ?? false
  const result = await post(`${auth}/passkey/verify-authentication`, {
    response: authenticationJSON(credential),
    remember_me: rememberMe,
  })

  const next = result.two_factor_redirect === true ? root.dataset.twoFactor : root.dataset.redirect
  window.location.assign(next ?? "/")
}

const register = async (form: HTMLFormElement) => {
  const auth = form.dataset.authPath ?? ""
  const name = (new FormData(form).get("name") as string | null)?.trim() || undefined
  const options = await post(`${auth}/passkey/generate-register-options`, {})
  const credential = (await navigator.credentials.create({
    publicKey: creationOptions(options),
  })) as PublicKeyCredential | null

  if (!credential) throw new PasskeyError("cancelled")

  await post(`${auth}/passkey/verify-registration`, {
    response: registrationJSON(credential),
    ...(name ? {name} : {}),
  })

  window.location.assign(form.dataset.redirect ?? window.location.pathname)
}

const run = async (root: HTMLElement, action: () => Promise<void>) => {
  root.querySelector<HTMLElement>("[data-passkey-error]")?.setAttribute("hidden", "")
  busy(root, true)

  try {
    await action()
  } catch (error) {
    showError(root, error)
    busy(root, false)
  }
}

export const setUpPasskeys = () => {
  if (typeof window.PublicKeyCredential !== "function") return

  document.querySelectorAll<HTMLElement>('[data-passkey="sign-in"]').forEach(root => {
    root.hidden = false
    root
      .querySelector("button")
      ?.addEventListener("click", () => void run(root, () => signIn(root)))
  })

  document.querySelectorAll<HTMLFormElement>('form[data-passkey="register"]').forEach(form => {
    form.hidden = false
    form.addEventListener("submit", event => {
      event.preventDefault()
      void run(form, () => register(form))
    })
  })

  // Without WebAuthn, say so instead.
  document.querySelectorAll<HTMLElement>("[data-passkey-unsupported]").forEach(note => {
    note.hidden = true
  })
}
