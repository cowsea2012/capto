# Mac 更新與發布

## 0.1.17／build 17（GitHub Releases）

發佈版採用 Rust＋GPUI（Apple Silicon、macOS 14+），更新與下載改由 **GitHub Releases** 提供（`SUFeedURL`: `https://github.com/cowsea2012/capto/releases/latest/download/appcast.xml`）。預先依 `prototype/gpui/rust-toolchain.toml` 安裝 Rust。執行 `scripts/package-macos.sh` 會在新目錄建置正式 GPUI 編輯器、`libCaptoLab.dylib`、`Sparkle.framework` 及 Ed25519 簽署的 `appcast.xml`，再用 `scripts/release-github.py` 預演並發佈至 GitHub Releases。不要將本機已安裝的 App 直接上傳。

```sh
./scripts/package-macos.sh
python3 scripts/release-github.py --version 0.1.17 --mac-dir build/macos/releases/0.1.17
python3 scripts/release-github.py --version 0.1.17 --mac-dir build/macos/releases/0.1.17 --execute
```

## 以前的 Swift 版本及簽署說明

2026-10-06：Mac 0.1.14/build 14，macOS 14+、Apple Silicon。共用既有 Cloudflare 更新網域與私有 R2 bucket。下載頁為 https://capto.update.kenlao.net/ ，Sparkle feed 為 https://capto.update.kenlao.net/macos/appcast.xml 。

## 簽署與依賴

- Sparkle 固定 2.10.0；`Package.resolved` 鎖定 revision。`scripts/fetch-sparkle-tools.sh` 下載官方同版工具 tar 並核對 SHA-256。
- App 包含 `Sparkle.framework`、其 helper/XPC 及 LICENSE。建置從內到外 codesign；目前只有 Apple Development 身分，沒有 Developer ID／公證。Ed25519 更新簽章不替代 Apple 發行者驗證。
- Ed25519 公鑰位於 `Resources/UpdatePublicKey.txt` 及 `Info.plist` 的 `SUPublicEDKey`；兩處須一致。正式私鑰只在 repo 外 `~/.config/capto/release-signing/macos-ed25519-private.key`，權限600，父目錄700。請安全備份；不得提交或放到 R2。可用 `CAPTO_MAC_RELEASE_KEY_FILE` 指定同一金鑰的安全副本。
- feed 必須由 Sparkle `sign_update` 簽署，修改任何 byte 後都要重簽。ZIP 也以 Ed25519 簽署；App 強制驗 signed feed，下載後在解壓前驗證。

## 建置與發布

增加 `Resources/Info.plist` 的短版本與單調遞增 build。使用新的版本輸出目錄，不可覆寫已發布版本；release 腳本會拒絕不同 bytes 的同名 R2 物件。先完成當次相關測試，保持只有一個使用者 App 實例。

```sh
export CLOUDFLARE_ACCOUNT_ID="<your-cloudflare-account-id>"
./scripts/test.sh
./scripts/package-macos.sh
python3 scripts/release-macos.py build/macos/releases/0.1.14
cd infrastructure/update-site
npx wrangler whoami
npm test
# Worker 有變更才部署：
npm run deploy
cd ../..
python3 scripts/release-macos.py build/macos/releases/0.1.14 --execute
```

範例0.1.14已發布；下一版須改版本及路徑。package 腳本預設寫到 `build/macos/releases/<version>/`，不改動 `/Applications/Capto.app`。輸出 ZIP、signed appcast、release.json 及簽署 App。Archive 已存在會停止；本機草稿改用新目錄，不修改正式物件。

發布腳本預設 dry-run；execute 驗 metadata／hash／簽章／feed URL、版本，再沿用 Windows 的 R2 helper 逐件上傳及遠端回讀 hash。先寫 `macos/packages/Capto-mac-<version>-arm64.zip`、`macos/releases/<version>/appcast.xml`，最後更新私有 `macos/latest.json`。禁止 build 回退。一次只允許一個發布行程，pointer 尚無跨發布者 compare-and-swap。

Cloudflare 帳號 ID 不寫入版本控制，部署與發布前須透過環境變數 `CLOUDFLARE_ACCOUNT_ID` 指定；Worker／私有 R2 bucket 預設為 `capto-updates`（可用 `CAPTO_R2_BUCKET` 覆蓋）。OAuth 登入郵箱可能不同，執行前請以 `npx wrangler whoami` 確認該帳號權限。Worker 只公開 allowlist GET/HEAD，不公開 pointer 或任意 bucket 路徑。固定 appcast `no-store`；版本 appcast 及 ZIP 長期 immutable。Windows pointer 獨立，不因 Mac 發布改變。

## 發布後驗證與限制

以 HTTPS 完整下載 appcast 與 ZIP，驗簽、核對 hash／bytes 及 cache headers；signed XML 應與本機原始 bytes 完全相同。核對首頁兩平台版本；若只發布 Mac，Windows feed 必須保持原狀。內部各版發布證據保存於本機 `codex/`（不納入公開倉庫）。

Mac 0.1.5 起可從 App 內更新至 0.1.14；更舊且沒有 updater 的版本須先正常結束後手動換成目前版；保留 Application Support/Capto。後續由「檢查更新…」下載、安裝重啟。新機可能受Gatekeeper阻擋，因為此版未有Developer ID／公證；不提供關閉全域安全機制的操作。正式對外一般使用前應完成Developer ID簽署、公證及原生驗收。

原生驗收需用受控副本與合成文件：目前版查無更新、較舊build發現新版、下載／取消／離線／壞簽章、保存失敗延後安裝、未保存文字及原目的地在重啟後恢復、單一實例、選單列常駐／登入項／截圖權限。自動測試與HTTPS驗簽不能代替這些結果。不要為測試而覆寫正在執行的使用者bundle。
