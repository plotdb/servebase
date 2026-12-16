# static 不進版控時的 deploy ( release 目錄 + symlink )

2026/12/16 規劃。目前各專案 ( maketext、makecolor ... ) 都還是 commit `frontend/web/static`
與 `.view`, prod 只做 `git pull`; makecolor 例外地把幾個大量產生頁的目錄改成本機
rsync 上去 ( 其 `tool/deploy.sh` ), 沒有原子切換也沒有 rollback, `assets/lib` 在 prod
手動放。檔案多時 commit static 會讓 git 不斷累積體積, 這套機制是給「決定不再 commit
static」的專案用的。

## 已定案

 - **上下相容**: 仍 commit static 的專案不受影響, deploy 照舊 `git pull`。是否切換由
   各專案自行決定; 切換的前提是手寫檔已移到 `src/raw` ( 見 doc/base/infrastructure.md
   「Generated and Hand-Written Files」), `static` 可完全重建。
 - **本機 build, 不在 prod build**: prod 不需要 devDeps / lsc / pug / stylus。
 - **release 目錄 `<feroot>/.release/<id>/`**, 不進版控。`<id>` 為
   `<YYYYMMDD-HHMMSS>-<commit 前 7 碼>`, 可排序、可對回 commit。每個 release 含
   `static/` ( 含 fedep 的 `assets/lib` ), `.view/`, `manifest.json`; prod 上
   `static`, `.view`, `.bundle-dep/manifest.json` 是指向目前 release 的 symlink,
   切換用 `ln -s` 到暫存名再 `mv -T`。rollback 即指回上一版。
 - **本機 `static` 維持一般目錄**, dev watch 不受影響; deploy 時 rsync 到遠端新的
   release 目錄, `--link-dest` 指向前一版以 hardlink 共用未變的檔案。
 - **保留 5 版**。
 - **build 前先跑 `npm ci` / `fedep`**, 讓 `assets/lib` 與 lockfile 一致, 再 bootstrap、
   build。
 - **deploy 設定放 config ( private ) 裡**, 沿用 override 機制, 與其他設定放一起。
 - **只換 static 原則上不重啟**: 若記憶體裡的 hash store / 已載入的 view 造成不一致,
   要讓 server 能重新載入 ( 例如 localctl ), 而不是每次都重啟。先實測。
 - **啟動方式要有一致的 guideline**: screen loop 或 systemd 都要知道怎麼處置 ( 重啟、
   reload、看狀態 )。

## 步驟

1. 單次 build: srcbuild 各 adapter 啟動時會 init scan + dirtyCheck, `lsp()` 回傳的
   `watcher.ready` 在 adapter 初始化與 bundler idle 後 resolve, 所以單次 build =
   `lsp(opt)` → 等 `ready` → 關 watcher。設定要與 engine `watch` 裡那份一致 ( i18n,
   block manager / rescope 的 jsdom 設定 ), 應抽出共用而不是複製。用 `frontend/base`
   在空目錄實測檔案數與時間。
2. `tool/base/deploy`: 檢查 working tree 乾淨、HEAD == upstream、static 未被追蹤 ( 仍
   追蹤則拒絕 release 流程 ); build; rsync 到 `.release/<id>`; 遠端 `git pull` 並核對
   commit; 切換 symlink; 清舊版; 視需要 reload / 重啟。`--dry-run`, `--rollback`。
3. 實測換 static 後 hash store / view 是否需要 reload, 決定 reload 機制。
4. 啟動方式 ( screen loop / systemd ) guideline。
5. doc/base 說明與 migration note ( 如何從 commit static 切換過來 )。

## 進度 ( 2026/12/16 )

 - 1 完成: engine `--build` ( e6c07ba )。frontend/base 從空目錄重建 5 秒, 與原輸出一致。
 - 2 完成: `tool/base/deploy` + `tool/base/deploy-config.ls`; config 讀取抽成
   `backend/engine/config-loader.ls`。以假 ssh 在本機模擬 server 跑過: --init、拒絕非 symlink、
   build 失敗中止、keep 清舊版、--list、--rollback、--restart、pull 後 touch .view。
 - 3 完成: manifest / static / 404 切 symlink 即時生效; `.view` 原本不會 ( Node 的路徑解析快取讓
   reload 仍載入舊 release ), srcbuild 0.1.15 改以 realpath 為 key 後即時生效, rollback 亦然。
   只換前端不需重啟。
 - 4 完成: `tool/base/restart` ( `npm run restart` ) 只對 server 送 SIGTERM, 由 screen loop 或
   systemd `Restart=always` 拉起, 等到新 pid 回應 ping; 兩種方式實測過。deploy `--restart` 預設用它。
   guideline 在 infrastructure.md -> Restarting。
 - 未解: fedep 每次重寫 `assets/lib` ( mtime 變 ), rsync `--link-dest` 對 lib 不生效, 每版多一份
   lib 的空間。可請 fedep 複製時保留 mtime。
 - 待做: 實際對某個專案 deploy。

## 之後再議

 - 大量資料頁改為後端 pug render + CDN 快取, 取代預先產生。要處理爬蟲 ( Cloudflare
   快取、ipguard / 限速、記憶體 LRU )。
