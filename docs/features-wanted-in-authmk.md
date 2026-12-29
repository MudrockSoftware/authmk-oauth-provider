# Features wanted in authmk

Everything this server needs from authmk that authmk 1.3.0 doesn't do yet, by roadmap phase. The larger changes are items in `ROADMAP.md` §3 (A1, A2, ...), which has their details; they are only named here. The rest are described here, each with what we do meanwhile, so the workaround can go when authmk has the feature.

Only what authmk doesn't do yet. Checked against authmk 1.3.0. Plugins that know about tenants: `OAuthProvider`, `JWT`, `TwoFactor`, `Passkey`, `Captcha`, `AuditLog` (`tenants: true`), and the `endpoint_base_url` option; the others still need tenant support, listed under their phase. What 1.3.0 added that we don't use yet is listed in `ROADMAP.md` under the phase that will use it.

## Phase 0: foundations

- **Hot reload of authmk's options** (A3): options come from TOML at boot; changing them needs a restart.

## Phase 1: realms, users, sessions

- **Password expiry** needs required actions (A10).

## Phase 2: OIDC core

- A2 (each later authmk schema change, as a migration that works on all three databases), A4 (`DeviceAuthorization` with `tenants: true`), A6 (key states set by an admin; a public way to make a tenant's keys up front: meanwhile we sign an empty token per algorithm when a realm is created), A9 (form post, `acr`/`amr`, `claims`, `login_hint`, `ui_locales`, `prompt=create|select_account`, `id_token_hint`, front-channel logout, signed userinfo, `POST` to end-session), A21 (public client management with a tenant: meanwhile we call `OAuthProvider.Clients.update/3` and `rotate_secret/2`, which are internal; secret rotation grace period; short client IDs; both secret methods per client), A22 (`client_secret_jwt`), A23 (password grant), A24 (`validate_redirect_uri` with the client), A25 (service-account `sub`, `azp`, claims per token type), A26 (server-side user creation), A27 (RFC 7592).

## Phase 3: login experience

- **Required actions and step-up** (A10); `acr`/`amr` (A9).
- **WebAuthn as a second factor** and **HOTP** in `TwoFactor`.
- **OTP policy per tenant.** TOTP digits and algorithm are fixed (NimbleTOTP's 6 digits, SHA-1), and HOTP is missing.
- **New-device sign-ins.** An event or hook when a user signs in from a browser they haven't used (authmk already keeps trusted-device cookies for 2FA). Meanwhile: `AuthmkOAuthProvider.LoginAlerts` keeps its own browser cookie and `known_browsers` table. Not done: our own version works and is small.
- **Running app jobs in authmk's background.** Already public: `Authmk.Background.callback/3` has its own docs and is listed in authmk's plugin guide. Nothing to do.
- Theme-friendly components (A12) and translatable copy and errors (A11): we use our own pages and emails, so these only matter for authmk's error messages in JSON answers, which stay English.

## Phase 4: roles, groups, client scopes, mappers

- A13 (groups as a core model; client and composite roles). Meanwhile: built here (`AuthmkOAuthProvider.Roles` and `Groups`, our own tables), and put in tokens through `access_token_claims`. When authmk has groups (shared with SCIM, Phase 12), ours should move onto them. A14 (client scopes as records, default scopes granted unasked), A25 (claims per token type: ID token, access token, userinfo).
- **Claims in introspection responses.** Mappers can be set for introspection, but there is no hook for what an introspection response adds beyond the token's own claims. (To confirm when Phase 4 starts.)

## Phase 5: admin console and API

- **Listing an organization's members with their users.** `Organization` has no paged list of members joined to their user rows, with a search over email, name, and username. Meanwhile: `AuthmkOAuthProvider.Users.list/2` queries authmk's `users` and `members` tables itself (at most 100 rows, no paging).
- **Short client IDs from server code** (part of A21): `create_client/3` refuses a `client_id` under 8 characters, so `grafana` or `crm` can't be kept, as existing deployments use. Meanwhile: the console asks for 8 or more characters.
- **Tenant-scoped administration.** `Admin`'s roles, user management, and impersonation are server-wide (`user.role`). Realm admins must only reach their realm's members, and impersonation must stay inside the realm. Meanwhile: nothing (no admin API yet); we expect to keep realm admin rights in our own tables and call `Admin` only from server code.

## Phase 6: account console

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

- **Signing keys from elsewhere.** `JWT.import_key/3` gives the imported key a new `kid`, so relying parties that cached the old JWKS fetch it again, and tokens issued before the move (with the old `kid`) don't verify here. Keeping the `kid` is still wanted.

## Phase 10: events, audit, observability

- A18 (outbound webhooks from the audit log).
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
