require! <[fs @plotdb/block jsdom]>

# for @plotdb/block in node context. `url` gives the window a real origin: without it
# localStorage throws SecurityError, e.g. when bundling the auth block ( @servebase/consent ).
# `runScripts: 'outside-only'` makes `window.eval` run inside the window - rescope uses it to run
# libraries while bundling. without it the code runs in node's global, where `window` is undefined
# ( e.g. ldcolor's `window.ldcolor = ...` ) and rescope sees no exports. scripts in the page itself
# still don't run.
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
    if /^https?:/.exec(d.url) => return d.url
    else if d.url => return base + "/static" + d.url
    path = d.path or if d.type == \block => \index.html
    else if d.type == \js => \index.min.js
    else \index.min.css
    # project-local blocks ( e.g. an authpanel override listed in bundle.json ), same
    # mapping as the frontend registry in @servebase/core: /modules/block/<name>/<path>
    if d.ns == \local => return base + "/static/modules/block/#{d.name}/#path"
    # fedep installs only `<version>` and `main`. a version range ( e.g. `^0.2.2` extended by a
    # makechart chart ) or a version not installed has no folder; use `main`, the installed one.
    v = d.version or \main
    if !fs.exists-sync(base + "/static/assets/lib/#{d.name}/#v") =>
      if !fallback["#{d.name}@#v"] =>
        fallback["#{d.name}@#v"] = true
        console.warn "[build] #{d.name}@#v not found in static/assets/lib, use main instead"
      v = \main
    return base + "/static/assets/lib/#{d.name}/#v/#path"

module.exports = mgr

