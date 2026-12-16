require! <[fs path livescript @servebase/config]>

rootdir = path.join(path.dirname(fs.realpathSync(__filename.replace(/\(js\)$/,''))), '../..')

# load `config/private/<name>` with its overrides, deep merged over it in this order. objects
# merge key by key; anything else ( arrays included ) replaces. both are gitignored.
#  - `config/private/<name>.local.ls`: a person's own override. may hold secrets, like
#    the config itself.
#  - `config/dev/<name>.ls`: development / testing override, e.g. `captcha: enabled: false`.
#    no secrets here: unlike `private`, this is where coding agents may read and write.
#    never applied in production.
# `livescript` is required above because requiring a `.ls` config only works once it is
# registered.
#
# returns `{config, applied, skipped}` - the overrides applied / skipped, for the caller to
# announce, so a forgotten override can't pass unnoticed. throws, with `file` set to the
# config that failed, if one cannot be loaded.
merge = (a, b) ->
  for k,v of b =>
    a[k] = if v and typeof(v) == \object and !Array.isArray(v) and
    a[k] and typeof(a[k]) == \object and !Array.isArray(a[k]) => merge(a[k], v) else v
  a

exists = (n) -> <[.ls .js]>.some -> fs.exists-sync path.join(rootdir, \config, "#n#it")

from = (n) ->
  try config.from n
  catch e
    e.file = "config/#n"
    throw e

load = (name = \secret, opt = {}) ->
  production = if opt.production? => opt.production else process.env.NODE_ENV == \production
  ret = {config: from("private/#name"), applied: [], skipped: []}
  if exists("private/#name.local") =>
    ret.config = merge ret.config, from("private/#name.local")
    ret.applied.push "config/private/#name.local"
  if exists("dev/#name") =>
    if production => ret.skipped.push "config/dev/#name"
    else
      ret.config = merge ret.config, from("dev/#name")
      ret.applied.push "config/dev/#name"
  ret

module.exports = {load, merge}
