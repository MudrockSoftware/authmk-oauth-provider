# Security Model

What the server defends against, the privileges it runs with, how it handles secrets and keys, and the rules every change must follow. It is a living document: each roadmap phase extends it (see `ROADMAP.md` §6). To report a vulnerability, see [SECURITY.md](../SECURITY.md).

---

## 1. Assets

| Asset | Why it matters |
|---|---|
| Signing keys (per realm) | Whoever holds one can mint tokens that every relying party accepts. |
| User credentials | Password hashes, TOTP seeds, passkey public keys, recovery codes. |
| Tokens and codes | Access, refresh, and ID tokens; authorization, device, and reset codes. A stolen refresh token is a long-lived session. |
| Client secrets | Let anyone act as the client. |
| Upstream secrets | Brokered IdP client secrets and tokens, SMTP and LDAP passwords. |
| `secret_key_base` | Signs and encrypts cookies; a leak allows forged sessions. |
| Personal data | Usernames, emails, attributes, IP addresses, login history. |
| Configuration | Decides who may sign in, where tokens go, and which proxies are believed. |
| Availability | Every relying party's sign-in depends on the server. |

## 2. Threat Actors

| Actor | Capabilities |
|---|---|
| Anonymous internet client | Sends any HTTP request to the public listener: credential stuffing, enumeration, CSRF, open redirects, malformed JWTs and parameters. The main attack surface. |
| Malicious relying party | A registered (or dynamically registered) client that tries to get tokens for other clients, users, or audiences, or to make the server fetch internal URLs (`jwks_uri`, `request_uri`, `sector_identifier_uri`, logos). |
| Malicious upstream IdP | Answers brokering requests with hostile tokens, assertions, or metadata. |
| Authenticated user | Valid (possibly stolen) credentials; tries to escalate to admin, read other users' data, or keep access after revocation. |
| Realm administrator | Full control of one realm; must not reach other realms or the host. |
| Network attacker | Between clients and the server, or between the server and its database or upstreams. |
| Local unprivileged user | Shell on the host; may read world-readable files and the process list. |

Out of scope: an attacker with root, or with the server user's privileges, on the host.

## 3. Privileges and Files

The packages and the container run the server as the unprivileged `authmk_oauth_provider` user, under the systemd sandbox in `rel/overlays/share/systemd/` (`ProtectSystem=strict`, `NoNewPrivileges`, no capabilities, a system-call filter).

| Path | Owner and mode | Holds |
|---|---|---|
| `/etc/authmk_oauth_provider/` | `root:authmk_oauth_provider 0750` | Config file (`0640`), `secret_key_base` (`0440`), TLS key files |
| `/var/lib/authmk_oauth_provider/` | `authmk_oauth_provider 0750` | SQLite database (`0600`, WAL mode) |

The server never writes to its config directory. To listen on ports below 1024, grant `CAP_NET_BIND_SERVICE` in the unit (commented out by default) or put a reverse proxy in front.

The single binary carries a musl C library that its Erlang runtime loads from a fixed path in `/tmp`. The package installs it there as root at boot (`systemd-tmpfiles`), and the wrapper scripts refuse to run if that file is a symlink, belongs to another user, is writable by others, or does not match the packaged SHA-256.

Erlang distribution is off (`RELEASE_DISTRIBUTION=none`): no EPMD port and no cookie. The CLI works without it, through `eval` and the management listener.

## 4. Network Exposure

| Listener | Default | Exposure |
|---|---|---|
| `[http]` | `127.0.0.1:4000` | Public, normally behind a TLS-terminating reverse proxy. |
| `[https]` | off | Public, when the server terminates TLS itself (`cipher_suite: :strong`, certificate reload without restart). |
| `[management]` | `127.0.0.1:9000` | Health and Prometheus metrics, **no authentication**. Keep it on a private address. |

- `X-Forwarded-For`, `-Proto`, `-Host`, and `-Port` are believed only from the networks in `[proxy] trusted`. From anyone else they are removed before any other code runs.
- When `[server] public_url` is `https`, plain HTTP is redirected to the public host (never to the request's `Host` header), HSTS is sent, and the session cookie is `Secure`. Session cookies are always `HttpOnly` and `SameSite=Lax`.

## 5. Secrets and Keys

- Secrets in the config file can be inline, in a file (`*_file`, absolute path), or in an environment variable (`*_env`). They are held in a struct whose `inspect/1` hides the value, so they cannot reach logs or crash reports by accident, and `config show` redacts them.
- Stored hashed (never reversible): passwords (Argon2id), tokens, authorization codes, client secrets, recovery codes.
- Encrypted at rest with a key from the config: realm signing keys, upstream IdP tokens and secrets, SMTP and LDAP passwords. (Phases 1–2 and 7.)
- Each realm gets its signing keys (RS256, ES256, EdDSA) when it is created, private halves encrypted with authmk's secret. Keys don't rotate yet; rotation with active, passive, and disabled states needs authmk (ROADMAP §3, A6).
- authmk's secret is derived from `secret_key_base` (`Plug.Crypto.KeyGenerator`, its own salt), so operators keep one secret. It encrypts the realm signing keys at rest and signs authmk's links and requests. Changing `secret_key_base` ends every session and makes the stored signing keys unreadable: realms get new keys, and tokens signed with the old ones stop verifying. Realms' SMTP passwords become unreadable too, and must be entered again.

## 6. Realms and the Shared User Pool

Realms are authmk organizations over one server-wide pool of users; a user joins realms as a member.

- Signing in needs a realm (`/realms/{realm}/auth/...`); authmk's sign-in endpoints refuse requests outside one, and no request can make a session without one. Self-service sign-up is closed until realms have registration settings (Phase 3).
- Only a realm's enabled members sign in through it. Non-members, turned-off members, and locked-out users get the same answer as a wrong password, in the same time.
- Clients, codes, tokens, consents, and signing keys belong to one realm. A `client_id` is unique within its realm, tokens and codes only work in their realm, and a sign-in request signed in one realm doesn't continue in another.
- The session cookie is server-wide, but a realm's clients count a user as signed in only with a realm session: a sign-in through that realm, within its idle and maximum lifetimes. A sign-in through another realm doesn't count.
- Lockouts and password policies are per realm, and so is their weakness: a user has one password, so it can be guessed through whichever of their realms has the weakest brute-force policy, and a password set through a lax realm is also the password for their stricter realms. authmk's per-address rate limits on the sign-in endpoints apply server-wide.
- User profile values belong to a realm, not to the server-wide user: a realm never sees another's, and a user's values go when they leave the realm. Values are checked against the realm's attribute definitions, and unknown attributes are refused. Validation patterns set by realm admins run with PCRE's match limit, so a pattern that backtracks badly fails the value instead of tying up the server.
- A realm sends password reset links only to its enabled members; anyone else gets the answer an unknown address gets. Reset requests outside a realm are refused.

## 7. OAuth Clients and Sign-in Pages

- Clients are made by operators (`<name>ctl client create`, later the admin console) or, only where a realm turns it on, through dynamic registration. `client_registration` is `off` by default; `authenticated` takes clients from the realm's signed-in members; `open` takes public clients from anyone, as MCP clients expect, and anyone can then put a client name and logo of their choosing on the realm's consent page. Registered clients must ask for consent: they never skip it.
- A client gets tokens only through the grants its settings allow: bearer-only clients never get any, and the client credentials grant needs `service_accounts`. authmk checks the client's credentials; the check of the grant comes first, so it tells an unauthenticated caller only whether that `client_id` may use that grant.
- Access tokens carry the user's profile and email claims for the scopes granted, and `allowed-origins` with the `web-origins` scope. They are JWTs any holder can read: don't grant scopes whose claims a client's browser code shouldn't see.
- Client secrets are shown once (on creation and rotation) and stored hashed. Rotation ends the old secret at once; a grace period needs authmk (A21).
- The sign-in, consent, and sign-out pages are plain HTML forms that post to authmk's endpoints within the realm. authmk checks each post's `Origin` against the server's public URL instead of a CSRF token, and the requests they carry (`oauth_query`, `logout_query`) are signed by authmk and expire after 10 minutes. Their redirect targets (`authmk_redirect`) must be relative paths or trusted origins. The pages send `Cache-Control: no-store` and `frame-ancestors 'none'`.
- The consent page shows a client's logo from its own URL: the user's browser fetches it, without a referrer.
- Two-factor authentication is authmk's `TwoFactor` (TOTP secrets and backup codes encrypted at rest, each code accepted once, at most 5 wrong codes per sign-in, 10 minutes to finish it). A user's second factor is server-wide, like the user. The realm's checks (an enabled member, a verified email address where asked) run before the second-factor prompt (`Realms.SignInGate`, listed before `TwoFactor`, since authmk runs the auth module's hooks after every plugin's), so the prompt doesn't tell outsiders that an account exists and has 2FA on. Every session made in a realm, whatever finished the sign-in, also needs an enabled membership (`database_hook(:before_create, :session)`).
- "Don't ask again on this browser" is authmk's signed trusted-device cookie, valid for 30 days for one user and one 2FA setup; turning 2FA off or setting it up again ends it everywhere.
- What a sign-in carries over its second step (the realm session's "remember me", and which earlier session's realm sessions move to the new one) is authmk's sign-in data, stored server-side with the challenge, not in the browser. Realm sessions move only between sessions of the same user.
- Signing in with a link or a code by email is off unless a realm turns it on (`magic_link`, `email_code`). Neither signs anyone up (`disable_sign_up`): accounts come through registration, with its rules. A link or a code goes only to the realm's enabled members; anyone else gets the same answer and no email (`Realms.Policy`), so the pages don't tell who has an account. That answer skips storing a token, so it is a little faster: the difference is a single database write, and both endpoints are rate limited. Links work once, for 10 minutes, and are stored hashed; codes are stored encrypted, work once, for 10 minutes, and stop after 3 wrong guesses. The membership check, verified-email rule (a link or code proves the address), and 2FA apply as with a password. Every link authmk puts in an email (sign-in, verification, password reset) points at the realm's `/realms/{realm}/auth` (authmk's `endpoint_base_url`), so it runs with the realm as tenant. A link only remembers the session across browser restarts if the realm allows remember me and the user ticked it. The address for a code stays in the page's form, never in a URL. EmailOTP handles only sign-in codes (`types: [:sign_in]`): resetting a password, verifying, or changing an address use the realm's links and rules, and authmk refuses other code types.
- Passkeys are off unless a realm turns them on (`passkeys`). authmk's `Passkey` plugin checks them (challenges work once and expire, a counter that goes backwards is refused); the realm's checks apply as with a password, and a passkey that didn't verify the user (PIN, biometrics) still asks for the second factor. Adding, renaming, and removing passkeys needs a live sign-in through the realm. A realm's passkeys belong to its public URL (its frontend URL when set, else the server's): that origin is checked, its host is the relying party id, and authenticators show the realm's name. Changing a realm's frontend host makes its existing passkeys unusable there. The page's script talks to authmk's JSON endpoints, which check the origin.
- Login alerts (`login_alerts`, off by default): the realm's pages give each browser a random id in the `aop_browser` cookie (HttpOnly, `SameSite=Lax`, two years); the server keeps only its SHA-256 per user (`known_browsers`). An alert names the browser and system from fixed lists (never the User-Agent's own text), the time, and the IP address, and goes only to the account's own address.
- Members turn 2FA on and off, and get new backup codes, on the realm's account page (`/realms/{realm}/account/two-factor`, `AccountController`). It needs a live sign-in through that realm, and so do authmk's 2FA settings endpoints within the realm (`Realms.Policy`); every change asks for the password. The forms posting to our controller carry a CSRF token, and authmk checks their origin as well. The page is `no-store` and can't be framed. The key and backup codes are shown once, at setup: after a wrong code, the form sends them back only to show them again; authmk checks codes against the key it stored, so a changed value can't turn 2FA on with another key. The QR code is drawn on the server (no third-party service sees the key).
- The admin console (`/admin`) is for owners and admins of the `master` realm (`authmk_oauth_providerctl admin create`), with a live sign-in through the master realm (`Admins.allowed?/2`). Every LiveView mount checks it again, so a disabled membership or an ended master session shuts the console at the next page. Admins can't disable or remove themselves in the master realm from the console. A new client's secret is shown once, in the page after it is made (or after a new one), and never stored in plain text. Admins setting a user's password go through the realm's password policy. Console changes are recorded in authmk's audit log under the realm changed (`AdminEvents`, `admin.*`, with ids and names but never secrets or passwords), kept 90 days; the audit log's JSON endpoints are off, so only admins read it, on the console's events page. LiveViews have no request, so these events have no IP address.
- Claim mappers (`Mappers`) are set by admins only. They can't set protocol claims (`sub`, `iss`, `aud`, `exp`, `scope`, `azp`, ...); an audience mapper only adds to `aud`. A user attribute mapper reads the profile attributes and user fields an admin names, so an admin choosing one decides that the attribute goes to the realm's clients (or one client's). A client limited to some scopes is refused the rest (`invalid_scope`).
- Account page: changing the email address goes through authmk's change-email flow, only with a live sign-in through the realm (`Policy`). A verified address must approve the change by a link sent to it before the new address gets its confirmation link, so a stolen session alone can't move the account to another address; the address changes only once the new one confirms. The answer is the same whether or not the new address is taken. A member can leave a realm (with a ticked confirmation and the CSRF token); it removes their membership, profile values, roles, groups, realm sessions, and consents there, and refuses a realm's last owner. Deleting the server-wide user is left to admins.
- Roles and groups are per realm: granting, composites, and group roles only take a role of the same realm, and leaving a realm takes away its roles and groups. Composite roles are expanded with a visited set, so a cycle can't loop. Tokens carry roles only with the `roles` scope.
- The account page (`/realms/{realm}/account`) needs a live sign-in through the realm, like the 2FA page; so do authmk's `update-user` for that realm (`Realms.Policy`). Changing the password needs the current one and passes the realm's password policy. Ending a session or removing an app's access posts to our controller with a CSRF token, and only reaches the member's own sessions and consents; removing access also ends the app's tokens for the member. Session lists (the member's own, and admins') show the browser and system from the same fixed lists as login alerts, and the IP address authmk stored for the session.
- Registration is off unless a realm turns it on (`Realms.LoginSettings`). When it is on, anyone can create an account in the realm; the realm's password policy and profile attributes are checked, and with `verify_email` the account can't sign in until its email address is verified. Because users are shared between realms, registering an address that already has an account in another realm fails with authmk's `user_already_exists`, which tells the caller the address is known to the server.
- The forgot-password page answers the same whether or not the address has an account. Reset links are sent only to the realm's enabled members.
- A realm's branding (`Realms.Branding`) is a logo URL and two colours, never CSS or markup. Colours must be `#rrggbb` and are written into a `style` attribute as custom properties, so they can't carry other CSS. The logo must be an `https` URL; users' browsers fetch it from that server without a referrer, so that server learns their IP addresses and when they open the sign-in page. Custom CSS is not offered, because it could read what users type into the pages.
- The language picker's choice is kept in a `locale` cookie (`HttpOnly`, `SameSite=Lax`, `Secure` with an https public URL, one year). It holds only a locale code from the realm's list; other values are ignored. Each request starts in English, so a language picked on one request never carries over to another on the same connection.

## 8. Email

- Email goes out through the SMTP server in `[email]`, or a realm's own when the operator allows it (`[email] realm_servers`, off by default: a realm admin who can set an SMTP host can make the server connect to any host it can reach).
- The SMTP server's certificate is verified against the system's CA certificates, with STARTTLS (required, not opportunistic) or implicit TLS. `security = "none"` sends in plain text, credentials included; it is meant for a relay on the same host.
- Realm SMTP passwords are stored encrypted with authmk's secret (AES-GCM, `Authmk.Crypto`), never shown back, and redacted from `inspect/1`.
- Sender names and addresses set by realm admins are checked: addresses must be valid, and names can't contain line breaks or other control characters (no header injection).
- Logs of failed deliveries name the kind of email and the SMTP error type only: never addresses, links, or the SMTP server's reply.
- Emails come from our own templates (`AuthmkOAuthProviderWeb.EmailTemplates`). Everything put in them (realm name, links, logo URL) is escaped by HEEx. Their language comes from the page's hidden `locale` field, the `locale` cookie, or `Accept-Language`, limited to the realm's languages, so a request can only pick among translations we ship. A realm's logo URL appears in its emails: mail clients that load images tell the logo's server when the email is opened.

## 9. Logs and Telemetry

- No tokens, passwords, secrets, or personal data in logs or telemetry.
- Request parameters in logs are filtered by an allow-list (`config :phoenix, :filter_parameters`); everything else shows as `[FILTERED]`.
- The repo logs no queries.
- Telemetry metadata goes through `AuthmkOAuthProvider.Telemetry`, which keeps only the listed keys and only atoms and short identifiers. Metric labels are route patterns, realm names, client IDs, and enums.
- Each request carries a `request_id` (also returned as `x-request-id`) for correlating logs without personal data.

## 10. Rules for Every Change

- Atoms are never created from untrusted input.
- Outbound HTTP uses Req, never follows redirects, and blocks private, loopback, and link-local addresses unless an admin allows them (SSRF).
- Every parser of untrusted input (JWT, TOML, SAML XML, LDAP) has size and depth limits, and gets property-based or fuzz tests.
- Comparisons of secrets are constant-time.
- Login, registration, and reset give the same answers and timing whether or not the account exists.
- Every form is CSRF-protected (a token for the server's own forms; an `Origin` check for forms posting to authmk); every credential endpoint is rate-limited and brute-force protected.
- Dependencies: npm packages at least 3 days old (`minimumReleaseAge`), lockfiles committed, `mix hex.audit` in CI.
