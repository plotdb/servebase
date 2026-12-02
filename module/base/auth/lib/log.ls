require! <[@servebase/backend/aux]>

# 帳號安全事件 ( 登入、登出、改密碼、存取被拒… ) 寫進 security log, 開 `policy.login.logging` 才記.
# 每筆都有 event / ip / user ( user key, 沒登入是 null ), 其它欄位由呼叫端給.
# ip 用 `aux.client-ip` ( 不可偽造, 在 Cloudflare 後面需要 nginx realip ), `aux.ip` 只當參考另記為 ip-hint.
(backend) <- ((f) -> module.exports = -> f it) _

(req, event, o = {}) ->
  if !(backend.config?policy?login?logging and backend.log-security) => return
  ip = aux.client-ip(req)
  hint = aux.ip(req)
  backend.log-security.info({event, ip, user: req.user?key or null} <<< (if hint != ip => {ip-hint: hint} else {}) <<< o, "auth #event")
