## master

 - features:
   - engine `--build` ( `./node_modules/.bin/lsc backend/engine/index --build [-c <config>]` ): build the
     frontend once and exit, with the same config and builder setup as the server, regardless of
     `config.build.enabled`. exits nonzero if any file failed to build. for deploys that build locally
     instead of committing `static` ( see `context/servebase/tasks/todo/20261216-static-release-deploy.md` );
     `.gitignore` ignores `**/.release/` for the release directories that deploy will use.
   - `tool/base/deploy`: deploy a frontend built locally instead of committed - checks HEAD is
     pushed and `static` untracked, `npm ci` + `fedep`, `--build`, rsync into
     `<feroot>/.release/<id>/` on the server, pull, then switch the `static` / `.view` /
     `manifest.json` symlinks to it. `--list`, `--rollback`, `--dry-run`, `--restart`, `--init` for
     the first deploy. config in `deploy` ( `config/private/<config>.ls` or `config/dev/<config>.ls` ).
     refuses projects that still commit `static`, which keep deploying with `git pull`. see
     `doc/base/infrastructure.md` -> Deploying Build Artifacts.
   - `npm run restart` ( `tool/base/restart` ): SIGTERM to the server alone ( a gentle stop, as `npm stop` ),
     then waits for a new pid to answer `ping`. the same command under a screen loop and under systemd
     ( `./start --noloop`, `Restart=always` ); fails if nothing starts it again. `tool/base/deploy --restart`
     uses it unless `deploy.restart` is set. infrastructure.md -> Restarting has the start / stop / restart
     / status / log commands for both.
   - config loading ( the config, `config/private/<config>.local`, `config/dev/<config>` ) moved from
     the engine into `backend/engine/config-loader.ls`, shared with tools.
   - `tool/base/cloudflare/update-realip` + cron: host-wide nginx realip config generated from Cloudflare's
     current ranges, refreshed weekly, kept unchanged on any failure. see `doc/base/cloudflare-realip.md`.
   - `@servebase/auth` account security ( see `module/base/auth/README.md` -> config ):
     - `policy.login.logging` now logs structured security events ( login, login-fail, logout,
       signup, password change / reset, activate, user-delete ) with ip and user key, and the error
       handler logs access denials ( 401 / 403 / 1000 / 1012 / 1021 / 1024 / 1049 / 1051 / 1054 ).
     - `policy.login.fail-reason: false` returns lderror `1053` for both unknown user and wrong
       password, and forgot-password no longer reveals unknown emails. authpanel shows
       "account or password incorrect".
     - `policy.password.min-length` ( default 8 ) via `user-store.checkPassword`, now applied to every
       path that sets a user chosen password: signup, change, forgot-password reset ( wasn't checked ),
       activation, admin create / set password.
     - forgot-password reset also checks `policy.password.check-unused` ( `renew` or `all` ).
     - `system.renewpw` is enforced on the server: `/api` outside `/api/auth` returns `1054` until the
       password is changed, and the global payload carries `passwordShouldRenew` so reloading opens
       `passwd-renew` again ( `auth.renewPassword()` ). changing the password clears it in the session too.
     - session cookie: `secure: 'auto'` and `sameSite: 'lax'` by default ( `config.session.secure`,
       `config.session.same-site` ).
     - needs lderror ^2.4.10 for the messages of `1053` / `1054` ( ids work without it ).
   - `tool/security/sonar-report.ls`: security report ( html + pdf ) from a running SonarQube server -
     ratings, history, security issues / hotspots, issues by rule, top files, duplication and rule
     exceptions - with `npm audit` and `trivy` ( local binary or `aquasec/trivy` docker image ) run
     at report time, since SonarQube Community has no dependency scanning. pdf via headless Chrome
     ( `CHROME` ), no new dependency. the project key and exceptions come from the first
     `tool/security/*.properties` and `doc/*/security/sonarqube-exceptions.md` ( override with
     `SONAR_PROPS` / `SONAR_EXCEPTIONS` / `SONAR_KEY` ). usage:
     `./node_modules/.bin/lsc tool/security/sonar-report.ls <token> [output name] [--full] [--no-deps]`
     dependency vulnerabilities evaluated and not fixed are read from
     `doc/*/security/dependency-exceptions.md` ( table rows `| pkg, pkg | level | source | note |`,
     or `SONAR_DEP_EXCEPTIONS` ): marked in the npm audit table, listed in their own section, and the
     conclusion counts high or above and lists packages not yet evaluated.
   - `npm run nginx-build -- <env> [base] [cfg] [out]` ( `config/tool/build` ) generates a nginx
     config from `config/<base>/nginx/<cfg>.ngx` + `<env>.yaml` into `config/gen/nginx/<out>`
     ( default `<cfg>.ngx` ), from any working directory. `config/base/build` is deprecated
     ( it still works, with a warning ), and the broken `npm run config` ( pointed to a
     `config/build` that does not exist ) is replaced by `nginx-build`.
   - `@servebase/auth`: the authpanel can load from the `block.auth` bundle in one request
     instead of about 7 levels of serial requests ( panel -> base -> ldview / ldnotify /
     ldform / curegex -> css ). Set corecfg `auth.bundle` ( e.g.
     `/assets/bundle/auth.min.html` ) or the auth option `bundle`; if loading it fails, it
     warns and loads one by one as before. New `auth.preload()` builds the panel without
     showing it ( no loader; skipped when logged in ), so a later prompt opens at once -
     when to call it is up to the project.
   - block bundling: the backend registries ( `backend/base/manager.ls`,
     `backend/engine/index.ls` ) resolve `ns: local` to `static/modules/block/<name>/<path>`,
     same as the frontend, so `bundle.json` can list a project's own blocks such as an
     authpanel override. The demo bundles its local authpanel and sets `auth.bundle`.
   - `@servebase/auth`: `prompt` / `ensure` take `username` to prefill the username ( email )
     field, e.g. `prompt({tab: 'signup', username: email})` for an invitation link. Focus
     then goes to the next field ( `displayname` in signup if empty, otherwise `password` ).

 - fixes:
   - `@plotdb/srcbuild` ^0.1.14 -> ^0.1.15: the view engine keyed loaded views by the symlinked path, and
     Node caches what a path resolves to, so after `tool/base/deploy` switched `.view` it kept rendering
     the previous release's views until a restart. now keyed by the real path; a rollback finds the old
     ones still loaded. 0.1.15 declares `engines.node >= 22`.
   - `@plotdb/srcbuild` ^0.1.13 -> ^0.1.14: a cold start ( empty `static` / `.view` ) built only the
     default language, the `intl/<lng>/` pages were left out until each page changed. projects with
     a lockfile need `npm update @plotdb/srcbuild`.
   - block bundling ( `backend/base/manager.ls` and the fallback in `backend/engine/index.ls` ):
     - the jsdom window now has `runScripts: 'outside-only'`. without it `window.eval`, which
       rescope uses to run libraries, ran in node's global, so a library setting `window.xxx`
       failed or its exports were missed ( e.g. the `block.auth` bundle had empty props ).
       scripts in the page itself still don't run.
     - an empty `ResizeObserver` is added to the window and rescope's iframes, since
       `@plotdb/chart` uses it on load and jsdom has none ( makechart charts failed to bundle ).
     - a block version with no folder in `static/assets/lib` ( a range such as `^0.2.2` from a
       makechart chart's `extend`, or a version not installed ) falls back to `main` with a
       warning, instead of failing with `ENOENT`.
     projects with block bundles ( e.g. `assets/bundle/auth.html` ) should rebuild them.
   - `@plotdb/srcbuild` ^0.1.12 -> ^0.1.13: the view engine's first render after recompiling a `.pug`
     newer than its `.view` lacked the pug helpers ( `md5`, `i18n`, `intlbase` ... ), so after a deploy
     ( `git pull` may write a `.pug` after its `.view` ) the first request to such a page failed with
     `md5 is not a function` ( lderror 1033, 490 page ). projects with a lockfile need to update it
     ( `npm update @plotdb/srcbuild` ).
   - throttle keys ( `throttle.key.ip` / `ip-user`, used by the signup / login kits ) used `aux.ip`,
     which trusts client-supplied headers such as `cf-connecting-ip`: hitting the origin directly with a
     different header each time bypassed the limits. now `aux.client-ip`. the auth security log records
     `aux.client-ip` as `ip` too ( `ip-hint` keeps `aux.ip` when it differs ). behind Cloudflare this
     needs nginx realip first, see migration-note.
   - `tool/security/sonar-report.ls`: `**bold**` in exception / dependency notes.
   - logrotate template: `size 20M` overrode `daily` ( the later one wins ), so logs rotated only
     past 20M and quiet sites never rotated. now `maxsize 20M`: daily, or earlier when over 20M.
   - logrotate template: rotated files are moved to `datedir`, out of reach of `rotate`, so archives
     were never deleted. new required parameter `keepdays`: archives older than that are deleted
     after each rotation.
   - signup without a password threw instead of returning an error.
   - sonarqube: `backend/base/sample.ls` generates test tokens / ids with `crypto.randomBytes`
     instead of `Math.random` ( S2245 ); `backend/engine/localctl.ls` drops the `catch e` +
     bare `null` blocks ( S905 ); `@servebase/consent` tos footer `justify-content: cneter` typo.
   - a11y ( sonarqube `Web:InputWithoutLabelCheck` ): form fields in `@servebase/auth` ( authpanel and
     blocks ) and `@servebase/discuss` get a static english `aria-label`, so screen readers can name
     them. projects bundling `@servebase/auth` ( e.g. `assets/bundle/base.html` ) should rebuild the bundle.
   - nginx template: the `/intl/<lng>/` rewrite in `@apiserver` captured `lng` with a greedy `.*`,
     so `/intl/en/m/3/` became `lng = en/m/3` and path `/`: a request under `/intl/<lng>/` with more
     than one segment after `lng` that falls through to the backend got the wrong path and an
     unknown locale ( so the fallback language ). `lng` is now
     `[^/]+`. Projects keep their own copy of the template - see migration-note.md.
   - session: anonymous requests no longer create a session. `saveUninitialized: false` had no
     effect because csurf wrote a secret into every session that lacked one, so each cookieless
     visitor ( mostly crawlers ) cost a session row. csurf is replaced by `@plotdb/csurf` ^1.12.0
     ( fork of the archived csurf, same API ), which creates the secret only when
     `req.csrfToken()` is first called ( e.g. `/api/auth/info` ); it also moves `cookie` to ^0.7.2
     ( GHSA-pxg6-pf52-xh8x ). Note for projects:
     - `req.sessionID` of an anonymous request changes every request until something is written
       to `req.session` ( login, `req.csrfToken()`, or your own `req.session.x = ...` ). Avoid
       writing the session on pages crawlers can reach, e.g. `+register-global()` in a layout
       embeds a csrfToken and so creates a session on every render.
     - an unsafe request ( POST etc. ) without a session secret fails with lderror 1005, as before.
     - `require('csurf')` in project code: switch to `@plotdb/csurf`.
     - the csrf token is read only from the body ( `_csrf` ) and the `X-CSRF-Token` header. The
       query string ( `?_csrf=` ) and the `csrf-token` / `xsrf-token` / `x-xsrf-token` headers
       that csurf accepts by default now fail with 1005, so a token in a url can't leak into
       logs, history or Referer.
   - deps, for `npm audit`: `@plotdb/express-session` ^1.19.1 ( upstream 1.19, `cookie` ~0.7.2, `on-headers`
     ~1.1.0 ), `express` ^4.22.3 ( `qs` ), `@plotdb/suuid` ^0.6.2 ( no more `uuid` ). New suuid
     ids are 31 alphanumeric characters, without `.` or `_`; old ids are unaffected. Check
     project code that splits or validates ids by those characters or by length.
   - `tool/base/database/init.ls` only ran `config/base/db/init.sql`, so a new database had
     no `consent` ( `/api/consent` failed with relation "consent" does not exist ) or sharedb
     tables. It now runs every `.sql` in `config/base/db`, then in the project's
     `config/<base>/db`, in file name order. Only top-level files run; directories such as
     `migrate/` are skipped, and grouped files go in a subdirectory listed by a numbered file
     with psql's `\ir`. To make that order
     explicit, schema files are named `<nnn>.<name>.sql`: `000.init.sql`, `010.consent.sql`,
     `020.sharedb.sql`, and `init.ls` stops on a file without the prefix. Same order as the
     docker image's entrypoint, which sorted `consent.sql` before `init.sql`. `secret.base`
     of `base` is no longer run twice. See `migration-note.md`.
   - `@servebase/auth`: calling `ui.authpanel` again while the panel was still loading
     created a second panel. Loading is now shared.
   - deps: `@plotdb/srcbuild` ^0.1.12. 0.1.11 was published with `dist/` flattened, so
     `@plotdb/srcbuild/dist/view/pug` was not found and the server didn't start.
   - nginx sample ( `config/base/nginx/config.ngx` ): the catch-all location, which serves
     the pre-built html pages, had no `Cache-Control`, so browsers guessed a lifetime from
     `Last-Modified` and kept showing old pages after a deploy. It's now `no-cache` ( with
     the security headers repeated, since `add_header` doesn't inherit ). `cachecheck`
     checks a page too. Derived projects need the same change in their own nginx config.
   - deps: `nodemailer` ^9 -> ^10.5.0 for security advisories ( address parsing DoS, SMTP
     credential disclosure across transports ). 10.x requires Node.js 20+, so `engines.node` is
     now `>=20.0.0`; nothing changes in how `mail-queue` uses it.
   - deps: `stylus` ^0.55 -> ^0.64.0 and `@plotdb/srcbuild` ^0.1.11 ( which uses the same ),
     dropping the vulnerable `css` / `source-map-resolve` / `decode-uri-component` chain
     ( build time only ). Every `.styl` file and `:stylus` block here renders the same css.
   - `@servebase/core`: when errors keep coming ( melt down in the error handler ), it called
     `alert` for every following error, which blocked the page ( and browser automation ),
     e.g. user code throwing in an animation loop. It now shows a plain DOM reload splash
     ( built once and reused; new `core.fatal(e)` ), and later errors stay on it instead of
     opening error covers. Customizable with corecfg `fatal`. Not relying on
     `ldcvmgr.fatal`, so it works with any ldcvmgr version. Also fixed a typo ( `<<` for
     `<<<` ) in the melt down counter reset.
   - block bundling: the jsdom window for `@plotdb/block` ( `backend/base/manager.ls` and
     the fallback in `backend/engine/index.ls` ) had no url, so it was an opaque origin
     and bundling a block that touches `localStorage` failed with `SecurityError`
     ( e.g. the `block.auth` bundle via `@servebase/consent` ). It now uses
     `http://localhost/`.
   - error handler: client errors from `body-parser` ( unsupported content encoding /
     charset, body too large, too many parameters ) were logged as unhandled exceptions
     and sent as 500. They now get their own status ( `413` / `415` ) and are logged
     at info level.
   - `@servebase/auth`: signing up with an email over 100 characters reached the
     `users_username_len` db constraint after hashing the password, and was logged as
     a database error. It's now rejected first with lderror `1015`; a display name over
     64 characters gets 400 ( 3rd party login names are cut to 64 instead ). The form
     inputs have matching `maxlength`.
   - `@servebase/auth`: `POST /signup` and `/login` now use `throttle.kit.signup` /
     `throttle.kit.login` ( per ip ), since each attempt runs argon2. authpanel shows
     the login-exceeded message when throttled ( lderror `1024` ).
   - `@servebase/auth`: posting a new password ( `POST /api/auth/passwd/reset/:token` )
     now checks if the token expired - before, only clicking the link did, so an unused
     token from an old mail could reset the password at any time by posting directly.
     Users who opened the link in time get extra 30 minutes to finish; an expired token
     shows the "invalid link, send again" dialog instead of a generic error.
   - `@servebase/auth`: password reset and email verification tokens are stored as
     sha256 ( `sha256:<hex>` ) instead of plaintext. Tokens sent before this still work
     until they expire, so nothing breaks on deploy; no migration needed.
   - demo ( `frontend/base` ): after login, authpanel waited for the cookie consent bar
     at the bottom of the page, which was easy to miss, so login seemed to hang ( e.g.
     "login now" after account activation never redirected ). Cookie consent is now a
     locked cover ( local block `consent-cookie` ), asked only once per user
     ( recorded via `@servebase/consent` ).

 - tweaks:
   - volta: pin node 20.20.2 -> 22.23.4 ( bundles OpenSSL 3.5.9, so outgoing TLS can use the
     post-quantum hybrid key exchange X25519MLKEM768 ). `engines` still says `>=20.0.0`.
 - docs:
   - `context/servebase`: password hashing is argon2id ( not bcrypt ); the RS256 JWT example in
     `config.md` is marked as an example only, with a note to prefer HS256 when the same server
     signs and verifies.

 - features:
   - `@servebase/auth`: account activation - admin creates an account for someone
     else, who then sets the password from a mail link. `backend.auth.activate.create`
     makes a `pending` account ( `users.system.pending = {by, at}`, no password ) and
     sends the `activate` mail; the link only checks the token, posting the password
     consumes it ( so mail link scanners can't use it up ) and marks email as verified.
     Tokens are one-time, stored as sha256 in the new `activatetoken` table, and
     replaced when sent again. A pending account can't log in ( password or 3rd party )
     or sign up: these return lderror `1052` ( account not activated ), and authpanel
     shows block `activate-required` to send the mail again
     ( 3rd party login: the popup's `oauth-failed` page explains it for `code=1052` ). Forgot password on a
     pending account sends the activation mail instead. Admin api: `POST
     /api/admin/user/` without `password` creates a pending account, `POST
     /api/admin/user/:key/activate` resends. See `module/base/auth/README.md` ->
     Account Activation.
   - `users.system` ( jsonb ): system states kept apart from `config`, which is sent
     to frontend. Not a place for secrets - the row is still copied into session.
     `config.authinfo.renewpw` moved to `system.renewpw` ( the old place is still read ).
     Needs `config/base/db/migrate/003.sql` on existing databases - signup and password
     changes fail without the `system` column - and lderror 2.4.9 ( `1052` ).
   - engine: `aux.client-ip(req)` - the client ip that access control can rely on,
     computed once and kept in `req.client-ip`. It reads only the socket and the
     X-Forwarded-For added by the trusted local proxy ( nginx ), never headers such as
     `cf-connecting-ip` that anyone can send directly to the origin. Behind Cloudflare
     it is right only once nginx realip is set up ( `config/base/nginx/cloudflare-notice.md` );
     until then it is a Cloudflare node. `aux.ip` is unchanged and still trusts those
     headers - fine for logs and throttling, not for deciding who gets in.
   - engine: `backend.ipguard` - restrict access by client ip. Named policies in
     `config.policy.ip` ( `allow` / `deny` lists of ips and cidrs, IPv4 and IPv6 );
     a policy not configured lets everything through, so nothing changes until one is
     set, and an invalid entry fails the start. `ipguard.middleware(name)` guards a
     route; `ipguard.check {policy}` rejects with lderror `1051` ( ip not allowed ) and
     is meant for permission checks deep in the code, where it reads the ip from a
     request context ( AsyncLocalStorage, mounted after session ) instead of needing
     `req`. No ip means denied. Checked on every request, since a user's ip changes.
     `check` already takes `user` and `scope` for per-user / per-org rules later.
     Needs lderror 2.4.8 ( `1051` ). See `context/servebase/backend.md` -> IP 限制.
   - `@servebase/auth`: authpanel login accepts `<name>@<scope>` ( a domain
     without `.` ) and sends it as `<name>@<scope>.invalid`, for accounts managed
     by system admin. Login only; signup still requires a full email. account-info
     shows such usernames without the `.invalid` suffix.
   - `@servebase/auth`: two-factor authentication with TOTP ( Google Authenticator
     and the like ) and one-time recovery codes. Off unless `config.auth.mfa` is
     set, with its own encryption keys ( rotatable, same shape as `pepper` ).
     Login becomes two steps for users who enable it: the password ( or oauth,
     when `config.auth.mfa.oauth` is on ) only opens a pending login in the
     session, and `POST /api/auth/mfa/verify` finishes it. Every login path goes
     through `mfa.gate`, so a new login method cannot skip it by accident. The
     authpanel, the oauth popup and the settings page each get a block
     ( `mfa-verify`, `mfa-required`, `mfa-setup` ). Secrets live in the new `mfa`
     table, not in `users`, because `users` is copied into every session; codes
     can be reused only within the session that used them ( `config.auth.mfa.reuse` ),
     and failures are capped per login and per account.
     Designed so email / sms can be added as another method without touching
     the login flow. Needs `config/base/db/migrate/002.sql` on existing
     databases, and the new dependency `qrcode`. See `module/base/auth/README.md`
     -> Two-Factor Authentication.
   - engine: `session.delete {user, except}` - keep one session ( e.g.
     `req.sessionID` ) while logging out the user's others.
   - tests: `npm test` runs every test of the root and all workspaces, without a framework.
     A test is a plain script that asserts for itself and answers by exit code ( `0` pass,
     `77` skip, anything else fail ), so it also runs alone with `lsc`. Tests live in
     `test/unit/` ( no outside service ) or `test/integration/` ( postgres and the like, run
     with `--integration` ); `npm test -- <word>` filters by path. `test/index.ls` is now
     the runner, and mocha / nyc are gone along with `test:script` and `coverage`. The mail
     transport test moved to `module/base/mail/test/integration/`, the captcha.once test to
     `module/base/captcha/test/unit/`. See `doc/base/testing.md`.
   - engine: config overrides, deep merged over `config/private/<config>.ls` on start:
     `config/private/<config>.local.ls` for a person's own changes ( may hold secrets ),
     then `config/dev/<config>.ls` for development and testing ( no secrets - the place
     coding agents may touch, since `private` is off limits to them; skipped in
     production ). Change a setting for a while, e.g. turn captcha off to test locally,
     without editing the real config. Objects merge key by key, anything else replaces;
     every override applied is printed on start. See `config/README.md` -> overrides.
   - `@servebase/captcha`: `captcha.cfchallenge` - Cloudflare challenge handling with
     Turnstile pre-clearance. When Cloudflare challenges a `fetch` or websocket request
     ( `403` + `cf-mitigated: challenge` ), the browser cannot solve it in the background;
     a pre-clearance widget gets `cf_clearance` set on the domain instead. `core` creates
     `core.challenge` from `corecfg.challenge` ( not `/api/auth/info`, which may itself be
     challenged ) and wraps `ld$.fetch` to solve and resend once. Concurrent requests
     share one solve; no backend verification involved. See
     `module/base/captcha/README.md` -> Cloudflare challenge.
   - `captcha.cfchallenge`: `solve {root}` renders the widget in a given element ( always
     visible, no overlay or timeout ), and a `/turnstile/?next=<path>` page that asks the
     user to verify and then returns - for cases the background solve can't cover.
   - `captcha.cfchallenge`: `probe` resolves `solved` / `failed` / `reachable` / `down`;
     `solve {visible}` and `prompt()` ( or `opt.prompt` for a site's own ui ) to ask the
     user to verify. connector uses them: when the http probe gets through but the ws
     handshake doesn't, it prompts once and reconnects at once; `dismiss()` closes the
     prompt if the socket connects on its own meanwhile. `dev.cf-challenge-mock`
     gets a `ws` option to challenge the handshake, and `/editing/` - a realtime editing
     demo ( connector + sharehub, `backend/base/sharedb.ls` ) - to try it with.
   - `@servebase/connector`: `challenge` option - probe `path` over http when a connect is
     still pending after 3s, and solve a Cloudflare challenge so ews's next retry passes.
   - engine: `dev.cf-challenge-mock` - dev-only mock of a Cloudflare challenge on given
     paths, for testing the above locally. See `backend/engine/cf-challenge-mock.ls`.
   - demo: `POST /api/demo/post-once` and a `Captcha (Once)` button for `captcha.once`.
   - `@servebase/captcha`: `backend.middleware.captcha.once {scope, ttl}` - verify once,
     then let the same session through for `ttl` ( default 10 minutes ) without a captcha.
     Without a pass and without a captcha it answers `1048` ( captcha required ); the
     frontend's `core.captcha.once` sends first without a captcha and only runs `guard`
     and resends on `1048`. Passes are per scope and stored in the session. For APIs a
     user calls repeatedly, where a captcha on every call is too much. Keep a throttle
     on them: a pass cannot be revoked before it expires.
   - `@servebase/erratum`: `lockdown` - a toggle that routes every error to one
     dialog instead of answering each on its own terms. The per-error handling
     is right while the error is the problem, and wrong once the page itself
     cannot be trusted: from there each further action runs against a state
     nobody can vouch for. A toggle rather than a constructor option because
     when it is safe to engage is a runtime question - start-up has its own
     ordinary permission and fetch failures, and locking on those would break
     the page for everyone. Fires once per engagement, so a failing page cannot
     stack covers, and a dialog that throws is reported rather than looped.
     See `module/base/erratum/README.md` -> Lockdown.
   - `@servebase/mail` ( `module/base/mail` ): mail merge - a recipient list and
     a template become one personalized mail each, scheduled, rate-limited and
     tracked per recipient. Sending still goes through the engine's `mail-queue`;
     what this adds is the two things that queue has no room for - a spool that
     survives a restart ( `mailspool` / `mailspool_item`, in the module's own
     `index.sql`, applied by hand like `consent.sql` ) and a per-mail record of
     what happened. Eleven POST endpoints under a router the host mounts and
     guards; the module itself makes no permission decision, it only reads
     `req.mailmerge.scope` ( and an optional `defaults` for sender / reply-to )
     and checks that a `key` really belongs to that scope. Three retention
     levels decide whether the mail body reaches the database at all: `full`,
     `metadata` ( content dropped once the batch reaches a terminal state ) and
     `none` ( body and per-recipient variables never leave this process's
     memory, for batches where a user might type a password into the mail ) -
     the last is not resumable by construction, and a restart has the worker
     reap such batches as `aborted` rather than leave them pretending to send.
     The template substitution in `src/common.ls` is shared with the browser
     ( fedep, `window.sbmail` ), so a preview cannot disagree with what is sent.
     See `module/base/mail/README.md`.
   - the backend runs from the livescript sources everywhere now, production
     included. compiling all of `backend/` costs about 0.25s against a startup
     otherwise spent requiring the npm tree and reaching db / redis, and in
     exchange production stops running a code path nobody develops against and
     can no longer quietly serve last month's code after a forgotten
     `npm run prebuild`. the prebuilt path is removed outright: no
     `npm run prebuild`, and `start` never runs `.backend`, only warns on every
     start while one exists. `.backend` is now in `.gitignore`.
     downstream: a project that deploys with `npm run prebuild`, or runs
     `.backend/engine/index.js` some other way ( a Dockerfile, a systemd unit, a
     deploy script ), has to drop that step - `npm start` is all there is - and
     should `git rm -r .backend` if it ever committed one. see
     `doc/base/infrastructure.md` -> Source Only.
   - `npm run servers` ( `tool/base/servers` ): every servebase process on this
     machine, not just this project's - name, port, mode, uptime, project root.
     with several terminals and coding agents starting servers, which of them is
     running what stops being answerable from any one project directory. found in
     `ps` ( `start:<dirname>` and the engine's `servebase:<dirname>[:<sitename>]`
     title ) rather than a registry, so it stays true across `kill -9`, reboots
     and `--force`; the root is each process's cwd and the details come from that
     project's own `ping`. what counts as running is that ping, not the title: an
     engine it cannot reach is listed separately rather than guessed about. a
     `start` with no engine under it is flagged - a server still coming up, or
     one stuck failing to start. `-j` for json.
 - tweaks:
   - `@servebase/auth`: signup ( `POST /api/auth/signup` ) no longer writes
     `req.body.config` into `users.config`; new accounts always start from `{}`.
     Projects that posted their own fields in `config` on signup should set them
     after the account is created instead.
   - `npm stop` ( now `tool/base/stop` ) stops gently: requests in flight are answered
     before exit ( `config.shutdown-timeout`, 10s ), and the log pipeline is left to end
     by itself. systemd units should set `ExecStop=` to it. `backend.on-stop(fn)` runs `fn`
     on SIGTERM - close websockets there, or they hold the stop until the timeout. See
     `doc/base/infrastructure.md` -> Stopping.
   - mail-queue: `send-directly` resolves with the transport info, and
     `opt.strict` rejects on failure ( default stays non-strict ).
   - the server reaches `listen` in about 0.95s rather than 1.36s. nothing about
     express was slow - building the app, mounting every router and taking the
     port is 16ms of that - but three requires that only the builder and the mail
     queue ever need were paid on the way there by every server, whether it built
     anything or sent any mail or not. jsdom alone is ~450ms of require.
     `@plotdb/srcbuild`, `@plotdb/block` and jsdom now load inside `watch`, which
     runs after `listen` and only when build is enabled, and jsdom only in the
     branch that has no block manager of its own to use. `dompurify` and the jsdom
     window it needs are built on the first html mail sanitized instead of at
     module load: `mail-queue.ls` is required unconditionally by the engine, while
     the queue itself is only built when mail is configured, so a server that
     sends no mail used to pay for a window it never opened. `livescript` is now
     required explicitly by the engine - it used to arrive as a side effect of
     srcbuild's `ext/pug`, and `config.from` reading a `.ls` config depends on it
     being there, which is too much to leave resting on an import order.
   - `config/base/nginx/cloudflare-notice.md`: behind cloudflare `$remote_addr` is a
     CF edge node, so access.log, the `X-Real-IP` / `X-Forwarded-For` handed to
     `@apiserver`, and a would-be `limit_req` are all wrong, and silently so. the fix
     ( nginx realip ) is one include away but needs a generated, shared range list, so
     nothing in `config.ngx` changes yet - see the three tasks dated 20260912 under
     `context/servebase/tasks/todo/`.
 - fixes:
   - `@servebase/auth`: without `config.auth.providers`, every other key in `config.auth`
     ( e.g. `session` ) was taken as an enabled oauth provider, so the authpanel showed
     "or login with" with no buttons under it. Only `google` / `facebook` / `line` count
     now, and the block hides unless a provider that has a button is enabled. A provider
     with `enabled: false` no longer registers its `/api/auth/<name>` routes either.
   - `@servebase/auth`: oauth login finishes in the page again without a reload - the
     popup has had no `opener` since it is cut on open ( and by the
     `Cross-Origin-Opener-Policy` in `config.ngx` ), so `oauth-done` / `mfa-required`
     could not resolve `window.oauth-login`: the popup stayed open and the authpanel
     kept waiting. They now post `done` on `BroadcastChannel('@servebase/auth/oauth')`,
     which `auth.oauth` listens to. Projects with their own `oauth-done` block should
     do the same.
   - `@servebase/auth`: oauth login from the authpanel never sent the invite token -
     `node.getAttribute \data-name, invite-token: ...` compiled to
     `getAttribute('data-name', {inviteToken})`, so with `policy.login.accept-signup`
     set to `invite` a new account could not sign up through oauth.
     The token is also no longer `encodeURIComponent`-ed into the oauth form, which
     would have sent custom tokens with non-ASCII, spaces or symbols as their
     percent-encoded text and failed with 1043.
   - `@servebase/core`: `servebase.config()` called from a page was silently ignored -
     `window.servebase` is a copy of the module object, so `config` set `_cfg` on the copy
     while `_init` read the original ( the after-init warning never fired either ). The
     module variable now points at `window.servebase` too, so both are one object.
     `corecfg` was not affected.
   - engine: i18n accepts only the configured languages. Without `supportedLngs` any
     `?lng=` / cookie / Accept-Language value was taken as a language: a load attempt of
     `locales/<value>/...` per new value ( failures kept in memory ) and echoed back as
     `req.language`. It now defaults to `lng` + `preload` + `fallbackLng` unless the
     config sets `supportedLngs`; `supportedLngs: false` opts out. A browser language
     outside the list ( e.g. `ja-JP` ) now resolves to a configured one in `req.language`.
   - nginx: builtin error dialogs from `@servebase/erratum` ( e.g. 1007 server down )
     answered 404 since the asset cache rules arrived: the plain `/modules/` rule matched
     `/modules/error/*` first, so the fallback to erratum was never reached. The error
     dialog rule now comes before it, with the same headers and cache policy. Regenerate
     the project's nginx config and reload nginx.
   - `@servebase/connector`: when the socket is down but local changes keep
     coming in, a safeguard stops the page ( `ldcv.dead` ) instead of letting
     edits silently go nowhere.
   - `@servebase/connector`: `reopen` fails if the connection is down again when
     it finishes, rather than reporting success.
   - mail-queue: `batch` prefers the caller's sender over the site default.
   - `@servebase/mail`: `render` sanitizes the html body with an allowlist
     matching the editor toolbar, and throws if no DOMPurify is available. set it
     through `get-purify`; the backend injects a jsdom one.
   - `.gitignore` excludes `**/.view/.@root/`, and now says what committing
     `.view/` means rather than leaving it to whatever the patterns happen to do.
     An app that re-includes its own frontend ( `!frontend/web` ) commits that
     frontend's `.view/`: `frontend/*` covers the directory, and the per-app
     `static` / `.view` exclusions under it name only `base` and `auth`. That
     turns out to be what such an app wants - a precompiled view inlines the text
     of everything it includes, and the view engine's staleness check compares one
     `.pug` against its own `.js` and nothing else, so an `npm i` that swaps an
     `@/...` include leaves the compiled view holding the old version with nothing
     to notice; committing `.view/` next to the lockfile is what keeps the two in
     step. What it should not have committed is `.@root/`, where srcbuild puts pug
     compiled from outside `src/pug` - runtime-deployed `user/template/...`
     included. That subtree carries user data and is the one part of `.view/` that
     genuinely has to be built per request. Also drops `web/.view` and
     `module/**/web/.view`, which named a directory layout this project stopped
     using, and read as protection that was not there. See
     `doc/base/infrastructure.md` -> Build Artifacts.
   - `backend/base/manager.ls` is no longer loaded as a route. it sits in the demo
     route folder only so that `config.build.block.manager` has somewhere to point,
     but that folder is scanned and everything in it is called as a route: it was
     called with the backend as its `{base}`, built a block manager nobody kept,
     and - the reason it is now excluded rather than merely harmless - pulled jsdom
     into the startup path, ~380ms before `listen`. the builder requires it itself,
     after `listen`, when the config names it.
   - `frontend/base/src/pug/static.pug` builds again. it read `settings.domain` and
     `settings.sysinfo()`, which the view engine hands to a per-request render but
     the static build deliberately withholds - baking them into a built file mixes
     dev and production domains and pins a version that goes stale on the next
     deploy. so every start logged `Cannot read properties of undefined ( reading
     'domain' )` and produced no `static.html`, from a demo page whose job is to
     show what a static page is. it now shows one, and says why it has no
     `settings`, with `view.pug` beside it as the per-request counterpart.
   - `start` no longer retries a server that cannot start. a run dying within
     `SB_CRASH_FAST` seconds ( 10 ) counts as a failed start; `SB_CRASH_MAX` of
     them in a row ( 5 ) and the loop backs off, gives up and exits nonzero,
     instead of respawning a doomed process every few seconds until someone
     notices the fan. it leaves `.server.crash` behind - when, how often, why,
     tail of the log - which `npm run ping` reports whenever a project has no
     server, plus an optional `SB_CRASH_HOOK` for reaching the outside world.
     the hook runs under `SB_CRASH_HOOK_TIMEOUT` ( 30s ) and is killed if it
     overruns: what stops a server from starting often stops a mail call too,
     and reporting the hang must not become one. see `doc/base/infrastructure.md`
     -> Giving Up.
   - `tool/base/ping` tells a busy server from an absent one. the control socket
     is served from the event loop that also serves the site, and `localctl.init`
     runs only after `listen()` has taken the port, so between "port taken" and
     "able to answer" the socket accepts and nothing replies - curl reports 28,
     not 7. reading only curl's output made that window look like "no server",
     which is exactly when a second `./start` is most likely; the loser then
     spun on EADDRINUSE. such a server now reports `running: true, busy: true`.
   - `start` refuses to start over a server that is still coming up, and removes
     `.server.pid` only if it is still its own. the ping guard cannot see a
     server that has not opened its socket yet, so a live pid in `.server.pid` is
     now checked too; and a process that lost the race used to delete the
     winner's pidfile as it exited, leaving `npm run stop` with nothing to kill
     and the surviving server findable only by hand in `ps`.
   - `@plotdb/srcbuild` -> `^0.1.7`, and `<feroot>` no longer carries a copy of its
     own. 0.1.7 fixes a module symlinked into the document root after the watcher
     started never reporting another change: chokidar's fsevents backend only installs
     a watcher for what was there when it began, and a symlink - unlike a directory -
     is not covered by anything else, so a frontend dependency added while the dev
     server was up left its bundle stale until a restart, silently. it also stops a
     source being rebuilt underneath a build ( every module's build script opens with
     `rm -rf dist` ) from reporting as a failure; see its CHANGELOG.
     `<feroot>/package.json` used to depend on srcbuild too, and the note under
     `^0.1.4` above says why that was dangerous: `lib.pug` is injected by path and
     resolved from the frontend root, so whichever copy lands there wins over the one
     actually running, and a stale one is silent - pages build, and `asseturl`,
     `bundleurl` and `hashfile` are just absent. it had drifted to `^0.1.4` against a
     root running `^0.1.6`. with no copy in `<feroot>` at all, node resolution walks up
     to the root package and the two cannot diverge. nothing in `<feroot>` imports
     srcbuild; the dependency existed only to place that file.
 - features:
   - content-addressed frontend assets, off by default. `config.build.hash.enabled`
     turns it on; `mode` picks `filename` ( `<name>.<hash>[.min].<ext>`, servable as
     immutable ) or `query` ( `<name>.min.js?v=<hash>`, nothing accumulates ). covers
     bundles, compiled `.ls` and compiled `.styl`. see
     `doc/base/infrastructure.md` -> Asset Cache Policy.
   - `npm run cachecheck -- <origin>`: assert the edge applies the cache policy the
     build assumes. urls are read from the build's own manifest, so it checks what the
     project actually ships. `-j` json, `-q` exit code only, `-s` warnings fail too,
     `-k` self-signed cert. a wrong cache policy is silent otherwise.
   - `module/base/refresh` ( WIP, not wired ): the piece that tells an already-open page
     that the deploy underneath it moved on. content addressing keeps such a page
     working but silently old, and backend api drift is the part no asset strategy can
     fix. the module is self-contained - nothing outside it is touched, so nothing in a
     running site changes until it is wired in. see its README.
 - tweaks:
   - document where the files nobody generates belong: `<feroot>/src/raw`, copied
     verbatim into the document root ( `doc/base/infrastructure.md` -> Generated and
     Hand-Written Files ). they sit directly in `static/` today, which makes that
     directory the only copy of some of its contents and derived for the rest, with
     nothing able to tell the two apart. the section carries the migration recipe -
     build into an empty `static/` and diff - and is explicit that a project must
     finish it before acting on what follows from it, since a derived project merges
     this document long before it does the move, and `rm -rf static` on an
     unmigrated tree deletes files that exist nowhere else.
   - nginx sample gains the asset cache rules: content-addressed urls immutable with a
     `try_files` fallback to the plain name, plain build output and fedep `main`/`local`
     symlinks no-cache, exact-version lib directories immutable. each block repeats the
     server-level security headers, since `add_header` does not inherit. a
     `map $arg_v` makes `mode: 'query'` cacheable too - `location` matching ignores the
     query string, so without it a `?v=` url is served no-cache and the mode buys
     nothing.
   - the express view engine is handed the content-hash store instead of re-reading the
     manifest off disk.
   - document which build artifacts belong in version control and why - it follows from
     whether the running server needs them, not from taste ( `doc/base/infrastructure.md`
     -> Build Artifacts / Deploying Build Artifacts ). includes the `.gitattributes`
     trick for projects that commit `static/`, and why those projects want
     `mode: 'query'` rather than `filename`.
   - `@plotdb/srcbuild` -> `^0.1.4`, in the root package, in the module workspaces and
     in `<feroot>` - all of them have to move together, because `lib.pug` is injected by
     path and resolved from the frontend root, so whichever copy lands there wins.
     0.1.1 fixes content addressing across a warm restart: the url -> pages index was
     memory-only and is only filled while a page renders, so a restart that rebuilt
     nothing left it empty - the first edit after it moved the hash without
     re-rendering the pages that embed it. 0.1.2 warns when the injected `lib.pug` is
     not the one shipped with the running srcbuild - the failure above was found that
     way, and it is otherwise silent. 0.1.3 moves minification onto a worker thread, so
     a build no longer stalls the event loop of the server it shares a process with,
     and stops a minifier error from silently producing an empty file. 0.1.4 adds
     `src/raw` ( see Generated and Hand-Written Files above ); nothing in this project
     uses it yet, and the older whitelist copier it sits beside is unchanged.
 - bug fix:
   - ( in srcbuild 0.1.0, see its CHANGELOG ) dependency-graph traversal hung on cycles
     and grew multiplicatively on shared includes; a file whose dependency analysis
     failed was silently never rebuilt; the bundle reverse index only ever grew; bundles
     were rewritten on every event; the express view engine ran a second full build of
     the whole pug tree in parallel with the real one.


## 0.0.1 - 2026-08-25

 - features:
   - start script: process identification, three-fold ( see `doc/base/infrastructure.md` -> Daemon ):
     - re-exec with argv[0] as `start:<dirname>`
     - launch server with `--home <pwd>`, so `pgrep -f <pwd>` can find it
     - engine sets `process.title` to `servebase:<dirname>[:<config.sitename>]`
   - `npm stop`: stop server as a unit. start script writes `.server.pid` ( gitignored,
     removed on exit ); stop kills both the start script and its pipeline children,
     since bash defers traps while waiting on a foreground pipeline.
   - `npm run log`: pretty log window over `server.log`, decoupled from the server
     process. now backed by `tool/base/logview`, so it takes arguments
     ( `npm run log -- <opt>` ): `-n`/`-a` line window in a pager instead of follow,
     `-f` follow, `-m` module, `-l` min level, `-g` regex, `-s`/`-e` date range and
     `-d` dayspan ( yyyymmdd, UTC ), plus an alternate log path. bare `npm run log`
     still follows, as before. see `doc/base/index.md` -> Log.
   - `./start --noloop` ( or `-n` ): run once without auto-restart loop, for service
     managers that restart on their own ( e.g. systemd `Restart=always` ).
     example systemd unit added in `infrastructure.md`.
   - `npm run ping` ( `tool/base/ping` ): report whether a server is running for
     this project, and which one - title, pid, home, config name, port, mode,
     version, uptime. `-j` for raw json, `-q` for exit code only ( 0 up / 1 down ),
     so agents and scripts can branch on it. liveness is decided by connecting to
     `.localctl.sock`, not by `.server.pid`, which survives SIGKILL and whose pid
     may be reused. backed by a new engine-level localctl handler `GET /info`.
     see `doc/base/index.md` -> Ping.
   - `./start` refuses to launch a second server for the same project ( prints the
     running one's info and exits 1 ); `--force` / `-F` overrides. checked before
     the exit traps are installed, so bailing out never removes the running
     server's `.server.pid`.
 - tweaks:
   - start: build server command with bash arrays so paths with spaces are safe;
     omit `-c` when no config name is given.
   - localctl callers pass `curl -q` so a user's `~/.curlrc` ( e.g. a `-w` timing
     format ) cannot corrupt the response. affects `npm run cachestamp` too.
 - security:
   - deps: `npm audit fix` ( 46 -> 24 advisories; axios, ws, shell-quote,
     i18next-http-middleware, babel, body-parser among others )
   - pin `re2` to `~1.23.0`: 1.26.x pulls node-gyp 13 / undici 7, which needs
     `worker_threads.markAsUncloneable` ( Node >= 22.10 ) and fails to build on
     Node 20. revert to `^1.26.1` after Node 22 upgrade.
     see `context/servebase/todo/node22-and-remaining-vulns.md` for the rest.
   - volta: pin node 20.17.0 -> 20.20.2
   - replace native `re2` with `re2js` ( pure-JS RE2 port ) via curegex 0.1.0
     engine support - no more native compilation issues, works on any Node
     version; also clears re2's own moderate advisory ( 24 -> 23 )
 - docs:
   - add `doc/base/CHANGELOG.md` ( this file ) - servebase changelog lives here,
     not in root, which is reserved for derived projects.
   - `doc/base/version-control.md`: add versioning section ( servebase vs derived ).
   - commit servebase AI context as `context/servebase/`
     ( renamed from `context/project`, which is reserved for derived projects );
     `context/shared` remains gitignored.

note: production ran prebuilt js in `.backend` at the time of this release, so
`npm run prebuild` on deploy was needed for the `--home` / `process.title` changes
to take effect. since then the sources are what runs; see `doc/base/infrastructure.md` -> Source Only.
