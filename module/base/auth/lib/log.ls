require! <[@servebase/backend/aux]>

# 帳號安全事件 ( 登入、登出、改密碼、存取被拒… ) 寫進 security log, 開 `policy.login.logging` 才記.
# 每筆都有 event / ip / user ( user key, 沒登入是 null ), 其它欄位由呼叫端給.
(backend) <- ((f) -> module.exports = -> f it) _

(req, event, o = {}) ->
  if !(backend.config?policy?login?logging and backend.log-security) => return
  backend.log-security.info({event, ip: aux.ip(req), user: req.user?key or null} <<< o, "auth #event")
