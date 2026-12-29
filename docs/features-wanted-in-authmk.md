# Features wanted in authmk

Everything this server needs from authmk that authmk 1.3.0 doesn't do yet, by roadmap phase. The larger changes are items in `ROADMAP.md` §3 (A1, A2, ...), which has their details; they are only named here. The rest are described here, each with what we do meanwhile, so the workaround can go when authmk has the feature.

Items marked **Done in authmk 1.3.0** are kept here until we use them: **used** means our workaround is gone, **not used yet** names the phase that will. Checked against authmk 1.3.0. Plugins that know about tenants: `OAuthProvider`, `JWT`, `TwoFactor`, `Passkey`, `Captcha`, `AuditLog` (`tenants: true`), and the `endpoint_base_url` option; the others still need tenant support, listed under their phase.

## Phase 0: foundations

- **Hot reload of authmk's options** (A3): options come from TOML at boot; changing them needs a restart.

## Phase 1: realms, users, sessions

- **Password expiry** needs required actions (A10).

## Phase 2: OIDC core

- A2 (each later authmk schema change, as a migration that works on all three databases), A4 (`DeviceAuthorization` with `tenants: true`), A6 (key states set by an admin; a public way to make a tenant's keys up front: meanwhile we sign an empty token per algorithm when a realm is created), A9 (form post, `acr`/`amr`, `claims`, `login_hint`, `ui_locales`, `prompt=create|select_account`, `id_token_hint`, front-channel logout, signed userinfo, `POST` to end-session), A21 (public client management with a tenant: meanwhile we call `OAuthProvider.Clients.update/3` and `rotate_secret/2`, which are internal; secret rotation grace period; short client IDs; both secret methods per client), A22 (`client_secret_jwt`), A23 (password grant), A24 (`validate_redirect_uri` with the client), A25 (service-account `sub`, `azp`, claims per token type), A26 (server-side user creation), A27 (RFC 7592).

## Phase 3: login experience

- **Required actions and step-up** (A10); `acr`/`amr` (A9).
- **Done in authmk 1.3.0: CAPTCHA token from a form field.** `Captcha` also reads the providers' own fields (`cf-turnstile-response`, `g-recaptcha-response`, `h-captcha-response`, `cf-captcha-response`) and `captcha_response`. Not used yet: CAPTCHA on our login pages, with the realm settings.
- **Done in authmk 1.3.0: CAPTCHA settings per tenant.** `provider`, `secret_key`, and `site_key` take `fn ctx -> ... end`; a `nil` secret means no CAPTCHA for that request. Not used yet (with the item above).
- **Done in authmk 1.3.0: proof-of-work fields in forms.** `pow_challenge` and `pow_nonce` form fields, next to the headers. Not used yet.
- **WebAuthn as a second factor** and **HOTP** in `TwoFactor`.
- **OTP policy per tenant.** Partly done in authmk 1.3.0: `totp_period` takes `fn ctx -> seconds end`. Digits and algorithm are still fixed (NimbleTOTP's 6 digits, SHA-1), and HOTP is missing.
- **Done in authmk 1.3.0: remember me on magic links.** `POST /sign-in/magic-link` takes `remember_me` (default `true`, as before), kept with the token. Used: the realm's email-link page sends `remember_me` (a checkbox when the realm allows remember me, `false` otherwise).
- **Done in authmk 1.3.0: links in emails under the tenant's path.** New `endpoint_base_url: fn ctx -> url end` option, used for every link authmk builds. Used: `endpoint_base_url` returns the realm's `/realms/{realm}/auth` (`Realms.Resolver.endpoint_base_url/1`), so magic links, verification and reset links open in the realm.
- **Done in authmk 1.3.0: `two_factor_page` as a function.** Not used yet: our two-factor page needs the authorization request, which a magic link's redirect doesn't carry, so `LoginController.email_link` still turns `additional_verification_required` into the realm's two-factor page.
- **Done in authmk 1.3.0: passkey `origin`, `rp_id`, `rp_name`, and `user_verification` as functions.** Used: the realm's frontend URL and name. A realm setting to require user verification is still to do (Phase 3).
- **Done in authmk 1.3.0: EmailOTP by code type.** New `types` option (`types: [:sign_in]` leaves the other endpoints out, and refuses their codes). Used: `types: [:sign_in]`; only `check-verification-otp` stays in `disabled_paths`.
- **New-device sign-ins.** An event or hook when a user signs in from a browser they haven't used (authmk already keeps trusted-device cookies for 2FA). Meanwhile: `AuthmkOAuthProvider.LoginAlerts` keeps its own browser cookie and `known_browsers` table. Not done: our own version works and is small.
- **Running app jobs in authmk's background.** Already public: `Authmk.Background.callback/3` has its own docs and is listed in authmk's plugin guide. Nothing to do.
- **Done in authmk 1.3.0: `id` parameters.** The passkey rename and delete endpoints take `passkey_id` as well as `id`. Used: the passkey forms post `passkey_id`.
- Theme-friendly components (A12) and translatable copy and errors (A11): we use our own pages and emails, so these only matter for authmk's error messages in JSON answers, which stay English.

## Phase 4: roles, groups, client scopes, mappers

- A13 (groups as a core model; client and composite roles). Meanwhile: built here (`AuthmkOAuthProvider.Roles` and `Groups`, our own tables), and put in tokens through `access_token_claims`. When authmk has groups (shared with SCIM, Phase 12), ours should move onto them. A14 (client scopes as records, default scopes granted unasked), A25 (claims per token type: ID token, access token, userinfo).
- **Claims in introspection responses.** Mappers can be set for introspection, but there is no hook for what an introspection response adds beyond the token's own claims. (To confirm when Phase 4 starts.)

## Phase 5: admin console and API

- A26 (creating users from server code): done in authmk 1.3.0 as `Authmk.Import.user/2`, which also takes an id and a password hash. Used: the admin console adds users with it (`AuthmkOAuthProvider.Users.add/2`).
- **Listing an organization's members with their users.** `Organization` has no paged list of members joined to their user rows, with a search over email, name, and username. Meanwhile: `AuthmkOAuthProvider.Users.list/2` queries authmk's `users` and `members` tables itself (at most 100 rows, no paging).
- **Short client IDs from server code** (part of A21): `create_client/3` refuses a `client_id` under 8 characters, so `grafana` or `crm` can't be kept, as existing deployments use. Meanwhile: the console asks for 8 or more characters.
- **Tenant-scoped administration.** `Admin`'s roles, user management, and impersonation are server-wide (`user.role`). Realm admins must only reach their realm's members, and impersonation must stay inside the realm. Meanwhile: nothing (no admin API yet); we expect to keep realm admin rights in our own tables and call `Admin` only from server code.
- **Done in authmk 1.3.0: audit events per tenant.** `AuditLog`'s `tenants: true` keeps the request's tenant in a new `tenant` column, and lists one tenant's events (`list_events/2` and `log/3` take `tenant:`). Needs our migration of authmk's tables for the new column. Not used yet (Phase 5: turn on `AuditLog` with `tenants: true`, and migrate its table).

## Phase 6: account console

- **Done in authmk 1.3.0: consents as an API.** `GET /oauth2/get-consents` and `POST /oauth2/revoke-consent`, and `OAuthProvider.list_consents/3` and `revoke_consent/4` (`tenant:`); revoking also ends the client's tokens for the user. Used: `AuthmkOAuthProvider.Consents` calls `list_consents/3` and `revoke_consent/4`.
- Offline access to list and revoke (A17); linked accounts (A15).
- **Changing a user's name only within the rules of a realm's profile.** `update-user` takes any of the user's input fields; we gate it on a live realm session, but the realm's user profile (required, read-only, validated attributes) isn't checked there. A hook to validate `update_user` input per tenant, or an `input` filter function, would let the account page edit profile attributes. Meanwhile: the account page edits only the name.

## Phase 7: identity brokering

- A15 (providers stored per tenant at runtime, first-login flow, IdP mappers, upstream tokens).
- **SAML SP (`SSO`) per tenant**, for SAML IdPs as upstream of a realm.
- **Upstream logout.** Signing out ends the upstream session too (OIDC RP-initiated logout at the IdP, SAML SLO).

## Phase 8: advanced OAuth

- A4 (device flow per tenant), A16 (token exchange, JAR, JARM, CIBA, ID token encryption), A17 (offline sessions).
- **mTLS-bound tokens and client authentication** (RFC 8705: `tls_client_auth`, `self_signed_tls_client_auth`, `cnf.x5t#S256`). Not in authmk.
- **Rich Authorization Requests** (RFC 9396, `authorization_details`). Not in authmk.
- **Encrypted userinfo responses** (with ID token encryption, A16).
- **Client policies**: conditions and executors (require PKCE, PAR, DPoP, signed request objects, algorithms) checked by authmk per client, so FAPI 2.0 profiles can be enforced. Possibly doable with our hooks; to confirm when Phase 8 starts.

## Phase 9: import, export, migration

- **Done in authmk 1.3.0: imported password hashes.** `legacy_password_hashers: [Authmk.Password.PBKDF2]` checks `$pbkdf2-<sha1|sha256|sha512>$<iterations>$<salt>$<hash>` hashes and rehashes with `password_hasher` at the next sign-in. Our import joins the exported salt, hash, and iterations into that format. Not used yet (Phase 9, realm import).
- **Done in authmk 1.3.0: users with a given id**, and with a password hash: `Authmk.Import.user/2`. Not used yet (Phase 9, and the CLI's user creation).
- **Done in authmk 1.3.0: TOTP secrets from elsewhere.** `Authmk.Import.totp/3` (base32 secret; returns new backup codes). Not used yet (Phase 9).
- **Signing keys from elsewhere.** Partly done in authmk 1.3.0: `JWT.import_key/3` (JWK or PEM, `algorithm:`, `tenant:`) signs with the old key, but under a new `kid`, so relying parties that cached the old JWKS fetch it again, and tokens issued before the move (with the old `kid`) don't verify here. Keeping the `kid` is still wanted.
- **Done in authmk 1.3.0: clients with a given secret.** `create_client/3` takes `client_secret:` (stored hashed). Not used yet (Phase 9).

## Phase 10: events, audit, observability

- A18 (outbound webhooks from the audit log).
- **Done in authmk 1.3.0: tenant in telemetry metadata.** `[:authmk, :endpoint, ...]` events carry `tenant`, and OpenTelemetry spans `authmk.tenant`. Not used yet (Phase 10: per-realm metrics).
- **Audit events per tenant** (done, see Phase 5).
- **Geo lookups per tenant** for new-location alerts: `Security`'s `geo_lookup` and `impossible_travel` are fixed for the server.

## Phase 11: user federation

- A19 (LDAP and Active Directory: bind authentication, sync, mappers, password changes). That includes a hook for checking a password against another store at sign-in.

## Phase 12: organizations and SCIM

- **Organizations inside a tenant.** Our realms already are authmk organizations; customer organizations inside a realm need organizations scoped to a tenant (or nested), with their own members, invitations, domains, and IdPs.
- **SCIM per tenant**, provisioning a realm's users and groups (with A13's groups).

## Phase 13: SAML IdP

- A20.

## Phase 14: clustering

- Nothing known yet beyond A2 (migrations that stay compatible with the previous release). authmk's `secondary_storage` and database rate limits cover shared state.
