 - throttle uses `aux.client-ip`
   - behind Cloudflare ( or any proxy other than the local nginx ), set up nginx realip **before**
     deploying this: otherwise every request appears to come from a Cloudflare node, users behind the
     same node share one counter, and the login / signup limits ( 20 / 10 per window ) can block
     legitimate users. see `doc/base/cloudflare-realip.md` ( `tool/base/cloudflare/` ) and
     `config/base/nginx/cloudflare-notice.md`.
 - `@servebase/auth` account security
   - accounts with `system.renewpw` ( admin created or reset password ) can no longer use `/api`
     outside `/api/auth` before changing the password ( lderror `1054` ). if a project calls its
     own apis on boot, they fail until the password is changed; `passwd-renew` opens by itself.
   - session cookie now has `SameSite=Lax`, and `Secure` on https. check that nginx sends
     `X-Forwarded-Proto` ( the template does, in `@apiserver` ), and that nothing relies on the
     session in a cross-site POST ( payment callbacks under `/ext` don't ). set
     `config.session.same-site` / `secure` to override.
   - frontend checks of password length remain 8; update them if you raise `policy.password.min-length`.
   - frontend: rebuild / redeploy `@servebase/auth` ( new `auth.renewPassword`, 1053 / 1031 messages ).
 - logrotate template
   - each server has its own generated copy in `/etc/logrotate.d/`. replace `size 20M` with
     `maxsize 20M` there too ( or regenerate it ), then check with `logrotate -d <file>`.
   - new required parameter `keepdays` in your logrotate yaml ( e.g. `keepdays: 730` ): archives in
     `datedir` older than that are deleted after each rotation. generating without it fails.
 - nginx `/intl/<lng>/` rewrite
   - each project has its own copy of the nginx template ( `config/base/nginx/config.ngx`, and
     often `config/web/nginx/*.ngx` ), so merging does not fix it. find the line in `@apiserver`

         rewrite ^/intl/(?<lng>.*)/(.*) /$2 break;

     and change it to

         rewrite ^/intl/(?<lng>[^/]+)/(.*) /$2 break;

     then re-run `npm run nginx-build -- <env> [base] [cfg] [out]` and reload nginx.
   - only matters for requests that reach the backend through `/intl/<lng>/` with more than one
     segment after `lng` ( e.g. `/intl/en/m/3/`, `/intl/en/api/x` ). static files ( served by
     `try_files` ) and `/intl/en/` or `/intl/en/x` behaved the same before. check with
     `grep -rn 'intl/(?<lng>\.\*)' config/`.
 - srcbuild 0.1.0: content-addressed frontend assets
   - generated js / css / bundles can be content-addressed, either as
     `<name>.<hash>[.min].<ext>` or as `?v=<hash>`. OFF by default; turn it on with
     `config.build.hash.enabled`. requires nginx rules to be worth anything - see
     `doc/base/infrastructure.md` -> Asset Cache Policy, and verify with
     `npm run cachecheck -- <origin>`. nothing changes until you enable it.
   - the deployed nginx config is the project's own ( `config/web/nginx/` ), and
     `config/gen/` is gitignored, so merging this does not change what is running:
     update the config, re-run `npm run nginx-build -- <env> [base] [cfg]`, reload nginx.
   - `@plotdb/srcbuild` moved from `^0.0.71` to `^0.1.0` in the root package and in
     `module/base/{auth,captcha,consent,discuss}`. note that `lib.pug` is resolved from
     the frontend root, so whatever version lands in `<feroot>/node_modules` wins
     regardless of the root dependency - both have to be up to date.
 - API endpoints changed
   - global and auth api changed. corresponding frontend may need update, if not upgraded.
 - users.system ( account activation )
   - run `config/base/db/migrate/003.sql` before deploying: it adds `users.system` and
     table `activatetoken`, and moves `config.authinfo.renewpw` to `system.renewpw`.
     signup, password changes and admin user creation fail until the column exists.
   - lderror 2.4.9 for `1052` ( account not activated ).
   - projects with their own authpanel / admin pages: handle `1052` on login and signup
     ( see block `activate-required` ), and code that reads `config.authinfo.renewpw`
     should read `system.renewpw` too.

 - numbered db schema files
   - `config/base/db` files are renamed `000.init.sql`, `010.consent.sql`, `020.sharedb.sql`.
     scripts or docs that point at `config/base/db/init.sql` need the new name.
   - `tool/base/database/init.ls` now runs every `.sql` in `config/base/db` and then in
     `config/<secret.base>/db`, in file name order, and stops if any of them isn't named
     `<nnn>.<name>.sql`. rename the project's own files ( and symlinks, e.g. a
     `mailspool.sql` pointing at `module/base/mail/index.sql` ) with a three digit prefix.
     existing databases are unaffected; the files are only run by `init.ls`.
