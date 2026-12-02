require! <[lderror jsonwebtoken @plotdb/express-session passport passport-local]>
require! <[passport-facebook]>
require! <[passport-google-oauth20]>
require! <[passport-line-auth]>
require! <[@servebase/backend/aux @servebase/backend/throttle ./passwd ./mail ./activate]>
make-log = require \./log

(backend) <- ((f) -> module.exports = -> f.call {}, it) _
{db,app,config,route,session} = backend
log = make-log backend

captcha = Object.fromEntries [[k,v] for k,v of config.captcha].map ->
  if it.0 == \enabled => [it.0, it.1] else [it.0, it.1{sitekey, enabled}]
providers = config.auth.providers or config.auth
# 第三方登入: 只認支援的 provider. 沒有 `providers` 時 `config.auth` 本身就是 provider 清單, 裡面還有其它設定 ( pepper, mfa ... ) ,
# 不能每個 key 都當 provider, 不然面板會顯示「或使用下列登入」但下面沒有按鈕. 沒寫 `enabled` 視為啟用.
oauth-names = <[google facebook line]>
oauth-enabled = (name) -> !!providers[name] and (!(providers[name].enabled?) or !!providers[name].enabled)
oauth = Object.fromEntries(
  oauth-names.filter(-> providers[it]).map -> [it, {enabled: oauth-enabled(it)}]
)
policy = {}
if backend.config.{}policy.{}login.accept-signup? =>
  policy.{}login.accept-signup = backend.config.policy.login.accept-signup

limit-session-amount = false

# 要先改密碼才能用系統 ( 管理員建帳號或重設密碼 ). `config.authinfo.renewpw` 是舊的位置 ( migrate/003.sql 已搬到 system )
renewpw = (u) -> !!(u?system?renewpw or u?config?authinfo?renewpw)

# the last step of every login: log the user in, and tell frontend whether the password should be renewed.
# with 2FA this runs only after the second factor passes ( see ./mfa ), so call it
# only after `@mfa.gate` has said no second factor is needed.
login-done = ({req, user}) ->
  p = new Promise (res, rej) -> req.login user, (e) -> if e => rej e else res!
  p
    .then -> db.user-store.password-due {user}
    .then (span) ->
      payload = {}
      # TODO we can add a policy to force update
      if span > 0 => payload <<< {password-due: span, password-should-renew: \suggest}
      # 重新整理也跳不過: 改完密碼前 /api 會回 1054, global 也會帶 passwordShouldRenew ( see below )
      if renewpw user => payload.password-should-renew = \force
      log req, \login, {method: user.method}
      payload

@mfa = mfa = (require \./mfa) backend, {login: login-done}
if @mfa.enabled => policy.mfa = {enabled: true}

normalize = ({key, username}) ->
  username = "#{username or ''}".trim!toLowerCase! or null
  key = if isNaN(+key) or !key => null else (+key or null)
  if !(key or username) => return lderror.reject 400
  return {key, username}

@user =
  set-verified: ({req, key, username, verified = true}) ->
    # Note: caller (usually admin) cannot update his own verified state,
    # because session write back, unless we accept `req` and pass to session.sync
    {key, username} = normalize {key, username}
    params = [
      if verified => JSON.stringify({date: Date.now!}) else null
      key, username
    ]
    (r={}) <- db.query """
    update users set verified = $1
    where (key = $2 or $2 is null) and (username = $3 or $3 is null)
    returning key
    """, params .then _
    if !(ret = r.[]rows.0) or !ret.key => return lderror.reject 404
    session.sync {req, user: ret.key}

  delete: ({key, username}) ->
    # TODO adopt `set-verify` style to simplify query
    if !(key or username) => return lderror.reject 400
    if username => username = "#username".trim!toLowerCase!
    (r={}) <- db.query """
    select username,key from users
    where deleted is not true and
    #{if key => 'key = $1' else 'username = $1'}
    """, [if key => key else username] .then _
    if !(u = r.[]rows.0) => return lderror.reject 404
    <- session.delete {user: u.key} .then _
    <- mfa.reset {key: u.key} .then _
    db.query """
    update users
    set (username,displayname,method,password,deleted)
    = ($2, $3, 'local', '', true)
    where key = $1
    """, [u.key, "deleted(#{u.username})/#{u.key}", "(deleted user #{u.key})"]

get-user = ({username, password, method, detail, create, invite-token, cb, req}) ->
  db.user-store.get {username, password, method, detail, create, invite-token}
    .then (user) !->
      db.query "select count(ip) from session where owner = $1 group by ip", [user.key]
        .then (r={}) ->
          # by default disabled - session amount limitation
          if limit-session-amount and ((r.[]rows.0 or {}).count or 1) > 1 => cb lderror(1004), null, {message: ''}
          else cb null, (user <<< {ip: aux.ip(req)})
    .catch (e) ->
      if e => log req, \login-fail, {method, username, eid: lderror.id(e) or 500}
      # `policy.login.fail-reason: false`: 帳號不存在與密碼錯誤都回 1053, 不讓人試出哪些帳號存在
      if lderror.id(e) in [1012 1030 1034] and config.{}policy.{}login.fail-reason == false =>
        return cb lderror(1053), false
      # 1012: permission denied;  1004: quota exceeded(won't hit here?)
      # 1000: user not login; 1034: user not found; 1015: bad param; 1043: token required
      # 1052: account not activated ( see ./activate )
      # TODO we may need to pass error code to frontend for better error message.
      if lderror.id(e) in [1000,1004,1012,1015,1034,1040,1043,1052] => return cb e, false
      console.log e
      cb lderror(500)

strategy = do
  local: (opt) ->
    passport.use new passport-local.Strategy {
      usernameField: \username, passwordField: \password
      passReqToCallback: true
    }, (req, username,password,cb) ~>
      get-user {
        username, password, method: \local, detail: null, create: false, cb, req
        invite-token: req.session.invite-token
      }

  google: (opt) ->
    passport.use new passport-google-oauth20.Strategy(
      do
        clientID: opt.clientID
        clientSecret: opt.clientSecret
        callbackURL: "/api/auth/google/callback"
        passReqToCallback: true
        userProfileURL: 'https://www.googleapis.com/oauth2/v3/userinfo'
        profileFields: ['id', 'displayName', 'link', 'emails']
      , (req, access-token, refresh-token, profile, cb) !->
        if !profile.emails => cb null, false, {}
        else get-user {
          username: profile.emails.0.value, password: null
          method: \google, detail: profile, create: true, cb, req
          invite-token: req.session.invite-token
        }
    )

  facebook: (opt) ->
    passport.use new passport-facebook.Strategy(
      do
        clientID: opt.clientID
        clientSecret: opt.clientSecret
        passReqToCallback: true
        callbackURL: "/api/auth/facebook/callback"
        profileFields: ['id', 'displayName', 'link', 'emails']
      , (req, access-token, refresh-token, profile, cb) !->
        if !profile.emails => cb null, false, {}
        else get-user {
          username: profile.emails.0.value, password: null
          method: \facebook, detail: profile, create: true, cb, req
          invite-token: req.session.invite-token
        }
    )

  line: (opt) ->
    passport.use new passport-line-auth.Strategy(
      do
        channelID: opt.channelID
        channelSecret: opt.channelSecret
        callbackURL: "/api/auth/line/callback"
        scope: <[profile openid email]>
        botPrompt: \normal
        passReqToCallback: true
        prompt: 'consent'
        uiLocales: \zh-TW
      , (req, access-token, refresh-token, params, profile, cb) !->
        try
          ret = jsonwebtoken.verify params.id_token, opt.channelSecret
          if !(ret and ret.email) => throw new Error('')
          get-user {
            username: ret.email, password: null
            method: \line, detail: profile, create: true, cb, req
            invite-token: req.session.invite-token
          }
        catch e
          console.log e
          cb null, false, {}
    )

# =============== USER DATA, VIA AJAX
# Note: jsonp might lead to exploit since jsonp is not protected by CORS.
# * this cant be protected by CSRF, since it provides CSRF token.
# * this must be protected by CORS Policy, otherwise 3rd website can get user info easily.
# * this is passed via cookie too, but cookie won't be set if user doesn't get files served from express.
#   so, for the first time user we still have to do ajax.
#   cookie will be checked in frontend to see if ajax is needed.
# * user could still alter cookie's content, so it's necessary to force ajax call for important action
#   there is no way to prevent user from altering client side content,
#   so if we want to prevent user from editing our code, we have to go backend for the generation.
# this payload has two outlets, sharing one builder so the two can't drift apart:
#  1. GET /api/auth/info - used by purely static pages on boot.
#  2. server rendered pages - embedded into the html with pugutil's +register-global,
#     so booting doesn't need an extra api call.
@global-payload = global-payload = (req) ->
  # not every route goes through csurf ( e.g. ext apis ), so don't assume it's there.
  csrfToken: if req.csrfToken => req.csrfToken! else null
  production: backend.production
  ip: aux.ip(req)
  user: if req.user => req.user{key, config, plan, displayname, verified, username, staff} else {}
  # 重新整理後前端靠這個再跳出改密碼的視窗
  password-should-renew: if renewpw(req.user) => \force else undefined
  captcha: captcha
  oauth: oauth
  policy: policy
  version: backend.version
  cachestamp: backend.cachestamp
  config: backend.config.client or {}

# expose the payload to every render without each call site having to pass it:
# express merges res.locals into the render options, so a server rendered page only
# needs `+register-global()` in its layout ( see @servebase/pugutil ).
#
# exposed as a function rather than a value on purpose. express merges res.locals
# with a for-in copy, so a getter would fire on every render whether or not the page
# actually embeds anything - and we'd have no way to tell the two apart. a function
# is only invoked by the mixin, which gives us exactly one hook for the pages that do
# embed user data:
#
#  * marking the response uncacheable is mandatory here, not hygiene. the html now
#    carries a csrfToken and the user's own data; a shared cache would hand it to
#    another user, and a browser cache would replay a stale plan / login state after
#    the user changed it elsewhere.
#  * `private` keeps it out of shared caches, `no-cache` forces revalidation on every
#    use. we avoid `no-store` so the browser's back / forward cache still works.
#
# being a function also means the payload is only built for pages that need it, and
# ordering against csurf doesn't matter - by the time a render calls this, csurf has
# long since provided req.csrfToken.
#
# note nothing consumes the embedded copy on the frontend yet - see auth.fetch. the
# mechanism is here and ready, but until the boot flow gains a real notion of
# "look for a local copy first", enabling the mixin costs a page its cacheability
# and buys nothing.
app.use (req, res, next) ->
  res.locals.{}servebase.global = ->
    res.set \cache-control, 'private, no-cache'
    res.set \vary, 'Cookie'
    global-payload req
  next!

route.auth.get \/info, (req, res) ~>
  res.setHeader \content-type, \application/json
  # this response carries a csrfToken and user data, so it must be explicitly
  # marked as uncacheable. without Cache-Control we were relying on whatever each
  # cache layer happens to default to - and those settings ( CDN / proxy ) aren't
  # necessarily ours to control. any layer caching this would hand one user's
  # csrfToken and personal data to another.
  res.setHeader \cache-control, 'no-store'
  res.setHeader \vary, 'Cookie'
  payload = JSON.stringify global-payload req
  # TODO phasing out cookie-based session info
  # the reader side is already disabled - see auth.fetch in this module's src/auth.ls
  res.cookie 'global', payload, { path: '/', secure: true }
  res.send payload

# we check if invite-token when user sign up
inject-invite-token = (req, res, next) ->
  if req.body and (t = req.body.invite-token) => req.session.invite-token = t
  next!

<[local google facebook line]>.for-each (name) ->
  if !providers[name] => return
  # 關掉 ( enabled: false ) 的第三方登入不註冊路由, 避免直接打 /api/auth/<name> 還能登入
  if name in oauth-names and !oauth-enabled(name) => return
  strategy[name](providers[name])
  route.auth
    ..post(
      "/#name", inject-invite-token,
      passport.authenticate(name, {scope: providers[name].scope or <[profile openid email]>})
    )
    ..get "/#name/callback", ((name) -> (req, res, next) ->
      (
        (e,u,i) <- passport.authenticate name, _
        if e => return res.redirect "/auth?oauth-failed&code=#{lderror.id(e)}"
        if !u => return res.redirect \/auth?oauth-failed
        mfa.gate {req, user: u, provider: name}
          .then (ret) ->
            if ret => return res.redirect \/auth?mfa-required
            (e) <- req.logIn u, _
            if e => return next e
            log req, \login, {method: name}
            res.redirect \/auth?oauth-done
          .catch next
      )(req, res, next)
    )(name)

passport.serializeUser (u,done) !->
  db.user-store.serialize u .then (v) !-> done null, v
passport.deserializeUser (v,done) !->
  db.user-store.deserialize v .then (u = {}) !-> done null, u

# prevent dupsessionid which may block user from correctly login.
# see https://github.com/expressjs/session/issues/881
app.use (req, res, next) ->
  c = ((req.headers or {}).cookie or '')
  cs = c.split /;/ .filter -> /^connect.sid=/.exec(it.trim!)
  return if cs.length > 1 => next {code: \SESSIONCORRUPTED} else next!

app.use backend.session.middleware(express-session {
  secret: config.session.secret
  resave: true
  saveUninitialized: false
  store: db.session-store
  proxy: true
  cookie: {
    path: \/
    httpOnly: true
    maxAge: config.session.max-age
    # auto: https ( 經 nginx 時看 X-Forwarded-Proto ) 才加 Secure, 本機 http 開發不受影響
    secure: if config.session.secure? => config.session.secure else \auto
    # lax: 別站的 POST 不帶 session. 第三方登入是 GET 導回, 金流回呼走 /ext ( 不經 session ), 都不受影響
    sameSite: config.session.same-site or \lax
  } <<< (if config.session.include-sub-domain => {domain: ".#{config.domain}"} else {})
})
app.use passport.initialize!
app.use passport.session!

# 要先改密碼: /api/auth 以外的 api 都回 1054. 頁面照常回, 前端看 global 的 passwordShouldRenew 跳出改密碼視窗
app.use (req, res, next) ->
  if !renewpw(req.user) or !/^\/api\//.test(req.path) or /^\/api\/auth\//.test(req.path) => return next!
  next lderror 1054

route.auth
  ..post \/signup, throttle.kit.signup, backend.middleware.captcha, (req, res, next) ~>
    # config skipped here to prevent var shadowing of the global config object
    {username,displayname,password,invite-token} = req.body{username,displayname,password,invite-token}
    if !username or !displayname => return next(lderror 400)
    if "#displayname".length > 64 => return next(lderror 400)
    # users.config 不收用戶自己傳的 ( req.body.config ), 新帳號一律從空的開始
    db.user-store.check-password password
      .then -> db.user-store.create {username, password, invite-token} <<< {
        method: \local, detail: {displayname}, config: {}
      }
      .then (user) ~>
        # here we use the global config object.
        if config.{}policy.{}login.skip-verify => return user
        @mail.verify {req, user}
          .catch (err) ~>
            if lderror.id(err) == 998 => return user
            # only log here so user can continue to login.
            backend.log-mail.error {err}, "send mail verification mail failed (#username)".red
          .then -> user
      .then (user) !->
        log req, \signup, {target: user.key}
        req.login user, (err) !-> if err => next(err) else res.send {}
      .catch (e) !->
        # 1052: 管理員代建、還沒啟用的帳號. 前端提示用戶去收啟用信 ( 或重寄 )
        # 1015: email 格式不對或太長
        if lderror.id(e) in [1004 1014 1015 1031 1040 1043 1052] => return next(e)
        console.error e
        next(lderror 403)
  ..post \/login, throttle.kit.login, backend.middleware.captcha, (req, res, next) ->
    ((err,user,info) <- passport.authenticate \local, _
    if err or !user => return next(err or lderror(1000))
    # with 2FA enabled, reply `{mfa: {methods}}` without logging in. see ./mfa
    mfa.gate {req, user, provider: \local}
      .then (ret) -> if ret => {mfa: ret} else login-done {req, user}
      .then (payload) -> res.send payload
      .catch next
    )(req, res, next)
  ..post \/logout, (req, res) ->
    if req.user => log req, \logout
    req.logout(!-> res.send!)

route.auth.put \/user, aux.signedin, backend.middleware.captcha, (req, res, next) ->
  [displayname, description, title, tags] = [{k,v} for k,v of req.body{displayname, description, title, tags}]
    .filter -> it.v?
    .map -> ("#{it.v or ''}").trim!
  if !displayname => return lderror.reject 400
  db.query "update users set (displayname,description,title,tags) = ($1,$2,$3,$4) where key = $5",
  [displayname, description, title, tags, req.user.key]
    .then -> req.user <<< {displayname, description, title, tags}
    .then -> session.sync {req, user: req.user.key, obj: req.user}
    .then -> res.send!

route.auth.post \/user/delete, aux.signedin, backend.middleware.captcha, (req, res) ~>
  if !(req.user and req.user.key) => return lderror.reject 400
  <- @user.delete {key: req.user.key} .then _
  log req, \user-delete
  <- req.logout _
  res.send!

# identical to `/auth` but if it's more semantic clear.
app.get \/auth/reset, (req, res) ->
  aux.clear-cookie req, res
  <-! req.logout _
  # by rendering instead of redirecting, we can keep the URL as is.
  # in this case a reload after authenticaed will help refresh that page
  # frontend should determine current URL and redirect to landing page if necessary to prevent infinite loop
  res.render "auth/index.pug"

app.post \/api/auth/clear, aux.signedin, backend.middleware.captcha, (req, res) ->
  <- session.delete {user: req.user.key} .then _
  aux.clear-cookie req, res
  <-! req.logout _
  res.send!

# it's better to scope admin operations, so auth/clear should be renamed to auth/admin/clear
# we first deprecate this in favor of /api/auth/admin/clear/:uid below.
app.post \/api/auth/clear/:uid, aux.is-admin, (req, res) ->
  session.delete {user: req.params.uid} .then -> res.send!

# TODO abstract and support key + username
app.post \/api/auth/admin/clear/, aux.is-admin, (req, res) ->
  if !req.body.key => return lderror.reject 400
  session.delete {user: req.body.key} .then -> res.send!

app.post \/api/auth/admin/set-verified, aux.is-admin, (req, res) ~>
  @user.set-verified({
    req,
    key: req.body.key
    username: req.body.username
  } <<< (if req.body.verified? => req.body{verified} else {}))
    .then -> res.send {}

# this must not be guarded by csrf since it's used to recover csrf token.
app.post \/api/auth/reset, (req, res) ->
  aux.clear-cookie req, res
  <-! req.logout _
  res.send!

@activate = activate backend
@passwd = passwd backend, {activate: @activate}
@mail = mail backend
@activate.route!
@passwd.route!
@mail.route!
@mfa.route!

@
