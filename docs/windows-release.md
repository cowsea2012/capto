# Windows portable 打包與更新

## 0.1.21 GPUI（GitHub Releases）

Windows 更新來源與手動下載自 0.1.17 起改用 **GitHub Releases**（`https://github.com/cowsea2012/capto/releases/latest/download` 與 `https://github.com/cowsea2012/capto/releases/latest`）。`VerifiedSource` 支援安全 HTTPS 302 轉址（最多 5 跳、禁止降級至 HTTP 與攜帶憑證），並維持原本的 RSA-PSS／SHA-256 簽章驗證。

手動啟動主倉庫 main 的 `.github/workflows/build-windows.yml` 並指定新版本。Windows runner 先測試正式包，再以獨立測試宿主模擬舊版升級。驗收成功後上傳 `capto-windows-x64-portable`。第二個隔離工作以 GitHub OIDC 為 ZIP、nupkg 和 feed 產生來源證明，不接觸正式私鑰。

若建置和目前提交的 Git tree 完全相同，可用 `CAPTO_BUILD_COMMIT` 指定建置提交的完整 SHA，標籤亦會指向該提交。保持已審核的 checkout 乾淨，使用支援 `gh attestation verify --source-digest` 的 GitHub CLI。確定工作流程成功，在新目錄下載同次三個檔案。設定 VERSION、RUN_ID、CAPTO_WIN_RELEASE_KEY_FILE 後執行下列步驟。簽署與發佈均須通過來源倉庫、workflow、main、commit 和 GitHub 託管 runner 檢查。

```sh
dir="build/windows-gpui/$VERSION-$RUN_ID/releases"
gh run download "$RUN_ID" -R cowsea2012/capto -n capto-windows-x64-portable -D "$dir"
python3 windows/scripts/make-manifest.py "$dir"
windows/scripts/sign-manifest.sh "$dir" "$CAPTO_WIN_RELEASE_KEY_FILE" "$VERSION"
python3 scripts/release-github.py --version "$VERSION" --win-dir "$dir" --mac-dir "build/macos/releases/$VERSION"
```

預演通過後，獲授權時才在最後一行加 `--execute`。雙平台共用 latest，故一起驗證及上傳。版本號要遞增，允許功能相同。以下為歷史流程，舊 R2 與 Worker 已停用。

## 2027-01-01 Windows 0.1.15 公開發佈

[公開頁](https://capto.update.kenlao.net/) 與 win 頻道共用 windows/latest.json。0.1.15 沿用原始 Actions ZIP，SHA-256 為 `9c7e7459486c871e3f87691f96bed8ccb0ceec99bf7f565b534284b5d1b7780d`。正式更新使用相同的 488 個應用檔案，以 vpk 1.2.158 重新封裝 full nupkg，已核對 XML、逐檔內容和發佈簽章。未提供 Windows Authenticode 簽章。

下次使用 package-windows.ps1 的 releases 目錄及同次建置的 full nupkg，先執行 make-manifest.py 和 sign-manifest.sh，再以 release-cloudflare.py 預演及按授權執行。Worker 只公開與每個平台 latest.json 相同版本的 ZIP、更新包及版本化清單。先以 Wrangler 回讀新物件，切換指標後才驗證公開路徑。舊版直連會回 404，歷史記錄保留供稽核。

## Rust＋GPUI 建置與工作流程

Windows CI 工作流程位於 `.github/workflows/build-windows.yml`：預設採 `workflow_dispatch` 手動觸發（帶入 `version` 參數，避免改動 macOS 或文件時誤扣私人倉庫 Actions 額度，並防止公開後被未受信任 PR 觸發）。工作流程鎖定官方 Actions commit SHA、頂層零權限、Job 僅具 `contents: read` 與 `persist-credentials: false`、保留簽署私鑰於本機，產物保留三天。不要將本機使用過的 Data 放入包內。

在具備 MSVC x64、VC Redistributables、Windows SDK fxc、Rust 及鎖定 .NET SDK 的 Windows 機器，從專案根目錄執行 `./prototype/gpui/package-windows.ps1 -Version 0.1.15`。使用新的輸出目錄。產物在 `build/windows-gpui/0.1.15/releases/`。可選 SignTemplate 供已有 Windows 簽章設定的環境使用。交付完整 Portable.zip。下方舊版 windows/scripts/package.sh 會建置 WPF 編輯器，勿用它製作 GPUI 包。

`current/Capto.exe --check-update-source` 只查詢更新並驗證清單。退出碼 0 表示目前沒有新版，2 表示有新版，3 表示其他狀態，1 表示檢查失敗。CI 的 windows-smoke.py 限 Windows Actions，使用獨立解壓副本降低 sq.version 至 0.1.14，並在該副本的 Data 設定測試用 loopback 來源。測試開啟 CAPTO_TEST_TRACE=1，只有測試副本在 Data 寫入 update-test.log。只對該測試程序確認安裝，檢查 0.1.15 重開與 Data 保留。測試副本不可交付。

沿用 Velopack ID Capto、win 頻道與原有 R2 公鑰。未來需要提供新版本時，須有另行發布授權，版本應高於 0.1.15，再於本機依既有流程製作清單、簽署並發佈。兩種編輯器使用同一頻道，日後發布較高版本也會影響舊版使用者。

Windows 目標為 Windows 10 22H2 / 11 x64。以 .NET SDK 10.0.401、runtime 10.0.12、Velopack 與 vpk 1.2.158 鎖版；本機 macOS 可交叉編譯和打包，真正套用更新仍須 Windows 驗收。

## 建置

在專案根目錄執行 `windows/scripts/package.sh 0.1.0`，下一版本用 `0.1.1`；Windows 可用 `windows/scripts/package.ps1 -Version 0.1.0`，`build.ps1` 與 `test.ps1` 也可直接執行。每版輸出在 `build/windows/releases/VERSION/`。腳本先 self-contained `win-x64` 發布真實 `Capto.exe`，再用 vpk 產出 portable ZIP、full nupkg 與 `releases.win.json`。它拒絕找不到真實 exe。簽署材料未提供時輸出 **unsigned**，不能誤稱為已驗證發行者。Windows 打包可傳 `package.ps1 -Version 0.1.1 -SignTemplate "...{{file}}..."` 或 `-SignParams "..."`（二擇一）接入既有 Authenticode 簽署環境；參數作單一字串傳給 vpk，不在腳本中拼接命令。沒有材料時保持 unsigned，勿把憑證或密碼放入 repo。

macOS 交叉打包的真實 ZIP 已驗到 `Root/Capto.exe` 啟動 stub、`Root/Update.exe`、`Root/current/Capto.exe` 與 `.portable`。使用者資料在 `Root/Data`，與 `current` 同層；要把整個 Root 放在可寫入位置，不要放 Program Files 或要求 UAC。從根 `Capto.exe` 啟動。Windows 實際套用與 UAC 行為仍須原生驗收。`0.1.0` 與 `0.1.1` 由相同原始碼分別以對應 `Version` / `AssemblyVersion` 建置，不能只更改 feed 版本號。

## 來源與信任

0.1.4起內建正式更新來源 `https://capto.update.kenlao.net/windows`、手動下載頁 `https://capto.update.kenlao.net/` 及 `windows/config/release-public-key.pem` 公鑰。0.1.2／0.1.3沒有內建來源，須先手動換新版一次。若存在 `Root/Data/update-settings.json`，以該檔完整覆蓋內建設定；空來源可明確停用更新，無效檔案會停用更新並提示，不自動改寫使用者設定。可選 `manualDownloadUrl` 必須是 HTTPS，只有使用者點選「手動下載」才開啟。正式只允許 HTTPS，需配置可信 RSA public key PEM。打包後 `make-manifest.py` 產出 feed 與每個套件的 SHA-256 清單；私鑰保管於 repo 外，再用 `windows/scripts/sign-manifest.sh RELEASE_DIR PRIVATE_KEY` 簽成 RSA-PSS/SHA-256 `capto-manifest.sig`。程式先驗簽 manifest 與 feed，再將已驗 feed 交給 Velopack UpdateManager；下載每個套件時和套用前再次驗證 signed SHA-256。SHA-256 保證位元完整性，RSA 簽章提供發行者信任，兩者用途不同。沒有正式公鑰就拒絕正式更新。

`LocalUnsignedTest=true` 只允許明確的 `http://localhost`、`http://127.0.0.1` 或 IPv6 loopback；僅用合成測試包。正式更新 UI 必須先保存包括正在編輯的內容與恢復檢查點，失敗或取消時不得退出；`WaitExitThenApplyUpdates` 再等待主程式正常退出，重開後從 `Root/Data` 恢復。檢查、下載、進度和錯誤由 `UpdateCoordinator` 提供，單一操作互斥，可取消和逾時。Velopack 等退出上限 60 秒，因此保存須在啟動它之前完成。啟動已設 `SetAutoApplyOnStartup(false)`，避免下載後下次啟動繞過保存回呼直接套用。`silent` 只控制更新提示，不能作為禁用 UAC 的設定；本案採 self-contained portable、`asInvoker` manifest、更新前測 Root/current 可寫，仍需 Windows 觀察確認未提權。

## R2

專用 bucket／Worker 預設為 `capto-updates`，Custom Domain 為 `capto.update.kenlao.net`。設定於 `infrastructure/update-site/wrangler.jsonc`（不包含帳號 ID，執行時透過環境變數 `CLOUDFLARE_ACCOUNT_ID` 提供），只有 GET／HEAD 公開讀取下載頁與指定的更新物件，沒有公開寫入入口、bucket listing 或 Data 內容。

實際發布流程使用 Wrangler OAuth，不需新增 S3 長效憑證：

```sh
export CLOUDFLARE_ACCOUNT_ID="<your-cloudflare-account-id>"
cd infrastructure/update-site
npm ci
npm test
npx wrangler whoami
npm run deploy
cd ../..
windows/scripts/package.sh 0.1.4
windows/scripts/sign-manifest.sh build/windows/releases/0.1.4 "$HOME/.config/capto/release-signing/windows-release-private.pem"
python3 windows/scripts/release-cloudflare.py build/windows/releases/0.1.4
python3 windows/scripts/release-cloudflare.py build/windows/releases/0.1.4 --execute
```

下一次使用新的版本號；不得重新打包或覆蓋已發布版本。正式RSA3072私鑰在repo外 `~/.config/capto/release-signing/windows-release-private.pem`（目錄700、檔案600），須由擁有者妥善備份；repo只提交公鑰，私鑰不進ZIP／R2。RSA manifest簽署不等於Windows Authenticode，目前exe仍未做發行者程式簽章。

發布腳本預設dry-run、執行前驗manifest／RSA簽章。先上傳 `windows/packages/` 的不可變ZIP與nupkg，以及 `windows/releases/VERSION/` 的不可變manifest／sig／feed；每個物件由R2取回驗SHA256後，最後更新 `windows/latest.json`。已存在但hash不同的不可變物件拒絕覆蓋，版本倒退拒絕；同一時間只執行一個publisher。Worker從pointer解析目前版本，讓固定 `/windows/releases.win.json` 等URL對應最新release，舊套件URL繼續可讀。固定metadata回 `no-store`，版本物件回長快取。跨發布瞬間的多個metadata請求仍可能碰到版本切換而驗簽失敗，App會安全拒絕，稍後重試；不放寬驗證。

以下S3腳本保留作替代發布工具，但其舊的平面物件布局不適用本次Worker的版本pointer，不要混用：

`windows/scripts/release-r2.sh RELEASE_DIR` 預設只列 dry-run 命令，不需憑證，也不會上傳。`--execute` 需明確提供 `CAPTO_R2_BUCKET`、`CAPTO_R2_ENDPOINT`、`CAPTO_RELEASE_PUBLIC_KEY_FILE` 與外部 AWS CLI 憑證，且會先核對清單未被改動及 RSA-PSS 簽章；先不可變套件物件（`If-None-Match: *`、長快取），最後短快取 manifest、簽名及 feed。公開 HTTPS 更新網域與 RSA 公鑰需在正式發行前由擁有者提供。勿提交密鑰、R2 憑證或個人截圖。

## Windows 驗收

`windows/scripts/windows-update-acceptance.ps1 -V1PortableZip ... -V2ReleaseDirectory ...` 會建立全新臨時 Root、Data sentinel 與非管理員 TCP 本機 HTTP feed，寫入僅此臨時 Root 的測試更新設定，啟動 `--update-smoke` 執行真實 Velopack v1→v2 路徑，檢查版本、恢復資料和 sentinel。以 `-Fault Offline`、`-Fault BadFeed`、`-Fault BadPackage` 可對各自的全新 Root 重跑故障注入，要求舊版與 Data sentinel 留存。不可寫和重複請求仍需原生操作驗收。此腳本尚未於 Windows 執行。IME、截圖、DPI 與 GUI 人工驗收另做；故障注入流程需逐項執行並保存證據。

正式欄位與目前放置位置如下：

| 欄位 | 放置位置／用途 |
| --- | --- |
| `sourceUrl` | 內建 `https://capto.update.kenlao.net/windows`；可由Data設定完整覆蓋 |
| `manualDownloadUrl` | 內建 `https://capto.update.kenlao.net/` |
| `publicKeyPem` | 內嵌 `windows/config/release-public-key.pem`；自訂Data覆蓋必須自行包含公鑰，不能意外繼承正式信任 |
| RSA 私鑰 | repo 外受保護的簽署環境，用 `sign-manifest.sh` 產簽名，不放 R2 或 portable ZIP |
| `CAPTO_R2_BUCKET` / `CAPTO_R2_ENDPOINT` | 發布環境，R2 bucket 與 S3 相容 HTTPS API endpoint |
| AWS profile / credentials | 外部 AWS CLI 設定，最小上傳權限；不寫入腳本或倉庫 |
| Windows signing identity | Windows 簽署環境的憑證／金鑰設定，經 `package.ps1` 的 `-SignTemplate` 或 `-SignParams` 傳 vpk |

## 交付核對與測試入口

macOS/Linux執行 `windows/scripts/test.sh`（SDK路徑可用 `DOTNET_BIN` 指定）；Windows執行 `windows/scripts/test.ps1`。核心與更新來源測試都不代表原生UI通過。測試HTTP服務使用loopback TCP，不需HTTP.sys URL reservation。

兩版產出後可用Python3唯讀核對：

```sh
python3 windows/scripts/verify-artifacts.py build/windows/releases/0.1.0 build/windows/releases/0.1.1
```

如果剛以同版本重新publish最新版本，可加 `--published build/windows/publish`，逐byte比對最新ZIP內三個Capto DLL。腳本會核對ZIP CRC／layout／runtime／x64與feed／manifest雜湊，不會替你驗證發行者簽章或Windows執行。完整交付與外部缺項見 [報告](../codex/evidence/windows/delivery-report.md)，Windows10／11逐項命令及操作證據要求見 [執行單](../codex/evidence/windows/native-acceptance.md)。更新smoke會記錄環境與v1 ZIP hash，由自己的server確認ready，並在完成時正常關閉本次臨時合成實例；如果仍開啟，先正常關閉再跑下一次。


## 歷史發布版本（2026-09-29）

Windows 0.1.6 已發布至既有 HTTPS 更新服務，包含深色介面與工具列整理，Ctrl+C 保留原行為。沿用已核對的本機 0.1.6 產物簽署及上傳，未重新打包；RSA manifest、遠端物件與公開下載 hash、C# 真實更新來源驗證通過。Mac 保持 0.1.5；Windows 原生外觀／DPI／更新套用仍待實機驗收。見 [發布證據](../codex/evidence/windows/ui-refresh.md)。

## 上一版 0.1.7（2026-09-30）

Windows 0.1.7 已發布，包含灰藍介面及中文組字暫時換行修正；Mac 同步為 0.1.7（build 7）。既有 App 可由「更新 → 檢查更新」下載及套用。16 核心／診斷、25 更新檢查、Release publish、ZIP／manifest／feed／DLL 核對通過；正式 RSA 簽章與公開 HTTPS 更新來源驗證詳見 [0.1.7 證據](../codex/evidence/release-0.1.7.md)。Windows 原生 IME／DPI／更新套用仍由使用者實機確認。


## 上一版 0.1.8（2026-09-30）

Windows 0.1.8 已發布；新增 60%–125% 可保存的介面尺寸設定，預設 85%，並修正十字框選拖曳放開左鍵需額外點擊的問題。Mac 維持 0.1.7。Windows App 可使用「更新 → 檢查更新」下載／套用，或[下載 portable ZIP](https://capto.update.kenlao.net/windows/Capto-win-0.1.8-Portable.zip)。

18 核心／設定／gesture／診斷情境及 25 更新檢查、Release WPF 打包、ZIP／manifest／feed／publish DLL 核對、RSA-PSS 簽章、R2 回讀與公開 ZIP／完整 nupkg hash 均通過；真 VerifiedSource 正式 HTTPS 驗簽與下載通過。原生縮放／DPI／滑鼠／更新套用仍需使用者 Windows 確認。[本輪證據](../codex/evidence/windows/ui-scale-and-region-release-018.md)。


## 上一版 0.1.9（2026-09-30）

Windows 0.1.9 已發布：修正固定十字游標與文字焦點交接，速拍按鈕恢復一般樣式；設定頁統一深色主題，額外文字選單列收進單行工具列的圖示「功能選單」；App 內十字框速拍完成直接載入畫布。通知區與全域快捷鍵仍背景複製，Mac 維持 0.1.7。

舊版由原「更新 → 檢查更新」安裝；新版入口為「功能選單 → 更新 → 檢查更新」。[下載 portable ZIP](https://capto.update.kenlao.net/windows/Capto-win-0.1.9-Portable.zip)。43 項既有回歸檢查、最終 WPF Release 打包、DLL／manifest 核對、RSA／R2 回讀與公開 ZIP／真 VerifiedSource 完整 nupkg 驗簽驗 hash 均通過；這些不涵蓋 Windows 真實文字、UI／DPI、游標與 update apply，原生項目仍待使用者確認。[證據](../codex/evidence/windows/editor-settings-release-019.md)。

## 上一版 0.1.10（2026-09-30）

Windows 0.1.10 已發布，修正功能選單系統模板的白色圖示底欄，文字改為向量字形輪廓描邊後填色。Mac 維持 0.1.7。使用「功能選單 → 更新 → 檢查更新」安裝，或[下載 portable ZIP](https://capto.update.kenlao.net/windows/Capto-win-0.1.10-Portable.zip)。

43 項既有回歸、WPF／XAML Release、portable／DLL 核對、RSA-PSS、R2 回讀與公開 ZIP／真 VerifiedSource 完整 nupkg 驗簽驗 hash 通過；公開核對及限制見[證據](../codex/evidence/windows/menu-text-release-0110.md)。新版選單、文字小字／縮放／DPI／匯出外觀與 Windows 原生套用仍待實機確認。


## 0.1.11 發布紀錄（2026-09-30）

Mac 0.1.11／build 11 與 Windows 0.1.11 同批發布：選中標註時複製可編輯物件，連續貼上依次偏移 20／40／60… 原圖像素；文字首次點擊只選取，再單擊框內才編輯。整圖取代前預設取消確認，確認後保存恢復點（包含已保存專案），失敗不取代。

Windows 用「功能選單 → 更新 → 檢查更新」安裝，或[下載 portable ZIP](https://capto.update.kenlao.net/windows/Capto-win-0.1.11-Portable.zip)。21 個核心情境／25 項更新檢查、正式 WPF／XAML package、DLL／manifest／RSA-PSS 核對通過；發布與公開回讀核對見 [0.1.11 證據](../codex/evidence/release-0.1.11.md)。真實剪貼簿／兩次點擊／文字焦點／IME、警告及恢復選單、更新套用仍待 Windows 驗收。

## 目前已發布版本 0.1.12（2026-10-05）

Mac 0.1.12／build 12 與 Windows 0.1.12 同批發布：圖片外建立箭咀／標註會即時擴充白色畫布，單步還原／重做、複製／拖出／PNG／JPEG 及專案／恢復保留延伸區。兩版 loader 都接受擴充 v2 與既有 v1 專案；0.1.11 及更舊不支援 v2。

Windows「功能選單 → 更新 → 檢查更新」可取得，或[下載 portable ZIP](https://capto.update.kenlao.net/windows/Capto-win-0.1.12-Portable.zip)。26 核心情境／25 更新檢查、v1／v2 Swift↔C# 雙向重存比對、正式 WPF／XAML package／DLL／manifest／RSA-PSS 及 R2 回讀／公開更新來源核對見 [0.1.12 證據](../codex/evidence/release-0.1.12.md)。Windows 實際鼠鍵／白邊外觀、DPI／IME、跨 App 貼上／拖出及 update apply 仍待原生驗收，不能以核心測試或交叉建置代替。
