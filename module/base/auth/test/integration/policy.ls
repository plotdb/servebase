# 密碼政策與帳號安全紀錄: 最短長度、不可重用 ( 含忘記密碼重設 )、fail-reason、security log、改密碼清 renewpw. 打真的 postgres.
# 假的部分: mail-queue ( 只記下寄了什麼 ), captcha, session, 登入狀態 ( 直接設 req.user ), security log ( 記下事件 ).
#
#   npm test -- --integration policy
#   ./node_modules/.bin/lsc module/base/auth/test/integration/policy.ls
#
# 需要本機的 postgres ( 連不上就 exit 77 跳過 ), 會自己建一個 scratch db 再丟掉.

require! <[path child_process pg express body-parser lderror]>
{exec-sync} = child_process

DB = \servebase_policy_test
root = path.join __dirname, \.., \.., \.., \.., \..
auth = path.join __dirname, \.., \..
aux = require \@servebase/backend/aux
user-store = require path.join(root, \backend/engine/db/postgresql/user-store.ls)

psql = (args) ->
  try exec-sync "psql #args", {stdio: <[ignore pipe ignore]>, encoding: \utf8}
  catch e => null

failed = 0
ok = (cond, msg) ->
  console.log "  #{if cond => 'ok  ' else 'FAIL'} #msg"
  if !cond => failed := failed + 1
section = -> console.log "\n#it"

setup = ->
  if psql("-d postgres -tAc 'select 1'") == null
    console.log "postgres 連不上, 跳過這支測試."
    process.exit 77
  psql "-d postgres -q -c 'drop database if exists #DB'"
  psql "-d postgres -q -c 'create database #DB'"
  psql "-d #DB -q -f #{path.join root, 'config/base/db/000.init.sql'}"

main = ->
  setup!
  pool = new pg.Pool {database: DB, max: 5}
  db = query: (q, p) -> pool.query q, p
  config =
    domain: \example.test
    policy:
      login: logging: true
      password: track: {count: 3}, check-unused: \renew
  db.user-store = new user-store {db, config}
  mails = []
  events = []
  # 登入狀態: 測試直接指定 req.user
  lc = user: null

  app = express!
  app.use body-parser.json!
  app.use (req, res, next) -> (if lc.user => req.user = lc.user); next!
  backend =
    db: db, config: config, i18n: {t: -> it}
    lngs: -> [\en]
    route: auth: aux.routecatch(express.Router!), app: aux.routecatch(app)
    middleware: captcha: (req, res, next) -> next!
    session: sync: (-> Promise.resolve!), delete: (-> Promise.resolve!)
    log-security: info: (o) -> events.push o
    mail-queue:
      in-blacklist: -> Promise.resolve false
      by-template: (name, email, map) -> mails.push {name, email, token: map.token}; Promise.resolve!
  app.use \/api/auth, backend.route.auth
  passwd = require(path.join auth, \dist/lib/passwd.js)(backend)
  passwd.route!
  app.use (err, req, res, next) -> res.status(400).send {id: lderror.id(err) or err.message}
  server = app.listen 0
  port = server.address!port

  call = (method, url, json) ->
    fetch "http://127.0.0.1:#port#url", {
      method, headers: {'content-type': 'application/json'}
      body: if json => JSON.stringify(json) else undefined
    }
  send = (method, url, json) -> call(method, url, json).then (r) -> r.text!then (t) -> {status: r.status} <<< (try JSON.parse(t) catch e => {})
  login = (password) ->
    db.user-store.get({username: 'a@example.com', password, method: \local}).then(-> true).catch(-> false)
  reset-token = ->>
    await send \POST, \/api/auth/passwd/reset, {email: 'a@example.com'}
    mails[* - 1].token
  last-event = -> events[* - 1] or {}

  run = ->>
    key = (await db.user-store.create {username: 'a@example.com', password: \password000, method: \local}).key

    section "最短長度 ( check-password )"
    e = await db.user-store.check-password(\1234567).catch -> it
    ok lderror.id(e) == 1031, "預設 8 碼, 7 碼回 1031"
    e = await db.user-store.check-password(undefined).catch -> it
    ok lderror.id(e) == 1031, "沒給密碼回 1031 ( 以前註冊會直接爆掉 )"
    e = await db.user-store.check-password(\a * 1025).catch -> it
    ok lderror.id(e) == 1015, "超過 1024 回 1015"
    s = new user-store {db, config: policy: password: min-length: 10}
    e = await s.check-password(\123456789).catch -> it
    ok lderror.id(e) == 1031, "policy.password.min-length 可以調高"

    section "忘記密碼重設"
    token = await reset-token!
    x = await send \POST, "/api/auth/passwd/reset/#token", {password: \short}
    ok x.id == 1031, "太短回 1031 ( 以前不檢查 )"
    x = await send \POST, "/api/auth/passwd/reset/#token", {password: \password000}
    ok x.id == 1036, "check-unused: renew 時, 跟用過的密碼相同回 1036"
    x = await send \POST, "/api/auth/passwd/reset/#token", {password: \password111}
    ok (!x.id and await login(\password111)), "被擋的嘗試沒用掉 token, 換新密碼可以重設"
    ok (last-event!event == \passwd-reset and last-event!target == key), "security log 記 passwd-reset"
    config.policy.password.check-unused = null
    token = await reset-token!
    x = await send \POST, "/api/auth/passwd/reset/#token", {password: \password000}
    ok (!x.id and await login(\password000)), "沒開 check-unused 時可以用舊密碼"
    config.policy.password.check-unused = \renew

    section "忘記密碼: 帳號不存在"
    n = mails.length
    x = await send \POST, \/api/auth/passwd/reset, {email: 'nobody@example.com'}
    ok x.id == 404, "預設回 404"
    config.policy.login.fail-reason = false
    x = await send \POST, \/api/auth/passwd/reset, {email: 'nobody@example.com'}
    ok (x.status == 200 and mails.length == n), "fail-reason: false 時跟寄出一樣回 200, 但沒寄信"
    delete config.policy.login.fail-reason

    section "登入後改密碼"
    await db.query "update users set system = '{\"renewpw\": true}'::jsonb where key = $1", [key]
    lc.user = (await db.query "select * from users where key = $1", [key]).rows.0
    x = await send \PUT, \/api/auth/passwd/, {o: \password000, n: \short, renew: true}
    ok x.id == 1031, "太短回 1031"
    x = await send \PUT, \/api/auth/passwd/, {o: \wrongpassword, n: \password222, renew: true}
    ok (x.id == 1030 and last-event!event == \passwd-change-fail), "舊密碼錯回 1030, security log 記 passwd-change-fail"
    x = await send \PUT, \/api/auth/passwd/, {o: \password000, n: \password111, renew: true}
    ok x.id == 1036, "renew 時不可用近期用過的密碼"
    x = await send \PUT, \/api/auth/passwd/, {o: \password000, n: \password222, renew: true}
    ok (!x.id and await login(\password222)), "改密碼成功"
    ok !lc.user.system.renewpw, "session 的 user 也清掉 renewpw ( 不然 auth 還會擋 api )"
    r = (await db.query "select system from users where key = $1", [key]).rows.0
    ok !r.system.renewpw, "db 清掉 renewpw"
    ok (last-event!event == \passwd-change and last-event!user == key and last-event!ip?), "security log 記 passwd-change, 有 user 與 ip"

    section "security log 開關"
    n = events.length
    config.policy.login.logging = false
    token = await reset-token!
    await send \POST, "/api/auth/passwd/reset/#token", {password: \password333}
    ok events.length == n, "沒開 policy.login.logging 不記"

  run!
    .catch (e) -> console.error "\n測試本身爆炸了:", e; failed := failed + 1
    .then ->
      console.log "\n#{if failed => "#failed 項失敗" else '全部通過'}"
      server.close!
      pool.end!
    .then ->
      psql "-d postgres -q -c 'drop database if exists #DB'"
      process.exit(if failed => 1 else 0)

main!
