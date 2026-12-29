# Roadmap

An identity and access management server written in Elixir/OTP and built on [authmk](https://github.com/MudrockSoftware/authmk): an OAuth 2.1 and OpenID Connect provider with realms, clients, roles, groups, identity brokering, user federation, and admin and account consoles.

It ships as one application:

- configured by one TOML file;
- storing its data in SQLite (the default), PostgreSQL, or MySQL, picked at runtime;
- migrating its own database at startup, the way [Sovite](https://github.com/mudrockdev/sovite) does.

It is licensed under the GNU AGPL v3.

This document lists the features to build, the standards to implement, the work needed in authmk, and the order to build them in.
The identity provider source in `example/` is the behavioural reference (it is not part of this repository).

| Milestone | Scope |
|---|---|
| **0.1** | One realm issues OIDC tokens to confidential and public clients |
| **0.5** | Realms, roles, groups, mappers, MFA, admin console: usable for internal SSO |
| **1.0** | Production-ready for common OIDC deployments, passes OpenID certification |
| **2.0** | Enterprise: LDAP/AD federation, SAML IdP, organizations, clustering |

---

## 1. Vision & Principles

- **Secure by default.** PKCE required, exact redirect URI matching, no implicit or password grant unless a client turns them on, refresh token rotation, hashed tokens, secrets encrypted at rest, modern signing algorithms.
- **Correct before clever.** Strict compliance with the OAuth and OIDC specifications, checked by the OpenID conformance suite in CI.
- **Drop-in where it matters.** Widely used endpoint paths (`/realms/{realm}/protocol/openid-connect/...`), discovery documents, and token claim shapes (`realm_access`, `resource_access`, `preferred_username`, `azp`), plus realm JSON import. Existing relying parties and API gateways keep working when they switch.
- **Simple operations.** One binary, one TOML file, no external services needed. The database migrates itself. SQLite works for small installs, and PostgreSQL or MySQL for larger ones.
- **Framework first.** Anything that is generic auth (protocol features, credentials, federation) goes into authmk so every authmk app gets it. This application holds the IdP product: realms as a product concept, consoles, configuration, packaging, and compatibility with existing deployments.
- **OTP-native.** Supervised, isolated processes. Hot config reload. Clustering on Erlang distribution instead of an external cache.
- **Observable.** Login and admin events, telemetry, Prometheus metrics, health endpoints, structured logs without secrets.

### Non-goals

- Java-style plugin SPIs, server-side template-engine themes, or command-line compatibility with other servers. Extension points are Elixir behaviours; themes are branding plus template overrides.
- Authorization Services (UMA 2.0 policies and permissions) before 2.0. It may be reconsidered afterwards.
- Verifiable credentials (OID4VCI / OID4VP), Docker registry auth, and user lifecycle workflows before 2.0.
- Distributed in-memory data grids; state lives in the database, with ETS or Redis secondary storage where authmk supports it.

---

## 2. Architecture Overview (target)

| Component | Role |
|---|---|
| Config | TOML loading, schema validation, defaults, `config check`, hot reload |
| Database | One Ecto repo per adapter, chosen at runtime; compiled migrations run at boot |
| Realm context | Resolves the realm from the request path or host; per-realm settings, keys, issuer |
| Protocol: OIDC | Authorization, token, userinfo, logout, introspection, revocation, device, PAR, CIBA endpoints |
| Protocol: SAML | SAML 2.0 IdP (2.0) |
| Login flows | Login, registration, reset, required actions, MFA, consent, step-up |
| Credentials | Password, TOTP, WebAuthn/passkeys, recovery codes, email OTP, magic link |
| Directory | Users, attributes and user profile, roles (realm, client, composite), groups |
| Clients | Clients, client scopes, protocol mappers, service accounts, client policies |
| Brokering | External OIDC, SAML, and social IdPs; first-login flow; IdP mappers |
| Federation | LDAP / Active Directory (2.0) |
| Keys | Per-realm signing and encryption keys, rotation |
| Events | Login and admin events, retention, webhooks |
| Admin console | Phoenix LiveView UI for operators and realm admins |
| Admin API | REST API that the CLI and automation use |
| Account console | Phoenix LiveView UI for end users |
| CLI | Config check, realm import/export, user and client admin, key rotation |

The login pages, consoles, and emails are Phoenix and LiveView, styled with the mudrock.dev theme: daisyUI 5 with the `mudrock` and `mudrock-dark` themes, Lucide icons, and Inter, following mudrock.dev's `DESIGN_GUIDE.md`. Login pages work without JavaScript, except for WebAuthn.

---

## 3. Work Needed in authmk

authmk already provides most of the OAuth 2.1/OIDC server (`Authmk.Plugins.OAuthProvider`): authorization code with PKCE, refresh rotation with reuse detection, client credentials, device code, JWT bearer grant, PAR, DPoP, resource indicators, RFC 9068 JWT access tokens, introspection, revocation, dynamic registration, pairwise subjects, RP-initiated and back-channel logout. It also provides the credential methods, 2FA, social login, OIDC/SAML SP SSO, SCIM, organizations, rate limiting, and audit logs.

These are the changes this project needs from the framework, in the order the phases need them. `docs/features-wanted-in-authmk.md` lists everything still needed from authmk by phase: these items by name, and the smaller ones (each with what we do meanwhile) in full. Items marked done are in authmk 1.2.3. This project always uses authmk's Hex release, never a local checkout.

**In authmk 1.3.0, not used yet** (use them when the phase comes): CAPTCHA per tenant and from form fields, proof-of-work form fields (Phase 3); `two_factor_page` as a function (Phase 3, needs the authorization request carried through a magic link); `tenant` in endpoint telemetry (Phase 10); `Authmk.Import.totp/3`, `legacy_password_hashers` with `Authmk.Password.PBKDF2`, `create_client/3` with `client_secret:`, `JWT.import_key/3` (Phase 9).

**Realms are authmk organizations.** A realm is an organization (`Authmk.Plugins.Organization`) plus this app's own realm settings tables. Users are one pool: a user belongs to realms as a member, and email and username are unique across the server. Signing in to a realm's clients needs membership (the OAuth provider's `reference_access`). authmk's `tenant` option carries the realm (the organization id) on every request, and the OAuth provider and JWT plugin keep clients, tokens, and keys per tenant.

| # | Change in authmk | Why | Needed by |
|---|---|---|---|
| A1 | ~~Runtime repo selection~~ **Not needed in authmk.** authmk reaches the database only through `config.repo`; our `Repo` dispatcher forwards what it calls (`transact`, `checkout`, `query!`, `__adapter__`) to the adapter's repo module | The adapter comes from TOML at boot | Phase 0 |
| A2 | **Adapter-neutral, compiled migrations.** Generate or ship migration *modules* that run on SQLite, PostgreSQL, and MySQL alike (today the generator renders for the repo's adapter: SQLite gets table rebuilds where the others get `ALTER`s), and expose them as a versioned list for `Ecto.Migrator.run/4`. The first one is in `lib/` (`Repo.Migrations.CreateAuthmkTables`, as authmk 1.2.2 renders it, the same for all three adapters), and a test fails when authmk's schema needs another | The app migrates itself at startup on any adapter, including authmk's later schema changes | Phase 1 (first migration), later releases (schema changes) |
| A3 | ~~Runtime options from the host~~ **Not needed in authmk.** `Auth.configure/1` puts the options from TOML into the application environment before the auth module starts, as for the endpoint; authmk's secret is derived from `secret_key_base`. Hot reload of authmk's options is still missing | Options come from TOML, not `config/*.exs` | Phase 0 |
| A4 | **Done: tenants.** A `tenant` option (`fn conn -> tenant | nil`) on `Authmk.Context`; the OAuth provider's `tenants: true` (clients and tokens per tenant, `client_id` unique per tenant, signed requests bound to their tenant) and the JWT plugin's `tenants: true` (keys and JWKS per tenant). Users, sessions and sign-in methods stay server-wide; per-realm password policy, enabled sign-in methods, and lockouts use authmk hooks (`before_endpoint`) here Still missing: `Authmk.Plugins.DeviceAuthorization` with `tenants: true` (the device endpoint at `/realms/{realm}/protocol/openid-connect/auth/device`) | Realms are created at runtime | Phase 1, Phase 2 (device) |
| A5 | **Done: issuer and endpoint URLs per request.** `issuer`, `login_page`, `consent_page`, `logout_page` as functions of the context; `endpoint_url` for discovery and the URLs DPoP proofs and client assertions are checked against. The app rewrites `/realms/{realm}/protocol/openid-connect/*` to authmk's paths | Realm-scoped, compatible URLs | Phase 2 |
| A6 | **Done: several signing algorithms.** The JWT plugin's `extra_algorithms` (each with its own keys in the JWKS) and a per-client `signing_algorithm`. Still missing: keys in an active, passive, or disabled state set by an admin (today: time-based rotation and grace period, set for the whole app); a public way to make a tenant's keys up front (the app signs an empty token per algorithm when a realm is created) | Many relying parties only support RS256 | Phase 2 |
| A7 | **Done: access token claims and always-JWT.** `jwt_access_tokens: true` and `access_token_claims` | Roles and groups in access tokens | Phase 2 |
| A8 | **Done: per-client settings.** `client_options` (code, access, ID, and refresh token lifetimes, required PAR, signing algorithm); grants, PKCE, consent skipping, and DPoP were already per client | Per-client configuration | Phase 2 |
| A9 | **Missing OIDC pieces.** `response_mode=form_post`, `acr`/`amr` and `acr_values`, `claims` request parameter, `login_hint`, `ui_locales`, `prompt=create` and `select_account`, `id_token_hint` handling in authorization requests, front-channel logout, signed userinfo responses, `POST` to the end-session endpoint (OIDC RP-Initiated Logout 1.0 §2 requires GET and POST; authmk takes GET only) | OIDC Core and certification | Phase 2–3 |
| A10 | **Authentication flow building blocks.** Required actions (update password, verify email, configure TOTP, accept terms, update profile) as a pending-actions step on the session, and step-up by `acr` level | Required actions and step-up | Phase 3 |
| A11 | **Localisation hooks.** Translatable copy in components and emails (a gettext backend or a message callback), locale picked per request | Login pages in the user's language | Phase 3 |
| A12 | **Theme-friendly components.** Components and emails that use only daisyUI semantic classes (so a custom theme such as `mudrock` applies), take extra classes or slots, and use Lucide icons where they show icons | We use the mudrock.dev daisyUI theme and Lucide | Phase 3 |
| A13 | **Groups as a core model** (shared with SCIM), and **client-scoped and composite roles** next to `AccessControl` | Directory model | Phase 4 |
| A14 | **Client scopes as records**, with attached claim mappers, default and optional scopes per client; default scopes granted without being asked for (relying parties expect `profile`, `email`, `roles`, `web-origins`, `acr`, `basic` by default) | Client scopes and protocol mappers | Phase 4 |
| A15 | **Runtime-managed external IdPs per tenant.** Brokered OIDC/SAML/social providers stored in the database per tenant, a first-login flow (link, review profile, create), IdP mappers, optional storage of the IdP's tokens | Identity brokering | Phase 7 |
| A16 | **Token exchange (RFC 8693)**, **JAR (RFC 9101)**, **JARM**, **CIBA**, **ID token encryption (JWE)** | Advanced OAuth | Phase 8 |
| A17 | **Offline sessions** that outlive the browser session for `offline_access` | Offline tokens | Phase 8 |
| A18 | **Outbound event webhooks** from the audit log | Event listeners | Phase 10 |
| A19 | **LDAP / Active Directory plugin** on OTP `:eldap`: bind authentication, import and sync, attribute and group mappers, password change through LDAP | User federation | Phase 11 |
| A20 | **SAML 2.0 IdP** (authmk is SP only today), reusing its xmerl/public_key SAML code | SAML clients | Phase 13 |
| A21 | **Server-side client management.** Public `update_client`, `rotate_client_secret`, `get_client`, `list_clients`, `delete_client` with a tenant (the app calls `OAuthProvider.Clients.update/3` and `rotate_secret/2`, which are internal); secret rotation with a grace period (the old secret works for a while); server-chosen `client_id`s shorter than 8 characters (existing deployments have `grafana`, `app`); clients with a secret accepting both `client_secret_basic` and `client_secret_post` | Clients managed by admins, compatible client IDs | Phase 2 |
| A22 | **`client_secret_jwt`.** Needs the secret, so it can't work with hashed secrets: secrets encrypted at rest for clients that use it, chosen per client | Client authentication | Phase 2 |
| A23 | **Password grant** (resource owner password credentials), off unless a client turns it on, going through the same sign-in checks and hooks | Legacy clients | Phase 2 |
| A24 | **`validate_redirect_uri` with the client and context**, so wildcards can be allowed for development realms only | Development realms | Phase 2 |
| A25 | **Token claim control.** Client credentials tokens whose `sub` is a service-account user (today: the `client_id`); `azp` in access tokens (protected, so the app can't add it); claims for one token type only (`typ: "ID"` in ID tokens; `claims` feeds ID tokens and user info alike) | Compatible claim shape | Phase 2 |
| A26 | **Done in authmk 1.3.0: server-side user creation** (`Authmk.Import.user/2`, also with a given id and password hash), for the CLI and admin API; not used yet | Users in realms before the admin console | Phase 2, 5 |
| A27 | **Client registration management (RFC 7592)**: registration access tokens and the client configuration endpoint | Dynamic registration | Phase 2 |
| A28 | **Done: server-rendered credential setup.** Turning on 2FA (`/two-factor/enable` returns the TOTP URI and backup codes in its body) and viewing new backup codes from a server-rendered page: a form post with `authmk_redirect` drops the body. Also: app data carried through a sign-in challenge (our realm session's "remember me" and the previous session's realm sessions are lost when a second factor finishes the sign-in on a later request), and a per-tenant `issuer` and trusted-device lifetime. (Done in authmk 1.2.3: `Authmk.run/4`, `Authmk.Context.put_sign_in_data/3` and `sign_in_data/1`, `issuer` and `trust_device_days` as functions. Used here: sign-in data and the issuer in `Realms.Policy`, `Authmk.run/4` on the realm's 2FA page (`AccountController`). A per-realm trusted-device lifetime waits for a realm OTP policy. Passkey registration needs JavaScript anyway and uses authmk's JSON API) | 2FA setup in the account console and as required actions | Phase 3, 6 |

Each item gets its own issue in authmk when its phase starts. Items that turn out to be product-specific move to this application instead.

---

## 4. Phased Roadmap

Each phase has a "Definition of Done". A phase is not finished until its tests pass on all three database adapters.

### Phase 0 — Foundations

- [x] License: AGPL-3.0 `LICENSE` file and `licenses: ["AGPL-3.0"]` in `mix.exs`; SPDX headers on files that travel on their own (scripts, units, Containerfiles, packaging, CI), as AGENTS.md describes
- [x] Toolchain through mise (`mise.toml`: erlang, elixir, bun); every command runs as `mise exec -- ...`
- [x] JavaScript packages from npm through Bun: `assets/package.json` and `bun.lock` for `phoenix`, `phoenix_html`, `phoenix_live_view`, `topbar`, `daisyui`, `lucide-static`, `@fontsource-variable/inter`, `esbuild`, `@tailwindcss/cli`, and `typescript`; front-end code in strict TypeScript, type-checked in `mix lint`; `bunfig.toml` with `minimumReleaseAge = 259200` (3 days); drop the `:heroicons` and `:daisyui` GitHub deps, the vendored copies, and the `:esbuild`/`:tailwind` binary downloaders; npm `phoenix*` versions pinned to the `mix.lock` versions
- [x] Add `authmk` as a dependency (always the Hex release)
- [x] mudrock.dev theme: daisyUI 5 from npm with the `mudrock` and `mudrock-dark` themes, `themes: false`, an `include:` list of used components, the `dark` variant, Inter Variable, and focus styles, as in mudrock.dev's `layout.css`
- [x] Lucide icons: a Tailwind plugin over `lucide-static` providing `lucide-*` classes; `<.icon>` switched from Heroicons to Lucide; generator templates updated
- [x] Base component set in `core_components.ex` following mudrock.dev's `DESIGN_GUIDE.md` (buttons, forms, tables, alerts, app shell): button variants, inline `alert`, and the `Layouts.auth` (sign-in card) and `Layouts.console` (sidebar drawer, top bar, account menu, compact density) shells
- [x] TOML configuration (`toml` dep): config path from an environment variable or `/etc/<name>/<name>.toml`; a typed schema with defaults; every error reported with its key path; duration (`"30s"`, `"5m"`, `"1d"`) and size types; secrets inline, as `*_file` paths, or from environment variables; an example file with every key
- [x] `config/runtime.exs` reduced to bootstrapping; endpoint, repo, authmk, and mailer (`[email]`) options come from TOML
- [x] Database: one repo module per adapter (`SQLite` always, `Postgres` and `MySQL` when their drivers are compiled in), a dispatcher that picks one from `[database] adapter`, dynamic repos so tests can run one database each (A1)
- [ ] Self-migration: compiled migration modules in `lib/`, registered in a versioned list, run by `Ecto.Migrator` before the endpoint starts, and startup fails with a clear error if migration fails (done); authmk's tables migrated the same way (done: the first migration is compiled into `lib/`; later authmk schema changes need A2)
- [x] SQLite setup: WAL mode, `0600` file permissions, directory creation
- [x] Supervision order: config → logging → repo and migrations → authmk → master realm → endpoint
- [x] CLI (`<name>ctl`, running through `bin/<name> eval` so it works with the server stopped; `<name> ctl` in the single binary): `config check`, `config show` (secrets redacted), `migrate`, `health`, `version`
- [x] Listener settings: HTTP and HTTPS (`[http]`, `[https]`), TLS certificates reloaded without a restart, proxy headers (`X-Forwarded-*` from `[proxy] trusted` only, removed otherwise), the public URL (`[server] public_url`: HTTPS redirect, HSTS, `Secure` cookies); a separate admin URL comes with the admin console (Phase 5)
- [x] Health (`/health/live`, `/health/ready`: database and endpoint) and Prometheus metrics (`/metrics`) on a separate management listener (`[management]`)
- [x] Logging: text or JSON (`[log] format`), request IDs, request parameters filtered by an allow-list, no query logs, secrets redacted by `inspect`
- [x] Telemetry events defined from day one (login, token, admin, TLS reload, database), with metadata filtered to an allow-list (`AuthmkOAuthProvider.Telemetry`), and their Prometheus metrics
- [x] Checks: `mix lint` (format, warnings as errors, `credo --strict`, compile-time xref cycles, dialyzer); 85% coverage threshold (`mix.exs`), checked by CI's `mix test --cover` on SQLite; a working `.githooks/pre-commit` set up by `mix setup`
- [x] Test harness: one migrated database per test, on SQLite by default or on PostgreSQL or MySQL with `TEST_DATABASE` (a database per test), `compose.yml` with PostgreSQL and MySQL for local runs
- [x] CI (`.github/workflows/ci.yml`): lint, `mix hex.audit`, tests on SQLite, PostgreSQL, and MySQL, `bun install --frozen-lockfile`, a release smoke test with `config check` on the example file; on tags, the single binaries and packages for x86_64 and aarch64, smoke-tested under systemd, published as a GitHub release
- [x] Release: `mix release`, single binary with `burrito_ng` (`mix build.release.x86`, `build.release.aarch64`), `Containerfile`, `.deb`/`.rpm` with nfpm (of the release and of the binary), systemd unit, sysusers and tmpfiles files
- [x] Security model document (`docs/security.md`): threat model, secret handling, key storage, privileges; `SECURITY.md` with the disclosure process

**Done when:** the release binary starts against an empty SQLite, PostgreSQL, or MySQL database, migrates it, serves a page, and `config check` rejects a broken file with useful errors.

### Phase 1 — Realms, Users, Sessions

- [x] Realm model: an authmk organization plus a realm settings table (name, display name, enabled flag, frontend URL override); created, renamed, disabled, and deleted at runtime (A4). The realm's id is its organization's id, and authmk's tenant (`AuthmkOAuthProvider.Realms`)
- [x] A `master` realm created at first start; the first admin created by `<name>ctl admin create EMAIL` (an authmk admin and owner of the master realm). Bootstrap settings in TOML are not done
- [ ] Realm resolution by path (`/realms/{realm}/...`), optionally by host, into authmk's `tenant` option (by path done: `Plugs.Realm`, authmk at `/realms/{realm}/auth/*`; by host comes with Phase 2's compatible paths, which it would route)
- [x] Users in realms: one server-wide user pool (username and email unique server-wide), realm membership through organization members, enabled flag per membership (an extra `members` field), email verified, created timestamp (`Realms.Members`). Attributes come with the declarative user profile
- [x] Declarative user profile: attribute definitions, validators, required/read-only per context (registration, account, admin) (`Realms.Profile`: typed attributes (text, email, URL, integer, date), single or multivalued, length, range, pattern, and allowed-value validators; per-context hidden, read-only, optional, or required. Values belong to the realm, not the server-wide user, and go when the user leaves it. The forms that use it come with Phases 3, 5, and 6; mapping attributes to claims with Phase 4)
- [ ] Password credential with Argon2id; realm password policy (length, character classes, history, not username/email, breached-password check via HaveIBeenPwned k-anonymity, expiry) (done except expiry, which needs required actions, A10: `Realms.Passwords`)
- [x] Sessions: authmk's server-wide sessions; per-realm idle and max lifetime enforced when a realm's client is used (a sign-in older than the realm allows is asked again), "remember me" lifetimes, session listing and revocation (`Realms.Sessions`: a realm session per sign-in through a realm, carried over to the browser's next authmk session)
- [x] Per-realm email settings: sender address and name, reply-to, and the realm's own SMTP server when the operator allows it (`[email] realm_servers`), its password encrypted at rest (`Realms.EmailSettings`, `AuthmkOAuthProvider.Emails`). Password reset links go only to a realm's enabled members. Email templates come with Phase 3's branding and localisation
- [x] Brute-force protection: per-user and per-IP lockout, temporary and permanent, admin unlock (`Realms.Lockouts` per user and realm; per address, authmk's server-wide rate limits)
- [x] Realm settings stored in typed tables (no key/value tables): `realms`, `realm_password_policies`, `realm_brute_force_policies`

**Done when:** two realms exist side by side, a user signs in only to realms they are a member of, and lockouts and password policies do not leak between realms. (Met by `test/authmk_oauth_provider_web/realm_sign_in_test.exs` on all three adapters; the phase still has the open items above.)

### Phase 2 — OIDC Core

- [ ] Compatible paths under `/realms/{realm}/protocol/openid-connect/`: `auth`, `token`, `userinfo`, `logout`, `certs`, `token/introspect`, `revoke`, `auth/device`; discovery at `/realms/{realm}/.well-known/openid-configuration` and `oauth-authorization-server` (A5) (done except `auth/device`, which needs the device plugin with tenants (A4), and `POST` to `logout` (A9): `Plugs.OpenIDConnect`, `Resolver.endpoint_url/2`; also `ext/par/request`, `clients-registrations/openid-connect`, and discovery at RFC 8414's `/.well-known/{document}/realms/{realm}`)
- [ ] Clients: confidential, public, and bearer-only; client ID and secret (stored hashed, rotation with a grace period); redirect URIs (exact match, optional wildcard for development realms), post-logout redirect URIs, web origins (CORS) (done except the grace period (A21) and wildcards (A24): `AuthmkOAuthProvider.Clients`, `realm_client_settings`, `<name>ctl client create|list|rotate-secret|delete`; web origins go in the `allowed-origins` claim, and authmk's token, user info, and revocation endpoints answer CORS from any origin)
- [ ] Client authentication: `client_secret_basic`, `client_secret_post`, `client_secret_jwt`, `private_key_jwt` (JWKS or JWKS URL), `none` (done except `client_secret_jwt` (A22); each client uses the one method it registered (A21))
- [ ] Grants: authorization code with PKCE (S256 required for public clients), refresh token (rotation, reuse detection), client credentials with service-account users; the password grant only when a client explicitly allows it (done except the password grant (A23) and service-account users as `sub` (A25): client credentials needs `service_accounts`, and its tokens carry `preferred_username` `service-account-{client_id}`; `Realms.Policy` refuses grants a client's settings don't allow)
- [ ] ID tokens, access tokens as JWTs (A7), refresh tokens; compatible claim shape (`typ`, `azp`, `sid`, `preferred_username`, `email_verified`, `realm_access`, `resource_access`, `scope`) (done except `azp` in access tokens and `typ` in ID tokens (A25), and `realm_access`/`resource_access`, which come with roles in Phase 4: `AuthmkOAuthProvider.Claims`)
- [ ] Standard scopes: `openid`, `profile`, `email`, `address`, `phone`, `offline_access`, `roles`, `web-origins`, `acr`, `basic` (all accepted and advertised; `profile`, `email`, `address`, `phone` claims come from the user and the realm's profile attributes, `web-origins` gives `allowed-origins`; `roles` needs Phase 4, `acr` needs A9, and granting the defaults without being asked needs A14)
- [ ] Per-realm keys: RS256, ES256, and EdDSA, generated at realm creation, private keys encrypted at rest, rotation with an active, passive, and disabled state (A6) (done except rotation and key states (A6))
- [x] Per-client token lifetimes and settings (A8): access, ID, refresh token and code lifetimes, signing algorithm, required PAR, per client over the realm's (`Realms.OAuthSettings`; access tokens default to 5 minutes)
- [ ] Userinfo (JSON and signed JWT), introspection, revocation (done except signed user info (A9))
- [x] Consent screen, stored consents, consent revocation (`LoginController`, `AuthmkOAuthProvider.Consents`; with the sign-in, continue, and sign-out confirmation pages, which work without JavaScript)
- [ ] `prompt` (`none`, `login`, `consent`, `select_account`, `create`), `max_age`, `login_hint`, `id_token_hint`, `ui_locales`, `response_mode` (`query`, `fragment`, `form_post`), `iss` in responses (A9) (authmk does `prompt` `none`, `login`, `consent`, `max_age`, and `iss`; the rest needs A9)
- [ ] Logout: RP-initiated, back-channel, front-channel; session end revokes the session's tokens (done except front-channel (A9): sign-out without an ID token hint is confirmed on the realm's page)
- [ ] Dynamic client registration (RFC 7591/7592) behind per-realm policies (off by default) (RFC 7591 done: `client_registration` `off`, `authenticated`, or `open` per realm; RFC 7592 needs A27)

**Standards:** RFC 6749, RFC 6750, RFC 7636, RFC 7009, RFC 7662, RFC 8414, RFC 9207, RFC 9068, RFC 7591, RFC 7592, OpenID Connect Core 1.0, Discovery 1.0, RP-Initiated Logout, Back-Channel Logout, Front-Channel Logout, Form Post Response Mode

**Done when:** Grafana, oauth2-proxy, and a single-page app with `oidc-client-ts` sign in against it with their standard OIDC settings, and the OpenID conformance suite's Basic, Config, and Form Post OP profiles pass. (Not checked yet: the interop and conformance runs need a deployed instance; Form Post needs A9.)

### Phase 3 — Login Experience

- [x] Login, registration, forgot password, reset password, verify email, and logout confirmation pages; no JavaScript needed except for WebAuthn (`LoginController`; registration and password reset per realm in `Realms.LoginSettings`, registration off by default; new users must verify their email before signing in when the realm asks for it; registration checks the password policy and the realm's profile attributes)
- [ ] Required actions: update password, verify email, configure OTP, update profile, accept terms, configure WebAuthn; set by admins or by policy (A10)
- [ ] MFA: TOTP and HOTP with realm OTP policy, WebAuthn as a second factor, recovery codes (signing in with TOTP or a backup code done: authmk's `TwoFactor`, the realm's second-step page (`/realms/{realm}/login/two-factor`, no JavaScript), "don't ask again on this browser" for 30 days, the realm's checks before any second factor (`Realms.SignInGate`) and on every new session; authenticator apps show the realm's name; "remember me" and the browser's other realm sessions carry over the second step; members turn 2FA on and off and get new backup codes on `/realms/{realm}/account/two-factor` (no JavaScript, QR code drawn on the server), linked from the signed-in page. A realm OTP policy (2FA required) needs that and required actions (A10); HOTP and WebAuthn as a second factor are not in authmk)
- [ ] Passwordless: passkeys, email magic link, email OTP (magic link and email code done, per realm and off by default (`Realms.LoginSettings` `magic_link`, `email_code`): authmk's `MagicLink` and `EmailOTP` with sign-up off, only for the realm's enabled members, links built under the realm's `/realms/{realm}/auth`, the realm's emails and languages, 2FA after either; `/login/email-link` and `/login/email-code` without JavaScript. EmailOTP's other endpoints (reset, verify, change email) are turned off. Passkeys done, per realm and off by default (`passkeys`): sign in with one from the sign-in page, add, rename, and remove them on `/realms/{realm}/account/passkeys`; adding and signing in need JavaScript (`assets/js/passkeys.ts`), renaming and removing don't. A passkey that verified the user counts as two factors)
- [ ] Conditional MFA: per client, per role, per group, or when `acr_values` asks for it; `acr`/`amr` claims and step-up (A9, A10)
- [ ] Remembered devices / trusted browsers for MFA
- [ ] CAPTCHA and proof-of-work on registration and login (authmk `Captcha` / `Security`) (waits for authmk to take their tokens from form fields and per tenant: `docs/features-wanted-in-authmk.md`)
- [x] Localisation: realm-supported locales, default locale, `ui_locales` and `Accept-Language`, locale picker, translations of pages and emails (A11) (done in English and Turkish, for the pages: `Realms.LocalizationSettings`, `AuthmkOAuthProvider.Locales`, `Plugs.Locale`, catalogues in `priv/gettext`; the picker's choice is kept in a `locale` cookie; and for emails, whose language comes from the page they were asked for on (a hidden `locale` field), the cookie, or `Accept-Language`; authmk's error messages in JSON responses stay English (A11))
- [ ] Branding per realm: logo, colours (a daisyUI theme derived from the `mudrock` themes), favicon; template overrides for the login pages and emails (A12) (logo and primary colours done: `Realms.Branding`, an `https` logo URL and a light and a dark primary colour, each checked for 4.5:1 contrast against its theme, applied as CSS custom properties on the sign-in pages. No custom CSS: a realm's admins could use it to read what users type into the pages (attribute selectors on input values), so it is left out on purpose. Favicon and template overrides not done)
- [ ] Email templates: verification, reset, executed actions, login alerts (verification, reset, email change, account deletion, sign-in links and codes, and login alerts done; login alerts per realm (`login_alerts`), for sign-ins from a browser the user hasn't used (`AuthmkOAuthProvider.LoginAlerts`): `AuthmkOAuthProviderWeb.EmailTemplates`, localised and with the realm's logo and colour; executed actions need A10, login alerts are not done)
- [ ] Accessibility: keyboard navigation, screen reader labels, contrast (WCAG 2.2 AA)

**Standards:** RFC 6238, RFC 4226, WebAuthn Level 3, RFC 8176, RFC 9470

**Done when:** a new user registers, verifies their email, sets up a passkey and TOTP, is stepped up by an `acr_values` request, and every page renders in English and Turkish.

### Phase 4 — Roles, Groups, Client Scopes, Mappers

- [x] Realm roles and client roles, composite roles, default roles for new users (A13). Done here meanwhile (`AuthmkOAuthProvider.Roles`, tables `roles`, `role_composites`, `user_roles`): a member's roles go in access tokens as `realm_access` and `resource_access` with the `roles` scope (`Claims`)
- [ ] Groups: hierarchy, attributes, role mappings inherited by members, default groups (done except attributes: `AuthmkOAuthProvider.Groups`, tables `groups`, `group_members`, `group_roles`; members hold the roles of their groups and the groups above; new members join default groups)
- [ ] Client scopes as records: default and optional per client, consent text, include in token scope (A14). Meanwhile: the scopes are fixed (`AuthmkOAuthProvider.Scopes`), each client may be limited to some of them (admin console), and mappers can be tied to a scope
- [ ] Protocol mappers: user attribute, user property, hardcoded claim, hardcoded role, role name mapper, realm and client role mappers, group membership, audience, audience resolve, full name, address, pairwise subject, allowed web origins, session note (user attribute and property, hardcoded claim, group membership, and audience done: `AuthmkOAuthProvider.Mappers`, table `claim_mappers`, per realm or per client, in the admin console)
- [ ] Mappers chosen per token type (ID token, access token, userinfo, introspection) (done for access tokens, and for ID tokens and user info together: authmk has one hook for both (A25))
- [ ] "Full scope allowed" and scope mappings for role filtering per client
- [ ] Token preview ("evaluate") for a user and client

**Done when:** a token issued to a client contains exactly the roles, groups, and claims its scopes and mappers allow, verified against the same configuration in the reference implementation.

### Phase 5 — Admin Console and Admin API

- [ ] Admin REST API under `/admin/realms/...` for every object above, authenticated by access tokens from the `master` realm or a realm's own admins; OpenAPI document
- [ ] Admin console (Phoenix LiveView): realms, realm settings, users (credentials, sessions, role and group mappings, required actions, impersonation), clients (credentials, scopes, mappers, roles, service accounts, sessions), client scopes, roles, groups, sessions, keys, events, email settings, branding, localisation (started: `/admin`, for owners and admins of the master realm signed in through it (`Admins`, `AdminAuth`): realms (create, settings, sessions and sign-in options, password and brute-force policies, email sender and SMTP, branding, default language, delete), users (search, add with or without a password, enable/disable, sign out, remove, roles, groups, sessions), groups, realm roles with composites, clients (create, settings, roles, new secret, delete), realm sessions, and the realm's audit log (`/events`: console changes as `admin.*`, with authmk's own events). Still to do: required actions, impersonation, scopes, mappers, service accounts, keys)
- [ ] Fine-grained admin permissions: realm admin, user manager, client manager, viewer roles; per-realm admins who cannot see other realms
- [ ] Admin events: every change recorded with who, what, when, and the representation diff
- [ ] Impersonation with an audit trail
- [ ] `<name>ctl` for realms, users, clients, and keys, through the admin API or directly when the server is stopped

**Done when:** an operator sets up a realm, client, roles, groups, and MFA policy entirely from the console, and the same setup can be scripted through `<name>ctl`.

### Phase 6 — Account Console

- [x] Personal info (driven by the user profile), email change with verification (done: `/realms/{realm}/account` changes the name, the realm's profile attributes the account console may change, and the email address: authmk's change-email flow, approved from a verified current address, then confirmed from the new one)
- [x] Signing in: password, passkeys, TOTP, recovery codes; add and remove credentials (account page: change password with sign-out elsewhere; two-factor and passkey pages)
- [ ] Device activity: sessions with device, IP, and location; sign out of one or all (started: the realm's sessions with sign-in time, browser, and IP address, sign out of one, or of all others with a password change; location still to do)
- [x] Applications: granted consents and offline access, revoke (account page: apps with their scopes; removing access also ends their tokens, offline ones included)
- [ ] Linked accounts: brokered identities, link and unlink (after Phase 7)
- [x] Delete account (when the realm allows it). Users are server-wide, so a member leaves the realm (`AccountController.leave/2`: membership, profile values, roles, groups, sessions, and app access there); deleting the user is for admins

**Done when:** a user manages their profile, credentials, sessions, and consents without an admin.

### Phase 7 — Identity Brokering

- [ ] External OIDC and OAuth 2.0 IdPs per realm, managed in the console (A15)
- [ ] Social providers from authmk's built-in list (Google, GitHub, Microsoft, Apple, GitLab, ...)
- [ ] SAML 2.0 IdPs as upstream (authmk `SSO` SAML SP)
- [ ] First broker login flow: create user, review profile, link to existing account after verification, never auto-link on unverified email
- [ ] IdP mappers: attribute importer, hardcoded role or group, username template, claim to role
- [ ] Sync mode (import once, force on every login), store upstream tokens (encrypted), token passthrough to clients
- [ ] IdP hint parameter and IdP redirector; hide IdPs from the login page
- [ ] Upstream logout propagation

**Done when:** users sign in through Google, an upstream OIDC provider, and a SAML IdP, get linked or created according to policy, and get the mapped roles.

### Phase 8 — Advanced OAuth and High-Security Profiles

- [ ] Device authorization grant with a verification page (authmk `DeviceAuthorization`)
- [ ] Token exchange (RFC 8693): internal-to-internal, impersonation and delegation (`act` claim), audience change, exchange of brokered tokens (A16)
- [ ] PAR, required per client or per realm
- [ ] DPoP-bound and mTLS-bound (RFC 8705) tokens
- [ ] JAR request objects and `request_uri`; JARM
- [ ] CIBA with poll and ping modes, an authentication device channel behaviour
- [ ] Rich Authorization Requests (RFC 9396)
- [ ] ID token encryption, encrypted userinfo
- [ ] Offline sessions and offline tokens (A17)
- [ ] Client policies and profiles: conditions (client type, scope, role, update source) and executors (require PKCE, PAR, DPoP, signed request objects, allowed algorithms, secret rotation)
- [ ] FAPI 2.0 Security Profile and Message Signing as built-in client profiles
- [ ] Protected resource metadata (RFC 9728) for APIs registered as resources

**Standards:** RFC 8628, RFC 8693, RFC 9126, RFC 9449, RFC 8705, RFC 9101, JARM, OpenID CIBA Core, RFC 9396, RFC 7516, FAPI 2.0 Security Profile, FAPI 2.0 Message Signing, RFC 9728

**Done when:** the conformance suite's FAPI 2.0 and CIBA OP profiles pass.

### Phase 9 — Import, Export, and Migration

- [ ] Realm export and import in our own JSON format (`<name>ctl realm export|import`), with or without users and secrets
- [ ] Realm JSON import from existing identity providers: realm settings, clients, client scopes, mappers, roles, groups, users with credentials (imported PBKDF2 hashes kept and upgraded to Argon2id at next login), IdPs; a report of everything that could not be mapped, including users whose username or email already belongs to someone in another realm (users are server-wide)
- [ ] Partial import with overwrite, skip, or fail policies
- [ ] Declarative realms in TOML or JSON files, applied at startup (GitOps)

**Done when:** an existing realm export with users imports without manual edits, and those users sign in with their old passwords.

### Phase 10 — Events, Audit, Observability

- [ ] Login events (success, error, type, client, IP, details) with per-realm enabled types and retention
- [ ] Admin events with representations
- [ ] Event webhooks with signing, retries, and dead-letter (A18); syslog and JSON log output
- [ ] Prometheus metrics: logins, token issuance, errors, latency per realm and client
- [ ] OpenTelemetry traces (authmk OpenTelemetry integration)
- [ ] Login alerts to users: new device, new location

**Done when:** every login and admin action can be traced from the console, a webhook receiver, and the metrics.

### Phase 11 — User Federation (2.0)

- [ ] LDAP and Active Directory providers per realm: connection pooling, StartTLS/LDAPS, bind authentication (A19)
- [ ] Edit modes: read-only, writable, unsynced; import or no-import
- [ ] Full and changed-users sync on a schedule; periodic sync without cron jobs in CI
- [ ] Mappers: attribute, full name, group, role, hardcoded role, certificate
- [ ] Password change and policy checks through LDAP; AD password expiry
- [ ] Kerberos / SPNEGO desktop SSO (evaluate)
- [ ] User storage behaviour so other directories can be plugged in

**Standards:** RFC 4511, RFC 4513, RFC 4120 (Kerberos, if adopted)

**Done when:** users in OpenLDAP and Active Directory sign in, sync, and change their passwords, with groups mapped to roles.

### Phase 12 — Organizations and SCIM (2.0)

- [ ] Organizations inside a realm (authmk `Organization`): members, invitations, domains, organization-specific IdPs, `organization` claim
- [ ] Organization admins with their own limited console
- [ ] SCIM 2.0 server per realm for user and group provisioning (authmk `SCIM`)

**Standards:** RFC 7643, RFC 7644

**Done when:** a customer organization provisions its users through SCIM and signs in through its own IdP, isolated from other organizations.

### Phase 13 — SAML IdP (2.0)

- [ ] SAML 2.0 IdP per realm: metadata, Redirect and POST bindings, SP-initiated and IdP-initiated SSO, signed and encrypted assertions, SLO (A20)
- [ ] SAML clients with attribute and role mappers sharing the protocol mapper model
- [ ] Artifact binding (evaluate)

**Standards:** SAML 2.0 Core, Bindings, Profiles, Metadata

**Done when:** Nextcloud, GitLab, and a SAML test SP sign in through it.

### Phase 14 — Clustering and Scale (2.0)

- [ ] Several nodes on one PostgreSQL or MySQL database; Erlang distribution with DNS or static discovery
- [ ] Cluster-wide invalidation of cached realm, client, and key data
- [ ] Sessions and short-lived codes in the database or Redis secondary storage, so any node can serve any request
- [ ] Rolling upgrades: migrations that stay compatible with the previous release
- [ ] Load and soak tests; published sizing guidance

**Done when:** a three-node cluster keeps serving logins and token refreshes while nodes restart one at a time.

---

## 5. Standards Compliance Matrix

Level: **MUST** = required for the release it is listed under; **SHOULD** = planned for that release; **MAY** = evaluated.

### OAuth 2.x

| Standard | Title | Level | Phase |
|---|---|---|---|
| RFC 6749 | OAuth 2.0 Authorization Framework | MUST 0.1 | 2 |
| draft-ietf-oauth-v2-1 | OAuth 2.1 | MUST 0.1 | 2 |
| RFC 9700 | OAuth 2.0 Security Best Current Practice | MUST 0.1 | 2 |
| RFC 6750 | Bearer Token Usage | MUST 0.1 | 2 |
| RFC 7636 | PKCE | MUST 0.1 | 2 |
| RFC 7009 | Token Revocation | MUST 0.1 | 2 |
| RFC 7662 | Token Introspection | MUST 0.1 | 2 |
| RFC 8414 | Authorization Server Metadata | MUST 0.1 | 2 |
| RFC 9207 | Authorization Server Issuer Identification | MUST 0.1 | 2 |
| RFC 9068 | JWT Profile for Access Tokens | MUST 0.1 | 2 |
| RFC 7591 / 7592 | Dynamic Client Registration / Management | SHOULD 0.5 | 2 |
| RFC 7523 | JWT Bearer Grant and Client Authentication | MUST 0.5 | 2 |
| RFC 8628 | Device Authorization Grant | MUST 1.0 | 8 |
| RFC 8693 | Token Exchange | MUST 1.0 | 8 |
| RFC 9126 | Pushed Authorization Requests | MUST 1.0 | 8 |
| RFC 9449 | DPoP | MUST 1.0 | 8 |
| RFC 8705 | Mutual-TLS Client Authentication and Bound Tokens | SHOULD 1.0 | 8 |
| RFC 9101 | JWT-Secured Authorization Request | MUST 1.0 | 8 |
| RFC 8707 | Resource Indicators | SHOULD 1.0 | 8 |
| RFC 9396 | Rich Authorization Requests | SHOULD 1.0 | 8 |
| RFC 9728 | Protected Resource Metadata | SHOULD 1.0 | 8 |
| RFC 9470 | Step-up Authentication Challenge | SHOULD 1.0 | 3 |

### OpenID

| Standard | Title | Level | Phase |
|---|---|---|---|
| OIDC Core 1.0 | OpenID Connect Core | MUST 0.1 | 2 |
| OIDC Discovery 1.0 | Discovery | MUST 0.1 | 2 |
| OIDC Dynamic Registration 1.0 | Dynamic Client Registration | SHOULD 0.5 | 2 |
| OIDC RP-Initiated Logout 1.0 | RP-Initiated Logout | MUST 0.1 | 2 |
| OIDC Back-Channel Logout 1.0 | Back-Channel Logout | MUST 0.5 | 2 |
| OIDC Front-Channel Logout 1.0 | Front-Channel Logout | SHOULD 0.5 | 2 |
| OAuth 2.0 Form Post Response Mode | Form Post | MUST 0.5 | 2 |
| OAuth 2.0 Multiple Response Types | Response types | MUST 0.5 | 2 |
| JARM | JWT Secured Authorization Response Mode | SHOULD 1.0 | 8 |
| OpenID CIBA Core 1.0 | Client-Initiated Backchannel Authentication | SHOULD 1.0 | 8 |
| FAPI 2.0 Security Profile | Financial-grade API 2.0 | MUST 1.0 | 8 |
| FAPI 2.0 Message Signing | Financial-grade API 2.0 | SHOULD 1.0 | 8 |
| OpenID Certification | OP Basic, Config, Form Post, Dynamic, FAPI 2.0 | MUST 1.0 | 2, 8 |

### JOSE and credentials

| Standard | Title | Level | Phase |
|---|---|---|---|
| RFC 7515 / 7516 / 7517 / 7518 / 7519 | JWS, JWE, JWK, JWA, JWT | MUST 0.1 | 2 |
| RFC 8037 | EdDSA in JOSE | MUST 0.1 | 2 |
| RFC 7638 | JWK Thumbprint | MUST 1.0 | 8 |
| RFC 6238 / RFC 4226 | TOTP / HOTP | MUST 0.5 | 3 |
| WebAuthn Level 3 | Web Authentication | MUST 0.5 | 3 |
| RFC 8176 | Authentication Method Reference Values | SHOULD 0.5 | 3 |
| NIST SP 800-63B | Digital Identity Guidelines: Authentication | SHOULD 0.5 | 1, 3 |

### Provisioning, federation, SAML

| Standard | Title | Level | Phase |
|---|---|---|---|
| RFC 7643 / 7644 | SCIM 2.0 | MUST 2.0 | 12 |
| RFC 4511 / 4513 | LDAP | MUST 2.0 | 11 |
| SAML 2.0 | Core, Bindings, Profiles, Metadata | MUST 2.0 | 7 (as SP), 13 (as IdP) |
| OpenID Shared Signals Framework / CAEP | Security events | MAY 2.0 | — |

---

## 6. Security Requirements (cross-cutting)

- Tokens, authorization codes, client secrets, and recovery codes are stored hashed; signing keys, upstream IdP tokens, LDAP bind passwords, and SMTP passwords are encrypted at rest with a key from the config file or environment.
- Redirect URIs match exactly; wildcards only in realms marked as development.
- PKCE S256 required for public clients and on by default for all; implicit flow and password grant off by default.
- Refresh tokens rotate; reuse revokes the whole family.
- Brute-force protection and rate limits on every credential endpoint; uniform responses and timing so usernames cannot be enumerated.
- Outbound HTTP (JWKS URLs, `request_uri`, sector identifiers, logos, back-channel logout, webhooks) goes through Req, never follows redirects, and blocks private and loopback addresses unless an admin allows them (SSRF).
- CSRF protection on every form; `frame-ancestors`, CSP, HSTS, `Referrer-Policy`, and cookie flags (`Secure`, `HttpOnly`, `SameSite`) set by default.
- No secrets, tokens, passwords, or personal data in logs or telemetry; the repo logs no queries in production.
- Admin console and admin API can be bound to a separate listener or hostname.
- Never create atoms from untrusted input; every parser (JWT, TOML, SAML XML, LDAP) has size and depth limits and is fuzzed.
- Dependencies: npm packages at least 3 days old (`minimumReleaseAge`), lockfiles committed, `mix deps.audit`/`mix hex.audit` in CI.
- A `SECURITY.md` with a disclosure process before 0.1.

---

## 7. Quality & Testing Strategy

- **Emulation tests** through the public HTTP endpoints, as a relying party would see them; one migrated SQLite database per test.
- **Adapter matrix:** every test also runs on PostgreSQL and MySQL in CI (services in `compose.yml` locally).
- **OpenID conformance suite** in CI against a fresh instance, for every certified profile.
- **Interop tests** with real relying parties: oauth2-proxy, Grafana, `oidc-client-ts`, Spring Security, Go `coreos/go-oidc`, Python `authlib`.
- **Parity tests:** the same realm configuration in the reference implementation and here must produce equivalent discovery documents and token claims.
- **Property-based and fuzz tests** (StreamData) for the TOML loader, JWT/JWS/JWE parsing, request objects, SAML, and LDAP filters.
- **LiveView tests** for the consoles, keyed on element IDs; accessibility checks on the login pages.
- **Migration tests:** migrate an empty database and the previous release's database on all three adapters.
- **Coverage** stays at or above 85%.

---

## 8. Milestones Summary

| Milestone | Phases | Outcome |
|---|---|---|
| **0.1 — "It issues tokens"** | 0, 1, 2 | One binary, TOML config, any of three databases, realms, OIDC code flow with PKCE, client credentials, compatible URLs |
| **0.5 — "Internal SSO"** | 3, 4, 5 | MFA and passkeys, required actions, roles, groups, mappers, admin console and API |
| **0.8 — "Self-service"** | 6, 7, 9 | Account console, identity brokering, realm import |
| **1.0 — "Production ready"** | 8, 10 | Advanced OAuth, FAPI 2.0, events and webhooks, OpenID certification |
| **2.0 — "Enterprise"** | 11, 12, 13, 14 | LDAP/AD, organizations and SCIM, SAML IdP, clustering |

---

## 9. Open Decisions

- **Product name.** The binary, CLI, config file, and environment variable prefix (`<name>` above) need a final name.
- ~~**Realms in authmk (A4).**~~ Decided: realms are authmk organizations with one shared user pool, and authmk's `tenant` option scopes OAuth clients, tokens, and keys per realm.
- ~~**ID type.**~~ Decided: UUIDv7 (`primary_key: :uuid_v7` for authmk's tables, `Ecto.UUID` v7 for ours), for index locality on all three adapters.
- ~~**Hex or path dependency on authmk.**~~ Decided: always the Hex release.
