# generate a security report ( html + pdf ) from a running SonarQube server,
# with dependency audit ( npm audit, and trivy if installed ) appended.
#
# usage:
#   ./node_modules/.bin/lsc tool/security/sonar-report.ls <token> [output name] [--full] [--no-deps]
#
#   --full     append every open issue ( long )
#   --no-deps  skip npm audit / trivy
#
# env:
#   SONAR_HOST  - default http://localhost:9000
#   SONAR_KEY   - project key, default `sonar.projectKey` in the properties file
#   SONAR_PROPS - sonar properties file ( project key and rule exceptions ),
#                 default the first `tool/security/*.properties`
#   SONAR_EXCEPTIONS - doc explaining each exception, default `doc/*/security/sonarqube-exceptions.md`
#   SONAR_DEP_EXCEPTIONS - dependency vulnerabilities evaluated and not fixed, as table rows
#                 `| pkg, pkg | level | source | note |`, default `doc/*/security/dependency-exceptions.md`
#   CHROME      - chrome / chromium binary for pdf. pdf is skipped if not found.
#
# output: <output name>.html / <output name>.pdf, default sonar-report-<project>-<date>
#
# SonarQube Community has no dependency scanning ( SCA ), so npm audit / trivy results are
# merged here in the report instead of being imported into SonarQube.

require! <[fs path child_process]>

root = path.join path.dirname(__filename), '..', '..'
# project specific files are looked up, so the same script works in every servebase project
find-first = (dir, test) ->
  try fs.readdir-sync(path.join root, dir).sort!filter(test).map(-> path.join dir, it).0
propfile = process.env.SONAR_PROPS or find-first(\tool/security, -> /\.properties$/.exec(it))
find-doc = (name) ->
  ((try fs.readdir-sync(path.join root, \doc)) or []).sort!
    .map(-> "doc/#it/security/#name")
    .filter(-> fs.exists-sync path.join(root, it)).0
docfile = process.env.SONAR_EXCEPTIONS or find-doc(\sonarqube-exceptions.md)
depdocfile = process.env.SONAR_DEP_EXCEPTIONS or find-doc(\dependency-exceptions.md)

argv = process.argv.lsc or process.argv.slice(1)
flags = argv.slice(1).filter -> /^--/.exec(it)
args = argv.slice(1).filter -> !/^--/.exec(it)
token = args.0
if !token =>
  console.log "usage: lsc tool/security/sonar-report.ls <token> [output name] [--full] [--no-deps]"
  process.exit 1
opt = full: \--full in flags, deps: !(\--no-deps in flags)

host = process.env.SONAR_HOST or \http://localhost:9000

# -------- properties: project key and rule exceptions ( with the comment above each ) --------
parse-props = ->
  if !propfile => return {key: null, exceptions: []}
  lines = fs.read-file-sync(path.resolve root, propfile).toString!split \\n
  [props, notes, comment] = [{}, {}, []]
  for line in lines =>
    line = line.trim!
    if !line => comment = []; continue
    if /^#/.exec(line) => comment.push line.replace(/^#\s?/, ''); continue
    [k, ...v] = line.split \=
    props[k.trim!] = v.join(\=).trim!
    if ret = /^sonar\.issue\.ignore\.multicriteria\.(e\d+)\.ruleKey$/.exec(k.trim!) =>
      notes[ret.1] = comment.join ' '
    # comment above the id list belongs to the first exception after it
    if k.trim! != \sonar.issue.ignore.multicriteria => comment = []
  ids = (props['sonar.issue.ignore.multicriteria'] or '').split(\,).map(-> it.trim!).filter(-> it)
  exceptions = ids.map (id) ->
    id: id
    rule: props["sonar.issue.ignore.multicriteria.#id.ruleKey"]
    resource: props["sonar.issue.ignore.multicriteria.#id.resourceKey"]
    note: notes[id] or ''
  {key: props['sonar.projectKey'], exceptions}

# -------- exceptions doc: the explanation of each exception, in the doc's own words --------
#  - `### eN - title` sections, followed by `- label: text` bullets
#  - table rows `| eN | rule | desc | reason |`
parse-doc = ->
  ret = {}
  if docfile => try lines = fs.read-file-sync(path.resolve root, docfile).toString!split \\n
  if !lines => return ret
  cur = null
  for line in lines =>
    if m = /^###\s+(e\d+)\s+-\s+(.+)$/.exec(line) => cur = ret[m.1] = {title: m.2, items: []}; continue
    if /^#/.exec(line) => cur = null; continue
    if cur and (m = /^\s*-\s+(.+)$/.exec(line)) => cur.items.push m.1; continue
    if m = /^\|\s*(e\d+)\s*\|[^|]*\|([^|]*)\|([^|]*)\|/.exec(line) =>
      ret[m.1] = {title: m.2.trim!, items: [m.3.trim!]}
  ret

# -------- dependency doc: evaluated, not fixed. table rows `| pkg, pkg | level | source | note |` --------
parse-dep-doc = ->
  if depdocfile => try lines = fs.read-file-sync(path.resolve root, depdocfile).toString!split \\n
  (lines or [])
    .map -> /^\|([^|]+)\|\s*(critical|high|moderate|low|info)\s*\|([^|]*)\|([^|]*)\|/.exec(it)
    .filter -> it
    .map (m) -> {pkgs: m.1.split(\,).map(-> it.trim!), level: m.2, source: m.3.trim!, note: m.4.trim!}

props = parse-props!
doc = parse-doc!
depdoc = parse-dep-doc!
evaluated = {}
depdoc.map (r) -> r.pkgs.map -> evaluated[it] = true
key = process.env.SONAR_KEY or props.key
if !key =>
  console.log "project key not found: set SONAR_KEY, or SONAR_PROPS to a file with sonar.projectKey"
  process.exit 1

api = (url, params = {}) ->
  qs = new URLSearchParams(params).toString!
  fetch "#host/api/#url#{if qs => '?' + qs else ''}", do
    headers: Authorization: "Basic #{Buffer.from(token + ':').toString(\base64)}"
  .then (r) ->
    if !r.ok => return r.text!then (t) -> Promise.reject new Error("#url: #{r.status} #t")
    r.json!

esc = -> "#{if it? then it else ''}".replace /[&<>"]/g, -> {'&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;'}[it]
# inline `code` and **bold** in markdown text
md = -> esc(it).replace(/`([^`]+)`/g, '<code>$1</code>').replace(/\*\*([^*]+)\*\*/g, '<b>$1</b>')
grade = -> if it? => (<[A B C D E]>[Math.round(+it) - 1] or it) else \-
file = (c) -> esc (c or '').replace(/^[^:]+:/, '').replace(/^_src4sonarqube\//, '')
table = (head, rows, cls = []) ->
  th = head.map((h, i) -> "<th class='#{cls[i] or ''}'>#h</th>").join ''
  tr = rows.map((r) -> "<tr>#{r.map((c, i) -> "<td class='#{cls[i] or ''}'>#c</td>").join ''}</tr>").join ''
  "<table><tr>#th</tr>#tr</table>"

metric-keys = <[
  software_quality_security_rating software_quality_security_issues
  software_quality_reliability_rating software_quality_reliability_issues
  software_quality_maintainability_rating software_quality_maintainability_issues
  security_hotspots security_hotspots_reviewed security_review_rating
  ncloc files duplicated_lines_density ncloc_language_distribution
]>
history-keys = <[
  software_quality_security_issues software_quality_security_rating
  software_quality_reliability_issues software_quality_reliability_rating
  software_quality_maintainability_issues software_quality_maintainability_rating
  security_hotspots
]>
qualities = <[SECURITY RELIABILITY MAINTAINABILITY]>
quality-name = SECURITY: \安全性, RELIABILITY: \可靠性, MAINTAINABILITY: \可維護性
lang-name = js: \JavaScript, css: \CSS, web: \HTML

rule-names = {}
rule-name = (k) ->
  if rule-names[k] => return Promise.resolve that
  api \rules/show, {key: k}
    .then -> rule-names[k] = it.rule.name
    .catch -> rule-names[k] = ''

# every page of a paged list
api-all = (url, params, field) ->
  _ = (p, acc) ->
    api url, params <<< {p, ps: 500}
      .then (r) ->
        acc = acc ++ r[field]
        if p * 500 < (r.paging or r).total and p < 20 => _ p + 1, acc else acc
  _ 1, []

# -------- sonarqube --------
fetch-sonar = ->
  data = {}
  api \components/show, {component: key}
    .then -> data.component = it.component
    .then -> api \qualitygates/project_status, {projectKey: key}
    .then -> data.gate = it.projectStatus
    .then -> api \measures/component, {component: key, metricKeys: metric-keys.join(\,)}
    .then ->
      data.m = {}
      it.component.measures.map (m) -> data.m[m.metric] = m.value
    .then -> api \measures/search_history, {component: key, metrics: history-keys.join(\,), ps: 1000}
    .then ->
      # { date: { metric: value } }, one row per analysis
      h = {}
      it.measures.map (m) -> m.history.map (v) -> h{}[v.date][m.metric] = v.value
      data.history = [[d, v] for d, v of h].sort (a, b) -> if a.0 < b.0 => -1 else 1
    .then ->
      Promise.all qualities.map (q) ->
        api \issues/search, do
          componentKeys: key, impactSoftwareQualities: q, resolved: false
          ps: 1, facets: 'rules,impactSeverities'
        .then (r) ->
          facet = (p) -> (r.facets.filter((f) -> f.property == p).0 or {values: []}).values.filter(-> it.count)
          {quality: q, total: r.total, rules: facet(\rules), severities: facet(\impactSeverities)}
    .then (list) ->
      data.qualities = list
      rules = [...new Set(list.flatMap (q) -> q.rules.map -> it.val)]
      Promise.all rules.map (k) ->
        rule-name k
          .then -> api \issues/search, {componentKeys: key, rules: k, resolved: false, ps: 3}
          .then (r) -> [k, r.issues]
    .then (list) ->
      data.examples = {}
      list.map ([k, v]) -> data.examples[k] = v
    .then -> api \issues/search, {componentKeys: key, resolved: false, ps: 1, facets: 'files,directories'}
    .then (r) ->
      facet = (p) -> (r.facets.filter((f) -> f.property == p).0 or {values: []}).values.slice(0, 10)
      data.top = files: facet(\files), dirs: facet(\directories)
    .then ->
      api \measures/component_tree, do
        component: key, metricKeys: 'duplicated_lines,duplicated_lines_density', strategy: \leaves
        s: \metric, metricSort: \duplicated_lines, asc: false, ps: 10, metricSortFilter: \withMeasuresOnly
    .then (r) ->
      data.dup = r.components.map (c) ->
        m = {}
        c.measures.map -> m[it.metric] = it.value
        {path: c.path, lines: m.duplicated_lines, density: m.duplicated_lines_density}
      data.dup = data.dup.filter -> +it.lines > 0
    # every open security issue, listed in full
    .then -> api \issues/search, {componentKeys: key, impactSoftwareQualities: \SECURITY, resolved: false, ps: 500}
    .then -> data.security = it.issues
    .then -> api \hotspots/search, {project: key, ps: 500}
    .then -> data.hotspots = it.hotspots
    .then -> if opt.full => api-all \issues/search, {componentKeys: key, resolved: false, s: \FILE_LINE}, \issues
    .then -> data.all = it
    .then -> data

# -------- dependencies --------
run = (cmd, args, cwd = root) ->
  ret = child_process.spawn-sync cmd, args, {cwd, encoding: \utf8, max-buffer: 64 * 1024 * 1024}
  if ret.error => return null
  ret.stdout

which = (cmd) -> !child_process.spawn-sync(\which, [cmd]).status

npm-audit = ->
  [\. \frontend/web]
    .filter -> fs.exists-sync path.join(root, it, \package-lock.json)
    .map (dir) ->
      out = run \npm, <[audit --json]>, path.join(root, dir)
      try json = JSON.parse out
      if !json => return {dir, error: 'npm audit failed'}
      list = [v for k, v of (json.vulnerabilities or {})].map (v) ->
        name: v.name, severity: v.severity, direct: v.is-direct, range: v.range
        # `via` holds advisories ( objects ) or names of vulnerable dependencies ( strings )
        advisories: v.via.filter(-> typeof(it) == \object).map(-> {title: it.title, url: it.url})
        via: v.via.filter(-> typeof(it) == \string)
        fix: if v.fix-available == true => \可升級修正 else if v.fix-available => "需升級 #{v.fix-available.name}@#{v.fix-available.version}" else \無
      {dir, summary: json.{}metadata.vulnerabilities or {}, list}

trivy = ->
  # same exclusions as `npm run trivy`: never read private config.
  # `static/assets/lib` holds copies of node_modules packages ( fedep ), already covered by package-lock;
  # scanning it reports lockfiles of bundled examples ( e.g. jsoneditor/examples ) that never run
  args = <[fs --scanners vuln,secret --format json --quiet --skip-dirs node_modules --skip-dirs config/private --skip-dirs **/static/assets/lib --skip-files *.log .]>
  if which(\trivy) => out = run \trivy, args
  else if (run(\docker, <[images -q aquasec/trivy]>) or '').trim! =>
    out = run \docker, [\run \--rm \-v "#root:/src" \-w \/src \aquasec/trivy] ++ args
  else return {skipped: true}
  try json = JSON.parse out
  if !json => return {error: 'trivy failed'}
  vulns = (json.Results or []).flatMap (r) -> (r.Vulnerabilities or []).map -> it <<< target: r.Target
  secrets = (json.Results or []).flatMap (r) -> (r.Secrets or []).map -> it <<< target: r.Target
  {vulns, secrets}

# -------- render --------
render = ({component, gate, m, history, qualities, examples, top, dup, security, hotspots, all}, deps) ->
  now = new Date!
  date = now.toISOString!slice 0, 10
  time = -> new Date(it).toLocaleString \zh-TW, {hour12: false}
  analysis = if component.analysisDate => time that else \-
  card = (label, rating, count) -> """
    <div class="card r#{grade rating}"><div class="grade">#{grade rating}</div>
    <div class="label">#label</div><div class="count">#{if count? then count + ' issues' else ''}</div></div>
  """
  langs = (m.ncloc_language_distribution or '').split(\;).filter(-> it).map(-> it.split \=)
    .map(([l, n]) -> "#{lang-name[l] or l} #n").join ' / '

  trend = if history.length < 2 => "<p class='note'>只有一次分析紀録.</p>" else table(
    <[分析時間 安全性 可靠性 可維護性 Hotspots]>
    history.map ([d, v]) ->
      cell = (q) -> "#{grade v["software_quality_#{q}_rating"]} <small>( #{v["software_quality_#{q}_issues"] or 0} )</small>"
      [time(d), cell(\security), cell(\reliability), cell(\maintainability), v.security_hotspots or 0]
  )

  sec-list = if !security.length => "<p class='none'>沒有未處理的安全性問題</p>" else table(
    <[規則 位置 說明]>
    security.map -> ["<code>#{esc it.rule}</code>", "#{file it.component}:#{it.line or ''}", esc it.message]
  )
  hs-list = if !hotspots.length => "<p class='none'>沒有 security hotspot</p>" else table(
    <[狀態 位置 說明]>
    hotspots.map -> ["#{esc it.status} #{esc it.resolution or ''}", "#{file it.component}:#{it.line or ''}", esc it.message]
  )

  rows = qualities.map (q) ->
    if !q.rules.length => return "<h3>#{quality-name[q.quality]}</h3><p class='none'>沒有未處理的問題</p>"
    sev = q.severities.map(-> "#{it.val} #{it.count}").join ' / '
    """
    <h3>#{quality-name[q.quality]} <small>#{q.total} 個 ( #sev )</small></h3>
    #{table <[數量 規則 說明]>, q.rules.map(-> [it.count, "<code>#{esc it.val}</code>", esc rule-names[it.val]]), <[n nw]>}
    """

  ex = [...new Set(qualities.flatMap (q) -> q.rules.map -> it.val)].map (k) ->
    list = (examples[k] or []).map -> "<li><code>#{file it.component}:#{it.line or ''}</code> #{esc it.message}</li>"
    "<div class='ex'><b><code>#{esc k}</code></b> #{esc rule-names[k]}<ul>#{list.join ''}</ul></div>"

  top-files = table <[數量 檔案]>, top.files.map(-> [it.count, "<code>#{file it.val}</code>"]), <[n]>
  top-dirs = table <[數量 目錄]>, top.dirs.map(-> [it.count, "<code>#{file it.val}</code>"]), <[n]>
  dup-list = if !dup.length => "<p class='none'>沒有重複程式碼</p>" else table(
    <[重複行數 比例 檔案]>, dup.map(-> [it.lines, "#{it.density}%", "<code>#{file it.path}</code>"]), <[n n]>
  )

  exc = table <[id 規則 範圍 說明]>, props.exceptions.map((e) ->
    d = doc[e.id]
    note = if d => "<b>#{md d.title}</b><ul>#{d.items.map(-> "<li>#{md it}</li>").join ''}</ul>" else esc e.note
    [e.id, "<code>#{esc e.rule}</code>", "<code>#{esc e.resource}</code>", note]
  ), ['', \nw]

  dep-html = if !deps => '' else
    sev-order = <[critical high moderate low info]>
    audit = deps.audit.map (a) ->
      if a.error => return "<h3>npm audit ( #{esc a.dir} )</h3><p class='bad'>#{esc a.error}</p>"
      sum = sev-order.map(-> "#it #{a.summary[it] or 0}").join ' / '
      list = a.list.sort((x, y) -> sev-order.indexOf(x.severity) - sev-order.indexOf(y.severity))
      body = if !list.length => "<p class='none'>沒有已知漏洞</p>" else table(
        <[嚴重度 套件 說明 修正]>
        list.map ->
          more = if it.advisories.length > 3 => ["等 #{it.advisories.length} 項 advisory"] else []
          desc = it.advisories.slice(0, 3).map(-> "<a href='#{esc it.url}'>#{esc it.title}</a>") ++ more ++
            (if it.via.length => ["經由 #{it.via.map(-> "<code>#{esc it}</code>").join ', '}"] else [])
          fix = esc(it.fix) + (if evaluated[it.name] => '<br><small>已評估, 暫不處理</small>' else '')
          ["<span class='sev #{it.severity}'>#{it.severity}</span>", "<code>#{esc it.name}</code>#{if it.direct => '<br><small>直接依賴</small>' else ''}", desc.join('<br>'), fix]
        ['', \nw]
      )
      "<h3>npm audit ( #{esc a.dir} ) <small>#sum</small></h3>#body"
    t = deps.trivy
    tv = if !t => '' else if t.skipped => "<h3>trivy</h3><p class='note'>未執行: 本機沒有 trivy, 也沒有 aquasec/trivy docker image.</p>"
    else if t.error => "<h3>trivy</h3><p class='bad'>#{esc t.error}</p>"
    else
      v = if !t.vulns.length => "<p class='none'>沒有已知漏洞</p>" else table(
        <[嚴重度 套件 版本 漏洞 修正版本]>
        t.vulns.map -> [it.Severity, "<code>#{esc it.PkgName}</code>", esc(it.InstalledVersion), "#{esc it.VulnerabilityID} #{esc it.Title or ''}", esc(it.FixedVersion or '')]
      )
      s = if !t.secrets.length => "<p class='none'>沒有偵測到 secret</p>" else table(
        <[嚴重度 位置 類型]>
        t.secrets.map -> [it.Severity, "<code>#{esc it.target}:#{it.StartLine}</code>", esc it.Title]
      )
      "<h3>trivy - 漏洞</h3>#v<h3>trivy - secret</h3>#s"
    evaluation = if !depdoc.length => '' else """
      <h3>已評估、暫不處理</h3>
      <p class="note">說明取自 #{esc depdocfile}.</p>
      #{table <[套件 等級 來源 評估]>, depdoc.map((r) -> [r.pkgs.map(-> "<code>#{esc it}</code>").join(', '), r.level, md(r.source), md(r.note)])}
    """
    # conclusion: high or above from either tool, and anything not yet evaluated
    high = deps.audit.reduce(((a, b) -> a + +((b.summary or {}).critical or 0) + +((b.summary or {}).high or 0)), 0) +
      ((t and t.vulns) or []).filter(-> it.Severity in <[CRITICAL HIGH]>).length
    pending = [...new Set(deps.audit.flatMap (a) -> (a.list or []).filter(-> !evaluated[it.name]).map(-> it.name))]
    conclusion = (if high => "<p class='bad'>有 #high 項 high 以上的依賴套件漏洞, 需處理.</p>" else "<p class='none'>沒有 high 以上的依賴套件漏洞.</p>") +
      (if pending.length => "<p class='bad'>尚未評估: #{pending.map(-> "<code>#{esc it}</code>").join ', '}</p>" else '')
    """
    <h2>依賴套件</h2>
    <p class="note">SonarQube Community 不掃描依賴套件, 以下由 npm audit / trivy 另外檢查, 產生報告時即時執行.</p>
    #{audit.join ''}#tv#evaluation
    <h3>結論</h3>
    #conclusion
    """

  full = if !all => '' else """
    <h2>附錄: 所有未處理問題 ( #{all.length} )</h2>
    #{table <[規則 位置 說明]>, all.map(-> ["<code>#{esc it.rule}</code>", "<code>#{file it.component}:#{it.line or ''}</code>", esc it.message]), <[nw]>}
  """

  html = """
  <!doctype html><html lang="zh-TW"><head><meta charset="utf-8">
  <title>SonarQube 報告 - #key</title>
  <style>
  @page { size: A4; margin: 16mm 14mm; }
  body { font-family: -apple-system, "PingFang TC", "Noto Sans TC", sans-serif; color: \#222; font-size: 11pt; line-height: 1.5; margin: 0; }
  h1 { font-size: 20pt; margin: 0 0 .2em; } h2 { font-size: 14pt; border-bottom: 2px solid \#333; padding-bottom: .2em; margin-top: 1.6em; break-after: avoid; }
  h3 { font-size: 12pt; margin: 1.2em 0 .4em; break-after: avoid; } h3 small { font-weight: normal; color: \#666; font-size: 10pt; }
  .meta { color: \#555; font-size: 10pt; }
  .gate { display: inline-block; padding: .2em .8em; border-radius: 4px; color: \#fff; font-weight: bold; }
  .gate.OK { background: #2e7d32; } .gate.ERROR { background: \#c62828; } .gate.NONE { background: #777; }
  .cards { display: flex; gap: 10px; margin: 1em 0; }
  .card { flex: 1; border: 1px solid \#ccc; border-radius: 6px; padding: .6em; text-align: center; break-inside: avoid; }
  .card .grade { font-size: 24pt; font-weight: bold; } .card .label { font-weight: bold; } .card .count { color: #666; font-size: 9pt; }
  .rA .grade { color: #2e7d32; } .rB .grade { color: #7cb342; } .rC .grade { color: \#f9a825; } .rD .grade { color: \#ef6c00; } .rE .grade { color: \#c62828; }
  table { border-collapse: collapse; width: 100%; font-size: 9pt; margin-bottom: 1em; }
  th, td { border: 1px solid \#ddd; padding: 3px 6px; text-align: left; vertical-align: top; }
  th { background: \#f3f3f3; } td.n, th.n { text-align: right; width: 3.5em; white-space: nowrap; }
  tr { break-inside: avoid; } code { font-size: 8.5pt; word-break: break-all; } td.nw code { white-space: nowrap; word-break: normal; }
  td ul, .ex ul { margin: .2em 0; padding-left: 1.2em; } .ex { font-size: 9pt; margin-bottom: .6em; break-inside: avoid; }
  .none { color: #2e7d32; } .bad { color: \#c62828; } .note { color: #555; font-size: 9.5pt; }
  .sev { font-weight: bold; } .sev.critical, .sev.high { color: \#c62828; } .sev.moderate { color: \#ef6c00; } .sev.low { color: #555; }
  a { color: \#1565c0; text-decoration: none; }
  </style></head><body>
  <h1>SonarQube 檢查報告</h1>
  <div class="meta">專案 <b>#{esc component.name}</b> ( #{esc key} ) · 分析時間 #analysis · 報告產生 #date</div>
  <p>Quality Gate: <span class="gate #{esc gate.status}">#{esc gate.status}</span></p>
  <div class="cards">
  #{card \安全性, m.software_quality_security_rating, m.software_quality_security_issues}
  #{card \可靠性, m.software_quality_reliability_rating, m.software_quality_reliability_issues}
  #{card \可維護性, m.software_quality_maintainability_rating, m.software_quality_maintainability_issues}
  #{card 'Security Review', m.security_review_rating, null}
  </div>
  <p class="note">規模: #{m.ncloc or '-'} 行 / #{m.files or '-'} 檔 ( #langs ) · 重複程式碼 #{m.duplicated_lines_density or '-'}% ·
  Security hotspots #{m.security_hotspots or 0} 個#{if m.security_hotspots_reviewed? => ', 已檢視 ' + that + '%' else ''}<br>
  掃描對象為 LiveScript 編譯後的 JavaScript 與前端建置產物 ( 見 tool/security/pack4sonar.ls ).</p>
  <h2>歷次分析</h2>
  #trend
  <h2>安全性問題</h2>
  #sec-list
  <h2>Security Hotspots</h2>
  #hs-list
  #dep-html
  <h2>各面向問題統計 ( 依規則 )</h2>
  #{rows.join ''}
  <h2>問題最多的位置</h2>
  <h3>檔案 Top 10</h3>#top-files
  <h3>目錄 Top 10</h3>#top-dirs
  <h2>各規則實例 ( 每條最多 3 筆 )</h2>
  #{ex.join ''}
  <h2>重複程式碼最多的檔案</h2>
  <p class="note">以編譯後的程式碼計算, 部分重複來自 LiveScript 編譯輸出.</p>
  #dup-list
  <h2>例外規則</h2>
  <p class="note">以下規則依 #{esc propfile or '-'} 排除, 不列入上述統計. 說明取自 #{esc docfile or '-'}.</p>
  #exc
  #full
  </body></html>
  """
  # project keys may contain `:` ( e.g. `grantdash:v2` ), not safe in file names
  name = args.1 or "sonar-report-#{key.replace(/[^\w.-]+/g, '-')}-#date"
  fs.write-file-sync "#name.html", html
  console.log "html: #name.html"
  chrome = process.env.CHROME or [
    '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
    \/usr/bin/google-chrome \/usr/bin/chromium \/usr/bin/chromium-browser
  ].filter(-> fs.exists-sync it).0
  if !chrome => return console.log "chrome not found ( set CHROME ), pdf skipped"
  child_process.exec-file-sync chrome, [
    \--headless \--disable-gpu \--no-pdf-header-footer
    "--print-to-pdf=#{path.resolve name}.pdf"
    "file://#{path.resolve name}.html"
  ], stdio: \ignore
  console.log "pdf: #name.pdf"

fetch-sonar!
  .then (data) ->
    deps = if opt.deps => {audit: npm-audit!, trivy: trivy!} else null
    render data, deps
  .catch ->
    console.error it.message
    process.exit 1
