# print the `deploy` section of a config as shell assignments, for `tool/base/deploy` to eval.
# the config is loaded the way the server loads it, overrides included ( see
# backend/engine/config-loader.ls ), so `deploy` may live in `config/private/<config>.ls` or,
# since none of it is secret, in `config/dev/<config>.ls`.
#
#   lsc tool/base/deploy-config.ls [config]
require! <[../../backend/engine/config-loader]>

# argv: [ node, ( lsc, ) this script, config ]
args = process.argv.slice(process.argv.findIndex(-> /deploy-config(\.ls|\.js)?$/.exec(it)) + 1)
name = args.0 or \secret
try
  {config} = config-loader.load name, {production: false}
catch e
  console.error "failed to load `#{e.file or "config/private/#name"}`: #{e.message}"
  process.exit 1

d = config.deploy or {}
q = -> "'" + "#it".replace(/'/g, "'\\''") + "'"
out =
  DEPLOY_HOST: d.host
  DEPLOY_DIR: d.dir
  DEPLOY_USER: d.user
  DEPLOY_KEEP: d.keep
  DEPLOY_RESTART: d.restart
  DEPLOY_BUILD_CONFIG: d.build-config
  DEPLOY_FEROOT: "frontend/#{config.base or \base}"
for k,v of out => if v? and v != '' => console.log "#k=#{q v}"
