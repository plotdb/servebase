<-(->it.apply {}) _
lc = {}

# get global object.
# - Sometimes we may access global data before it's available.
#   wrap it with proxise so all callers can wait for init fetch event to finish.
# - put it here so it can't be resolved by user from dev console.
#   user can still modify auth object so we actually can't prevent users from altering this module.
get-global = proxise (a) ->
  if lc.global => return Promise.resolve lc.global
  else if lc.fetching => return
  if a => a.fetch!

auth = (opt={}) ->
  @_ldcvmgr = opt.ldcvmgr
  @_manager = opt.manager
  @timeout = {loader: 1000, failed: 10000}
  @evt-handler = {}
  # build the authpanel once. shared by `ui.authpanel` and `preload`, so a second call
  # while the first is still loading doesn't create another panel.
  @_authpanel-prepare = ~>
    if @_authpanel => return Promise.resolve @_authpanel
    if @_authpanel-p => return that
    bid = (opt.authpanel or {name: "@servebase/auth"})
    # with `bundle`, register the panel and its dependencies from one file first.
    # failing that, `from` below still loads them one by one.
    deb = if !opt.bundle => Promise.resolve!
    else
      @_manager.debundle {url: opt.bundle}
        .catch (e) -> console.warn "[@servebase/auth] debundle #{opt.bundle} failed, load authpanel without it", e
    @_authpanel-p = deb
      .then ~> @_manager.from bid, {autoTransform: \i18n, root: document.body, data: {auth: @, zmgr: opt.zmgr}}
      .then (p) ~> @_authpanel = p.interface
      .catch (e) ~>
        @_authpanel-p = null
        Promise.reject e
  @ui = do
    loader: opt.loader or {on: ->, off: ->, cancel: ->}
    authpanel: (tgl, o = {}) ~>
      if @_authpanel => return @_authpanel tgl, o
      @ui.loader.on 350
      @_authpanel-prepare!
        .finally ~> @ui.loader.off!
        .then (i) ~> i tgl, o
    timeout: -> new Promise (res, rej) -> # do nothing

  if !@_api-root => @_api-root = opt.api or "/api/auth"
  if @_api-root[* - 1] != \/ => @_api-root += \/
  if !opt.init-fetch? or opt.init-fetch => @fetch!
  @

auth.prototype = Object.create(Object.prototype) <<< do
  on: (n, cb) -> (if Array.isArray(n) => n else [n]).map (n) ~> @evt-handler.[][n].push cb
  fire: (n, ...v) -> for cb in (@evt-handler[n] or []) => cb.apply @, v
  inject: -> {} # TBD. may need to be customizable
  api-root: -> return @_api-root
  set-ui: -> @ui <<< (it or {}) # TBD. seems not needed anymore.
  logout: ->
    @ui.loader.on!
    ld$.fetch "#{@api-root!}logout", {method: \post}, {}
      .then ~> @fetch {renew: true}
      .finally ~> @ui.loader.off!
      .then ~>
        # even if `@fetch` fires `update` event,
        # we still fire `logout here to indicate this is an intentional logout.
        @fire \logout
      .catch (e) ~> @fire \error, e
  reset: ->
    @ui.loader.on!
    auth.reset!

  # 改密碼的視窗只開一個: 登入後 ( see base-imp ) 與 fetch 拿到 passwordShouldRenew ( 重新整理 ) 都走這裡.
  # 要強制改密碼時, 後端在改完前對 /api/auth 以外的 api 都回 1054.
  renew-password: (type = \force) ->
    if lc.renewing => return that
    if !@_ldcvmgr => return Promise.resolve!
    lc.renewing = @_ldcvmgr.get {name: "@servebase/auth", path: "passwd-renew"}, {type}
      .finally -> lc.renewing = null

  # ensure user is authed. shorthand and for readbility for auth.get({authed-only:true})
  ensure: (opt = {}) -> @get(opt <<< {authed-only: true})

  # for retrieving global object in local.
  get: (opt = {authed-only: false}) ->
    get-global @
      .then (g = {}) ~>
        if !opt.authed-only => return g
        # @ui.authpanel may be overwritten and incorrectly return sth other than g
        # thus we fetch it again.
        return if g.user.key => g
        else @ui.authpanel(true, opt).then -> get-global @
      .then (g = {}) ->
        if opt.authed-only and !g.{}user.key => return Promise.reject(new lderror(1000))
        return g

  # for retrieving global object from server ( or cookie ). this won't trigger sign up ui.
  fetch: (opt = {renew: true}) ->
    lc.fetching = true
    # if d/global response later then 1000ms, popup a loader
    @ui.loader.on @timeout.loader
    # if it took too long to respond, just hint user about possibly server issue
    @watchdog = debounce(@timeout.failed, ~>
      @ui.loader.off!
      @ui.timeout!
        .then ~> @ui.loader.on!
        .then -> debounce 10000
        .then ~> @fetch!
    )!

    # TODO phasing out cookie-based session info
    # disabled outright rather than left to depend on `opt.renew` never being false.
    # the writer side is still there - see /api/auth/info in this module's lib/index.ls
    use-cookie = false

    # `renew: false` currently has no effect: the data is still fetched from the
    # server. serving a cached copy is not ruled out for the future, but the cookie
    # it used to come from is on its way out and nothing has replaced it yet, so
    # what renew:false should mean is undefined for now.
    if !opt.renew =>
      console.warn "[@servebase/auth] fetch: renew:false currently has no effect - data is still fetched from the server. avoid it until the behaviour is defined again"

    # if we don't force renew and there is a cache in cookie
    # otherwise we fetch data from server
    ret = if use-cookie and !opt.renew and /global=/.exec(document.cookie) =>
      document.cookie
        .split \;
        .map -> /^global=(.+)/.exec(it.trim!)
        .filter -> it
        .0
    else null

    promise = if ret => Promise.resolve JSON.parse(decodeURIComponent(ret.1))
    else ld$.fetch "#{@api-root!}info", {}, {type: \json}
    promise
      .finally (g) ~>
        @watchdog.cancel!
        @ui.loader.cancel!
        @ui.loader.off!
      .then (g) ~>
        lc.fetching = false
        ld$.fetch.{}headers['X-CSRF-Token'] = g.csrfToken
        g.ext = @inject(g) or {}
        get-global.resolve JSON.parse(JSON.stringify(lc.global = g))
        try
          @fire \update, lc.global
        catch e
          # error after data fetched. prompt, but still return global
          @fire \error, e; console.log e
        # 不等視窗關掉: passwd-renew 自己也會呼叫 fetch
        if g.password-should-renew == \force =>
          @renew-password \force .catch (e) ~> @fire \error, e
        return lc.global

      .catch (e) ~>
        if lderror.id(e) == 1029 => return Promise.reject e
        e <<< {name: \lderror, id: 1007}
        @fire \error, e
        console.log "server down: ", e
        # since server is down and we have handled it here,
        # we simply return a promise that won't be resolved
        # to stop further progress of current code.
        new Promise (res, rej) ->

  prompt: (o) -> @ui.authpanel true, o
  # build the authpanel without showing it, so a later prompt opens without waiting.
  # no loader: nothing is shown. skipped when logged in, since the panel isn't needed and
  # building it may run things meant for a real prompt ( e.g. consent ensure ).
  # when to call it ( idle, hover ) is up to the project.
  preload: ->
    if @_authpanel => return Promise.resolve!
    @get!
      .then (g = {}) ~> if !g.{}user.key => @_authpanel-prepare!
      .then -> return
  oauth: ({name, invite-token}) ->
    @get!
      .then (g = {}) ~>
        if g.{}user.key => return g
        # before oauth login
        @oauth.window = window.open '', '_blank', 'height=640,width=560'
        try
          @oauth.window.opener = null
          @oauth.window.name = 'oauth-login'
        catch e => return Promise.reject(e)
        @oauth.form = form = ld$.create name: \div
        form.innerHTML = """
        <form target="oauth-login" action="#{@api-root!}#name/" method="post">
          <input type="hidden" name="_csrf" value="#{g.csrf-token}"/>
        </form>"""
        # invite token 可能是管理員自訂的字串 ( 中文、空白、符號 ), 用 .value 設定, 送出時才不會被編碼或插入 html
        if invite-token =>
          input = ld$.create name: \input, attr: {type: \hidden, name: \inviteToken}
          input.value = invite-token
          ld$.find(form, 'form', 0).appendChild input
        document.body.appendChild form
        window.oauth-login = login = proxise(-> ld$.find(form, 'form', 0).submit!)
        # popup 的 opener 在上面被設成 null, nginx 也有 COOP, popup 碰不到這個頁面;
        # 改由 oauth-done / mfa-required 透過 BroadcastChannel 通知 ( 同網域即可 )
        if @oauth.channel => @oauth.channel.close!
        if BroadcastChannel? =>
          @oauth.channel = new BroadcastChannel \@servebase/auth/oauth
          @oauth.channel.onmessage = ({data}) -> if data == \done => login.resolve!
        login!then ~> @fetch {renew: true}
      .finally ~>
        if @oauth.channel => @oauth.channel.close!; @oauth.channel = null
        if !(@oauth.form and @oauth.form.parentNode) => return
        @oauth.form.parentNode.removeChild @oauth.form
      .then (g = {}) -> if !g.{}user.key => Promise.reject new lderror(1000) else return g
      .catch (e) ~> @fire \error, e; return Promise.reject(e)

  ensure-verified: ->
    (g) <~ @fetch {renew: true} .then _
    if ((g.user or {}).verified or {}).date => return \done
    @_ldcvmgr.get({name: \@servebase/auth, path: \ensure-verified})

# auth issue may lead to uninitialized auth.
# in this case, we have to call `auth.reset` so we don't have to pend on a never-inited auth obj.
auth.reset = -> window.location.href = "/auth/reset"

if module? => module.exports = auth
else if window? => window.auth = auth
