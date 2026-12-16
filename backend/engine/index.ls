require! <[fs yargs express @plotdb/colors path pino lderror pino-http body-parser cookie-parser @plotdb/csurf chokidar]>
require! <[i18next-http-middleware accepts]>
# the view engine, needed before `listen`. the builder's own dependencies
# ( @plotdb/srcbuild, @plotdb/block, jsdom ) are not here - see `watch` below.
require! <[@plotdb/srcbuild/dist/view/pug]>
# `config.from` below requires a `.ls` file, which only works once livescript is
# registered. it used to arrive as a side effect of the line above ( via
# srcbuild's ext/pug ); required here so that moving those requires around
# cannot silently break loading the config.
require! <[livescript]>
require! <[./error-handler ./redis-node ./mail-queue ./i18n ./aux ./session ./db/postgresql ./localctl ./cf-challenge-mock ./ipguard]>
require! <[@servebase/auth @servebase/consent @servebase/captcha @servebase/config]>

libdir = path.dirname fs.realpathSync(__filename.replace(/\(js\)$/,''))
rootdir = path.join(libdir, '../..')
extdir = path.join(libdir, '..', \ext)
routes = fs.readdir-sync path.join(libdir, '..')
  .filter -> !(it in <[engine README.md ext]>)
  .map -> path.join(libdir, '..', it)
  .filter -> fs.exists-sync path.join(it, 'index.js') or fs.exists-sync path.join(it, 'index.ls')
  .map -> require it

exts = if !(fs.exists-sync(path.join(extdir, 'index.js')) or fs.exists-sync(path.join(extdir, 'index.ls'))) => null
else require extdir

argv = yargs
  .option \config-name, do
    alias: \c
    description: "config file name. `secret` if omitted. for accessing `config/private/[config].ls`"
    type: \string
  .option \home, do
    description: "project home directory. identity hint for ps / process.title"
    type: \string
  .option \build, do
    description: "build the frontend once and exit, without starting the server. exits nonzero if anything failed"
    type: \boolean
  .help \help
  .alias \help, \h
  .check (argv, options) -> return true
  .argv
cfg-name = argv.c
process.title = "servebase:#{path.basename(argv.home or process.cwd!)}"
try
  # requiring a livescript file is only possible if `livescript` is imported,
  # which is what the explicit require at the top of this file is for.
  secret = config.from "private/#{cfg-name or \secret}"
catch e
  console.log "failed to load config file `config/private/#{cfg-name or 'secret'}`.".red
  console.log "if this file doesn't exist, you should add one. check config/private/demo.ls for reference"
  console.log "error message: ", e.toString!
  process.exit -1

# config overrides, deep merged over the config above in this order. objects merge key by key;
# anything else ( arrays included ) replaces. both are gitignored, and each one applied is
# announced on start so a forgotten override can't pass unnoticed.
#  - `config/private/<config>.local.ls`: a person's own override. may hold secrets, like
#    the config itself.
#  - `config/dev/<config>.ls`: development / testing override, e.g. `captcha: enabled: false`.
#    no secrets here: unlike `private`, this is where coding agents may read and write.
#    never applied in production.
override = do
  merge: (a, b) ->
    for k,v of b =>
      a[k] = if v and typeof(v) == \object and !Array.isArray(v) and
      a[k] and typeof(a[k]) == \object and !Array.isArray(a[k]) => override.merge(a[k], v) else v
    a
  exists: (n) -> <[.ls .js]>.some -> fs.exists-sync path.join(rootdir, \config, "#n#it")
  apply: (n) ->
    try
      secret := override.merge secret, config.from(n)
    catch e
      console.log "failed to load config override `config/#n`: #{e.toString!}".red
      process.exit -1
    console.log "[config] override applied: config/#n".yellow
override-name = cfg-name or \secret
if override.exists("private/#override-name.local") => override.apply "private/#override-name.local"
if override.exists("dev/#override-name") =>
  if process.env.NODE_ENV == \production =>
    console.log "[config] override skipped in production: config/dev/#override-name".yellow
  else override.apply "dev/#override-name"
if secret.sitename => process.title += ":#{secret.sitename}"

with-default = (cfg = {}, defcfg = {}) ->
  defcfg = JSON.parse JSON.stringify defcfg
  _ = (cfg, defcfg) ->
    for k,v of defcfg =>
      if !(cfg[k]?) => cfg[k] = v
      else if typeof(cfg[k]) == \object and typeof(v) == \object => with-default(cfg[k], defcfg[k])
    return cfg
  return _ cfg, defcfg

default-config = do
  limit: '10mb'
  port: 3000
  session: max-age: 365 * 86400 * 1000

backend = (opt = {}) ->
  @opt = opt
  @ <<< do
    mode: process.env.NODE_ENV # 'production' or other
    production: process.env.NODE_ENV == \production
    version: 'na' # current software version.
    cachestamp: new Date!getTime! # timestamp hint for cache. by default server startup time
    cfg-name: opt.cfg-name or \secret # private config in use. reported by localctl `/info`.
    start-time: new Date!getTime! # for uptime reporting. see ./localctl.ls
    middleware: {} # middleware that are dynamically created with certain config, such as csurf, etc
    config: with-default(opt.config, default-config) # backend configuration
    feroot: if opt.config.base => "frontend/#{opt.config.base}" else 'frontend/base'
    root: rootdir
    base: opt.config.base or 'base'
    server: null     # http.Server object, either created by express or from other lib
    app: null        # express application
    log: null        # obj for logging, in pino / winston interface
    mail-queue: null # mail queue for sending email
    auth: null       # auth related APIs, from @servebase/auth
    route: {}        # all default routes
    store: {}        # redis like data store, with get / set function
    session: {}      # session manipulate object
    mod: null        # reserved for developer to extend backend.
  log-level = @config.{}log.level or (if @production => \info else \debug)
  if !(log-level in <[silent trace debug info warn error fatal]>) =>
    throw new Error("pino log level incorrect. please fix secret.ls: log.level")
  @log = pino level: log-level, base: null
  @

backend <<< do
  create: (opt = {}) ->
    b = new backend opt
    b.start!then -> return b
  build: (opt = {}) -> (new backend opt).build-once!

backend.prototype = Object.create(Object.prototype) <<< do
  listen: ->
    p = new Promise (res, rej) ~>
      if !@server => @server = @app.listen @config.port, ((e) ~> if e => rej e else res @server)
      else @server.listen @config.port, ((e) -> if e => rej e else res @server)
    p.then (server) ~> @localctl.init!then -> server

  # on-stop(fn): run `fn` on SIGTERM, after new connections stop. for connections that never
  # end by themselves ( websocket ), which would otherwise hold the stop until the timeout
  on-stop: (fn) -> @[]_on-stop.push fn

  # SIGTERM ( `npm stop` ): take no new connections, answer the requests in flight, then exit
  # ( up to `config.shutdown-timeout` seconds ). SIGINT still exits at once. see infrastructure.md -> Stopping
  stop-on-term: ->
    stopping = false
    process.on \SIGTERM, ~>
      if stopping => return
      stopping := true
      timeout = (@config.shutdown-timeout or 10)
      @log-server.info "SIGTERM: no new connections; waiting up to #{timeout}s for requests in flight".yellow
      # idle keep-alive connections would hold `close` open ( node >= 18.2 )
      idle = set-interval (~> if @server.close-idle-connections => @server.close-idle-connections!), 500
      @server.close ~>
        @log-server.info "all requests answered, exiting".green
        process.exit 0
      for fn in (@_on-stop or []) =>
        try fn! catch err => @log-server.warn {err}, "on-stop handler failed"
      set-timeout (~>
        @log-server.warn "requests still running after #{timeout}s, exiting anyway".red
        process.exit 0
      ), timeout * 1000

  watch: ({logger, i18n}) ->
    @version = 'na'
    update-version = ~>
      @version = ((fs.read-file-sync it .toString!) or "rand-#{Math.random!toString(36).substring(2)}").trim!
      logger.info "Deploy Repo version #{@version}"
    # awaitWriteFinish: we experience empty .version file with no further event fired ever.
    # consider .version should not be empty, it may caused by a delay between file update.
    # so we add this option trying to see if this can be resolved.
    chokidar.watch <[.version]>, awaitWriteFinish: {stabilityThreshold: 2000, pollInterval: 500}
      .on \add, update-version
      .on \change, update-version

    if !(@config.build and @config.build.enabled) => return

    # the builder's dependencies are required here rather than at the top of the
    # file. they are a third of the time it takes to reach `listen` ( jsdom alone
    # is ~450ms of it ), they are of no use to a server that only serves, and a
    # server with build disabled - production, normally - should not pay for
    # them at all. `watch` runs after `listen`, so what is left is off the path
    # to answering the first request.
    srcbuild = require "@plotdb/srcbuild"

    if @config.build.{}block.manager =>
      mgr = require path.join(rootdir, @config.build.block.manager)
    else
      # for @plotdb/block in node context. jsdom is required in this branch only:
      # a project that names its own block manager above never needs a fake DOM.
      # `url` gives the window a real origin, otherwise localStorage throws SecurityError
      # when a bundled block uses it ( e.g. @servebase/consent in the auth block ).
      block = require "@plotdb/block"
      jsdom = require "jsdom"
      # `runScripts: 'outside-only'` makes `window.eval` run inside the window - rescope uses it to
      # run libraries while bundling. without it the code runs in node's global, where `window` is
      # undefined ( e.g. ldcolor's `window.ldcolor = ...` ) and rescope sees no exports. scripts in
      # the page itself still don't run.
      dom = new jsdom.JSDOM "<!DOCTYPE html><html><body></body></html>", {url: "http://localhost/", run-scripts: \outside-only}
      win = dom.window
      # jsdom has no ResizeObserver, which @plotdb/chart uses on load. bundling observes nothing,
      # so every window ( including rescope's iframes ) gets an empty one.
      stub = "window.ResizeObserver = class { observe () {} unobserve () {} disconnect () {} }"
      win.eval stub
      cw = Object.getOwnPropertyDescriptor win.HTMLIFrameElement.prototype, \contentWindow
      Object.defineProperty win.HTMLIFrameElement.prototype, \contentWindow, {} <<< cw <<< get: ->
        w = cw.get.call @
        if w and !w.ResizeObserver => w.eval stub
        w
      block.env win
      fallback = {}
      mgr = ({base}) ->
        new block.manager registry: (d) ->
          path = d.path or if d.type == \block => \index.html
          else if d.type == \js => \index.min.js
          else \index.min.css
          # project-local blocks, see backend/base/manager.ls
          if d.ns == \local => return base + "/static/modules/block/#{d.name}/#path"
          # fedep installs only `<version>` and `main`. a version range ( e.g. `^0.2.2` extended by
          # a makechart chart ) or a version not installed has no folder; use `main`, the installed one.
          v = d.version or \main
          if !fs.exists-sync(base + "/static/assets/lib/#{d.name}/#v") =>
            if !fallback["#{d.name}@#v"] =>
              fallback["#{d.name}@#v"] = true
              logger.warn "[build] #{d.name}@#v not found in static/assets/lib, use main instead"
            v = \main
          return base + "/static/assets/lib/#{d.name}/#v/#path"

    @srcbuild = srcbuild.lsp((@config.build or {}) <<< {
      logger, i18n,
      base: Array.from(new Set([@feroot] ++ (@config.srcbuild or [])))
      # in view engine below, we provide `domain` and `sysinfo` in `settings` for pug context
      # however, both are not suitable for static files since this may lead to
      # mix up of dev and production domains and inconsistent versions.
      # thus we remove it for now.
      pug:
        locals: {}
        build-intl: (
          if @config.i18n.build-intl? => @config.i18n.build-intl
          else if @config.i18n.enabled? => @config.i18n.enabled
          else true
        )
      bundle: {configFile: 'bundle.json', relative-path: true, manager: mgr}
      asset: ({srcdir: 'src/pug', desdir: 'static'} <<< if @config.build.asset?ext => {ext: that} else {})
    })

  init-i18n: ->
    i18n-enabled = @config.i18n and (@config.i18n.enabled or !(@config.i18n.enabled?))
    @config.{}i18n.enabled = i18n-enabled
    i18n.apply @, [@config.i18n] .then ~> @i18n = it

  # `--build`: what `watch` builds on start, built once, then exit - for a deploy that
  # builds locally and ships `static` / `.view` / `manifest.json` ( see tool/base/deploy ).
  # same config and same builder setup as the server, so the result matches what a running
  # dev server would have produced. builds regardless of `config.build.enabled`: asking
  # for it is the point. srcbuild only logs a failed build and carries on, so failures are
  # counted off the logger and turned into a nonzero exit.
  build-once: ->
    failed = 0
    log = @log.child {module: \build}
    counted = Object.create log
    counted <<< error: (...args) -> failed++; log.error.apply log, args
    @log-i18n = @log.child {module: \i18n}
    t1 = Date.now!
    @init-i18n!
      .then ~>
        @config.{}build.enabled = true
        @watch {logger: counted, i18n: @i18n}
        @srcbuild.ready
      .then ~>
        for a in @srcbuild.adapters => for f in Array.from(a.failed or []) =>
          failed++
          log.error "#f failed to build"
        t = ((Date.now! - t1) / 1000).toFixed(1)
        if failed =>
          log.error "build finished with #failed error(s) in #{t}s".red
          process.exit 1
        log.info "build finished in #{t}s".green
        process.exit 0
      .catch (err) ->
        log.error {err}, "build failed".red
        process.exit 1

  prepare: (opt={}) ->
    Promise.resolve!
      .then ~>
        @log-security = @log.child {module: \security}
        @log-error = @log.child {module: \error}
        @log-server = @log.child {module: \server}
        @log-build = @log.child {module: \build}
        @log-mail = @log.child {module: \mail}
        @log-i18n = @log.child {module: \i18n}

        process.on \uncaughtException, (err, origin) ~>
          @log-server.error {err}, "uncaught exception ocurred, outside express routes".red
          @log-server.error "terminate process to reset server status".red
          process.exit -1
        process.on \unhandledRejection, (err) ~>
          @log-server.error {err}, "unhandled rejection ocurred".red
          @log-server.error "terminate process to reset server status".red
          process.exit -1

        @init-i18n!
      .then ~>
        if @config.mail =>
          @mail-queue = new mail-queue({
            logger: @log-mail, base: @config.base, i18n: @i18n
          } <<< (@config.mail or {}) <<< {
            sitename: @config.sitename
            domain: @config.domain
          })
      .then ~>
        if !(@config.redis and @config.redis.enabled) => return
        @log-server.info "initialize redis connection ...".cyan
        @store = new redis-node @config.redis{url}
        @store.init!
      .then ~>
        query-only = if (opt.db or {}).query-only? => (opt.db or {}).query-only else true
        @db = new postgresql @, {query-only}
        @session = new session @
        @

  start: ->
    @prepare {db: query-only: false}
      .then ~>
        @app = app = express!
        @log-server.info "initializing backend in #{app.get \env} mode".cyan

        app.disable \x-powered-by # Dont show server detail
        app.set 'trust proxy', aux.trust-proxy # So we can trust sth like ip from X-Forwarded-*
        # 可信的 client ip, 算一次存在 `req.client-ip` ( see aux.client-ip )
        app.use (req, res, next) -> aux.client-ip req; next!
        @ipguard = ipguard @

        # CSP  - default in nginx but can be overwritten in api server.
        # CORS - only needed if we need this

        app.use pino-http do
          useLevel: (if @production => \info else \debug)
          logger: @log.child({module: \route})
          auto-logging: (!@production)

        app.use cookie-parser!
        # dev only: simulate cloudflare challenge for testing turnstile pre-clearance.
        cf-challenge-mock @

        app.use body-parser.json do
          limit: @config.limit
          # sometimes service such as github webhook access to `req.body` and expect it to be in raw format.
          # these services usually provide additional headers, like `x-hub-signature` for hmac digest in github.
          # following below pattern to add additional case ( e.g., x-line-signature ) as needed.
          verify: (req, res, buf, encoding) ->
            if req.headers["x-hub-signature"] => req.raw-body = buf.toString!
        app.use body-parser.urlencoded extended: true, limit: @config.limit

        # make pug cache compiled function so we don't have to compile pug file each time
        # should be enabled by default for production server.
        # TODO invalidate cache after view updated
        if app.get(\env) != \development => app.enable 'view cache'

        app.use i18next-http-middleware.handle @i18n, {ignoreRoutes: <[]>}
        @middleware.captcha = new captcha(@config.captcha).middleware

        # also, we precompile all view pug into .view folder, which can be used by our custom pug view engine.
        app.engine 'pug', pug({
          logger: @log.child({module: \view})
          i18n: @i18n
          viewdir: '.view'
          srcdir: 'src/pug'
          desdir: 'static'
          base: @feroot
          # a getter, not an instance: `@watch` runs after this, so the content-hash
          # store does not exist yet. without it the view engine falls back to reading
          # the manifest off disk, which works but re-reads on every rebuild.
          store: ~> @srcbuild?.stores?.0
        })
        app.set 'domain', @config.domain
        if (c = @config.client) =>
          @config.client = if typeof(c) == \string => require(path.join(rootdir, c))(@)
          else if typeof(c) == \object and typeof(c.module) == \string =>
            require(path.join(rootdir, c.module))(@)
          else if typeof(c) == \object => c else {}
          app.set 'client', @config.client
        app.set 'sysinfo', ~> @{version, cachestamp}
        app.set 'view engine', 'pug'
        app.set 'views', path.join(__dirname, '../..', @feroot, 'src/pug')
        app.locals.basedir = app.get \views

        @route.app = aux.routecatch app
        @route.extapi = aux.routecatch express.Router {mergeParams: true}
        @route.extapp = aux.routecatch express.Router {mergeParams: true}
        @route.api = aux.routecatch express.Router {mergeParams: true}
        @route.auth = aux.routecatch express.Router {mergeParams: true}
        @route.consent = aux.routecatch express.Router {mergeParams: true}

        # local control channel ( unix domain socket, see ./localctl.ls ).
        # sets up `@route.localctl` for modules to register handlers.
        @localctl = localctl @

        # health check endpoint
        app.get "/d/health", (req, res) -> res.json {}

        # cookie-free zone: root-level router for cacheable resources
        # ( e.g. @plotdb/registry assets ) that must never carry per-user semantics.
        # mounted before `auth` below, so session middleware never runs and
        # no Set-Cookie is attached - otherwise nginx proxy_cache would refuse
        # to cache these responses. routes mounted here must stay session-free.
        @route.public = aux.routecatch express.Router {mergeParams: true}
        app.use \/, @route.public

        # ext related APIs used to be after `auth @` (which enables session)
        # however, cookie setting other than `{SameSite: 'none', Secure: true}`
        # won't make session work correctly because `connect.sid` can't be set.
        # thus, we have to put `ext` before `auth` to prevent user from losing session.
        app.use \/extapi/, @route.extapi
        app.use \/ext/, @route.extapp
        if exts => exts @ # External API without extapi prefix. should be rarely used.

        # Authentication
        @auth = auth @  # Authenticate. must before any router ( e.g., /api )

        # CSRF Protection. must after session
        # @plotdb/csurf ( fork of the archived csurf ) creates the secret only when req.csrfToken!
        # is first called ( e.g. /api/auth/info ), so requests that never ask for a token don't
        # write the session and `saveUninitialized: false` holds ( see @servebase/auth ).
        # an unsafe method without a secret fails with EBADCSRFTOKEN -> lderror 1005 ( error-handler ).
        # token is read only from body `_csrf` ( forms, sendBeacon ) and the X-CSRF-Token header -
        # not the query string, where it would leak into logs, history and Referer. so body-parser
        # must stay before this.
        app.use @middleware.csrf = csurf value: (req) ->
          (req.body and req.body._csrf) or req.headers['x-csrf-token']

        # request context ( 目前是給 ipguard 取 ip 用 ). 放在 session / body-parser 之後:
        # 它們的 callback 來自更早建立的 socket, 在那之前掛會讓 context 在途中斷掉.
        app.use ipguard.context.middleware

        app.use \/api, @route.api
        # note that some route may be hardcoded directly by `auth(...)`.
        # we have to patch `@servebase/auth/lib` if we need to change auth api entry point
        app.use \/api/auth, @route.auth
        app.use \/api/consent, @route.consent

        consent @

        routes.map ~> it @ # APIs

        app.use \/, express.static(path.join __dirname, '../..', @feroot, 'static') # static file fallback
        app.use (req, res, next) ~> next new lderror(404) # nothing match - 404
        app.use error-handler(@) # error handler

        @listen!
      .then ~>
        @log-server.info "listening on port #{@server.address!port}".cyan
        @stop-on-term!
        @watch {logger: @log-build, i18n: @i18n}
        @
      .catch (err) ~>
        try
          @log-server.error {err}, "failed to start server. ".red
        catch e
          console.log "log failed: ".red, e
          console.log "original error - failed to start server: ".red, err
        process.exit -1

  lngs: (req) ->
    fallback = (@config.i18n or {}).fallback-lng
    supported = (@config.i18n or {}).lng or null
    lngs = if req => accepts(req).languages! else []
    lngs = ([if req and req.cookies => req.cookies["lng"] else null] ++ (lngs or []) ++ [fallback]).filter(->it)
    if supported => lngs = lngs.filter -> it in supported
    hash = {}
    ret = []
    for lng in lngs =>
      if hash[lng] => continue
      hash[lng] = true
      ret.push lng
      lng = lng.split(\-).0
      if hash[lng] => continue
      hash[lng] = true
      ret.push lng
    ret = ret.filter -> !!/[a-zA-Z-]+/.exec(it)
    return ret

# deprecate lng for better semantics, but keep it for now for backward compatibility
backend.prototype.lng = backend.prototype.lngs

if require.main == module =>
  if argv.build => backend.build {config: secret, cfg-name: cfg-name or \secret}
  else backend.create {config: secret, cfg-name: cfg-name or \secret}

module.exports = backend
