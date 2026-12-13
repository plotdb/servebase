# Cloudflare realip

Behind Cloudflare, nginx sees every connection coming from a CF edge node. Without realip,
`$remote_addr`, access.log, `X-Real-IP` / `X-Forwarded-For` and so `aux.client-ip` are all a CF
address: login / signup throttling counts everyone behind one node as one client, and
`backend.ipguard` ( `config.policy.ip` ) locks everyone out. Background in
`config/base/nginx/cloudflare-notice.md`.

`tool/base/cloudflare/` sets it up host-wide:

 - `update-realip`: fetches the current ranges from cloudflare.com and writes
   `/etc/nginx/conf.d/cloudflare-realip.conf` ( `set_real_ip_from` per range + `real_ip_header CF-Connecting-IP` ).
 - `cron`: `/etc/cron.d` entry running it weekly.


## Setup

Once per host, as root, from a servebase based repo:

    nginx -V 2>&1 | grep -o with-http_realip_module      # Debian's nginx has it
    grep -n conf.d /etc/nginx/nginx.conf                 # conf.d/*.conf must be included in `http`

    tool/base/cloudflare/update-realip -                 # review the list first
    install -m 755 tool/base/cloudflare/update-realip /usr/local/sbin/cloudflare-realip
    install -m 644 tool/base/cloudflare/cron /etc/cron.d/cloudflare-realip
    /usr/local/sbin/cloudflare-realip                    # writes the conf, nginx -t, reload

Then verify:

 - access.log's first column shows visitor ips, not only `172.64.0.0/13` and the like.
 - a request from your own network logs your own public ip ( e.g. `ip` in the auth security log ).


## Notes

 - **Copy the script, don't point cron into the repo.** Cron runs it as root, and the repo is owned
   by `web`; a root cron job on a web-writable file turns any write access as `web` into root.
   Re-run the `install` line when the script changes.
 - **Ranges change, rarely.** If CF adds a range before the next run, visitors through it look like
   CF again ( today's behavior, degraded but not unsafe ). A stale range CF no longer owns is the
   riskier side, since its new owner could forge `CF-Connecting-IP`; weekly refresh keeps that window short.
 - **Failures keep the old file.** A failed fetch, something that is not a cidr list, a prefix shorter
   than /8 ( v4 ) or /16 ( v6 ), too few ranges, or `nginx -t` failing - none of them replaces or reloads.
   The script is silent unless it changed something or failed, so cron mail ( or
   `journalctl -t cloudflare-realip` ) only shows what matters.
 - **Host-wide is fine for non-CF sites.** realip only acts on connections from a trusted range, so a
   site on the same host that is not behind CF is unaffected.
 - **A `set_real_ip_from` inside a `server` block replaces the whole http-level list** for that server
   ( nginx does not merge array directives across levels ). Keep them out of the generated site configs.
 - **Not a firewall.** This fixes the client ip; direct-to-origin requests that bypass CF's WAF / DDoS
   protection are a separate matter ( allow 80 / 443 from CF ranges only ).
 - Only enable `limit_req` or `policy.ip` after verifying the above.
