# Capto 開發說明

## macOS GPUI 選單列偏好

Mac 的 capture.json 以 show_menu_bar 保存顯示偏好，缺欄位預設 false。原生端啟動時不建立 NSStatusItem。ready 和切換偏好時由 hints 命令傳送 showMenuBar，Bridge 按需建立或移除項目。語言、錄影和更新狀態只刷新現有項目。主選單、登入啟動和全域鍵獨立。Lab（app.capto.gpui.lab）和安裝版（app.capto.local）分開儲存，Windows 系統匣不變。

## 雙平台統一五區介面與自選顏色（0.1.24）

- **統一向量圖示與 Tooltip（`prototype/gpui/src/icons.rs`）**：所有 11 項標註工具與 24 項操作改由 GPUI `PathBuilder` 統一繪製，移除系統字型相依的 Unicode 符號，並搭配 `TooltipView` 顯示名稱與平台快捷鍵。
- **五區階層佈局與左欄五級視覺尺寸（`prototype/gpui/src/view.rs`、`main.rs`）**：原本三條頂列合併為 Zone 1（主操作列 `44/48/52px` `#21262F`）與精簡 Zone 2（情境與變換列 `34/37/40px` `#171B22`，僅顯示模式條、選取物件動作膠囊或目前工具標示及右側旋轉／調整尺寸），搭配 Zone 3 左側工具／尺寸／色彩欄（`120/132/144px` `#1C212A`）、Zone 4 微點陣畫布區（`#0E1116`）與 Zone 5 底部列（`34/36/38px` `#171B22`），各區以 `1px #303846` 邊界線區隔。所有可調尺寸工具（線寬 `STROKE_LEVELS`、字級 `TEXT_LEVELS`、反白筆寬 `HIGHLIGHT_LEVELS`、像素化強度 `PIXELATE_LEVELS`）改由左欄色彩區上方的 5 級視覺按鈕（`Cmd::SizeLevel(u8)`、`apply_size_level`／`current_size_level`、`mosaic_level_icon`）控制，不顯示數字與單位，既有任意數值專案自動吸附至最近一級；形狀外框／填色切換內嵌於該區塊標題列右側。移除 macOS／Windows 斷點差異（`layout_tests` 驗證 `960 × 600` 全按鈕尺寸容納與 5 級往返）。
- **自選顏色與畫布吸管（`prototype/gpui/src/color_picker.rs`、`input.rs`）**：以 GPUI `RenderImage`（BGRA 通道排列）生成 2D SV 色盤、360° Hue 條與彩色色環，`TextInput::compact_hex` 提供暗色 `#RRGGBB` 輸入。`Lab::refresh` 快取預乘 RGBA 像素以實現 O(1) 畫布吸管取樣（自動合成於白底）。即時拖曳透過 `self.preview` 預覽，提交時僅建立單步 Undo 並沿用 `style.json`（`(Brush, Vec<u32>)`）儲存。詳細規格與設計圖見 `codex/07-ui-redesign-plan.md`。

- **畫布外觸發、即時擴充預覽與透明文字編輯**：Zone 4 畫布背景直接將完整可視區 bounds 傳給 macOS `set_cursor` 與 Windows `win_cursor::update`，`#view` 全區接收滑鼠按下；`motion()` 於 `Drag::Draw`／`Drag::Change` 預覽即呼叫 `Doc::expand` 並以 `preview_frame` 偏移對齊疊繪，保持原紙張原點不跳動。macOS `CanvasText.swift` 透過 `lab_text_set_backdrop`／`lab_text_set_style` 繪製裁切底圖與同色白邊文字（克服 GPUI `NativeView` 不透明挖空限制），Windows `TextInput::annotation` 採透明底與即時字色；兩端非組字狀態下按 `Esc` 改為 `Commit` 完成文字。`icons.rs` 的圓角矩形改用真圓弧 `r = 6.2` 強化與直角矩形之區分。

- **跨螢幕高亮外框、無白邊視窗速拍與無彈窗切換（Mac＋Windows）**：macOS 新增 `Sources/MacPlatform/CapturePickers.swift`（`DisplayHighlightPicker` 沿用每屏獨立 `.nonactivatingPanel` 搭配追蹤區與全域滑鼠位置輪詢；`WindowThumbnailPicker` 採深色 3 欄卡片式 `NSPanel` 與 `withTaskGroup` 並行縮圖）。單視窗擷取統一採 `selected.frame`、`ignoreShadowsSingleWindow = true`、`scalesToFit = true` 並於輸出前執行 `MacCapture.trimWindowMargins(_:)` 裁除殘餘透明邊界，避免白邊。GPUI `Lab::switch` 移除 `w.prompt` 確認彈窗，與 `paste()` 共用 `replacements.paste` 自動保存恢復點與 4 秒「過往工作」藍點脈動回饋，支援 `⌘Z`／`Ctrl+Z` 跨切換復原。Windows 於 `windows/Capto.Windows/Services/WindowsCaptureService.cs` 同步實作透明 WPF `DisplayHighlightOverlay` 與深色 3 欄非同步 `PrintWindow` 縮圖 `WindowPicker`。

## 0.1.21 獨立設定頁

`prototype/gpui/src/settings.rs` 定義四個分頁。Session.settings 以 Option 保存目前分頁，None 為編輯器。主視窗沿用同一個 Lab，開啟前結束有效的文字編輯並停用畫布游標，設定期間隔離編輯快捷鍵，保留文件、選取和復原歷史。Esc 優先取消按鍵錄製，否則返回畫布。設定頁可用 Tab、Shift+Tab 移動焦點。

`capture.json` 的選填欄位 `reduce_motion` 在修改後儲存，舊檔未設定時保留 GPUI 預設值。語言、按鈕尺寸、快捷鍵提示和資料夾沿用既有偏好，不變更專案格式。Mac 由 settings、captureSettings 和 about 導向對應頁，macOptions 與 toolOptions 保留系統和工具快捷鍵的原生介面。Windows 通知區的設定與關於會叫回主視窗。兩端從關於頁發出 updates 命令，沿用 Sparkle 和已驗簽的 Velopack 流程。

## 0.1.20 編輯器與 Windows 錄影

兩欄工具使用 Layout 計算按鈕、色盤、可用畫布及文字輸入邊界。capture.json 新增 chinese、button_size、export_folder，舊設定預設英文小按鈕。folder 仍是影片位置。兩種操作分別經 Command.directory 傳給原生儲存面板或錄影器。language 同步選單，version 回傳實際 bundle 或組件版本。系統原生對話框沿用作業系統語言。

Windows 不再使用視窗擷取排除，避免 RustDesk 黑屏。主視窗在錄影期間最小化，RecordingPlacement 按實體像素在錄影區外尋找控制列位置。若沒有空間則先確認有效的停止快捷鍵。驗證用 Capto.Core.Tests、Overlay.Tests 及 Rust 雙端測試。

## 歷史紀錄 · Windows 錄影與箭頭游標修正（0.1.19）

Windows 框選速拍與錄影共用 WindowsCaptureService 的每螢幕 WPF 遮罩。錄影傳出該螢幕的 device name 及本地實體像素，寬高向下取偶數。錄影橋接的選區等待不可佔住命令讀取。CaptureVisibility 只在選區未完成時讓重新開啟取消選區。影片編碼器初始化前提供控制列或工作列入口，停止、取消與錯誤都要恢復視窗。通知區直接叫回編輯器及要求停止。單例重新啟動的顯示要求與檔案匯入分開處理，只有匯入等待錄影結束。

由持有 HWND 的 Rust 編輯器在錄影前請求 WDA_EXCLUDEFROMCAPTURE，將結果放進 record 的 editorExcluded，收到終止事件後清除。若橋接程序斷線，編輯器自行恢復視窗。Windows 使用與 Mac ToolCursor 一致的 40 點箭頭、(7,29) 尖端、雙層輪廓及縮放，沿用畫布箭頭路徑。Windows 使用預乘 BGRA 的 top-down DIB 及按列對齊的遮罩。

驗證包含 Capto.Core.Tests 的視窗狀態、Overlay.Tests 的雙屏選區、GPUI 的箭頭像素測試及 Windows 目標檢查。實際編碼、排除畫面、停止後檔案和跨 DPI 外觀需在 Windows 上另驗。

## 0.1.18 官網與發佈安全

- Cloudflare Pages 監看 main 的 `site/*` 並直接部署 `site`。一般 push 不會建置 App。Windows 工作流程僅手動啟動，Mac 在本機打包，正式發佈需要本機簽署。
- 官網以內建 RSA 公鑰驗證 Release 說明中的 `capto-downloads-v1` 簽章。簽署訊息是 ASCII 的 `capto-downloads-v1 X.Y.Z MAC_SHA256 WIN_SHA256`，以單一空格分隔、雜湊使用小寫、無結尾換行。只接受 immutable 正式版、嚴格較新的版本、唯一且符合標籤的附件和完整 digest。任一檢查失敗就保留內建下載資料。更新公鑰時同步調整 `site/app.js`。執行 `node --test scripts/test-release-security.mjs`。
- Windows 正式版從嵌入資源讀取更新網址與公鑰。外部設定僅能明確停用。只有測試宿主以 `CaptoUpdateFixture=true` 編譯，僅替換 CI 內解壓的舊版模擬副本。正式套件保留原宿主。詳見 [Windows 發佈](windows-release.md)。
- 新版本可以沿用相同的應用邏輯。發佈腳本檢查版本遞增、Tag 尚未建立、來源證明和雙平台簽章，固定目標 commit，不覆寫已發佈版本。舊 Worker 僅保留歷史原始碼及 Node 測試，已移除 Wrangler 套件依賴及部署命令。

## 0.1.16 雙平台發佈

Windows 以實體顯示器範圍各保留一個 Bgr32 快照，在任何遮罩出現前完成取樣。所有 WPF 視窗以 Show 顯示，共用一次選取結果，從勝出螢幕座標換算裁剪。按下滑鼠後鎖定該螢幕。Windows runner 的 windows/Overlay.Tests 使用合成雙屏與 WPF 視窗，檢查負座標選取、影像內容與取消清理。

Windows capture.json 的 keys 欄位保留單一字母相容性，新組合依 Ctrl、Alt、Shift 順序儲存。原生宿主經 RegisterHotKey 註冊成功才寫入設定。Win32 剪貼簿同時提供 PNG、白底 CF_DIB，選取標註時另附 Capto.Annotation.v1。只在明確貼上時取回標註並驗證。

Mac 發佈由 scripts/package-macos.sh 選用 CAPTO_EDITOR=gpui，從原始碼建立 Rust 主程式、Swift 平台橋接及 Sparkle，沿用 Resources/Info.plist 和 App ID。scripts/build.sh 未指定編輯器仍供舊版 Swift 開發使用。

## Windows GPUI 私下打包

Windows 以 Rust GPUI 建立編輯器，使用 `src/win_cursor.rs` 在中央可視區的實際像素範圍處理彩色游標。文字框共用 GPUI 輸入介面，依 UTF-8 分行及轉換 UTF-16 選取範圍，組字期間不提交草稿。自訂工具鍵存於 `Data/GPUI/capture.json`。Windows 原生宿主負責檔案面板、JPEG 單次選項、通知區、單例、擷取、錄影與更新。匯出沿用 Mac 的 ImageExport 協定及 Rust 原子寫入。

建置與隔離驗證見 [Windows 打包](windows-release.md)。Windows 0.1.15 已另外獲授權公開。下載頁與程式內更新共用 latest.json，Worker 只提供各平台目前版本的下載及更新物件。

## Mac GPUI 箭頭游標

Mac 箭頭工具在 GPUI 端使用一般指標作為預設值。畫布繪製時將中央捲動容器的可見範圍（含圖片四周留白，排除側欄及上下工具列）透過 GPUI 的 `content_mask().bounds` 傳給 `lab_arrow_cursor`。Bridge.swift 合併 AppKit 本機滑鼠事件及視窗焦點通知，在事件處理後核對目前位置與前景視窗，直接設定 MacPlatform.ToolCursor 的彩色箭頭。停用時只還原自身設定的游標。舊做法把游標區域放在 GPUI 旁邊的透明視圖，與 GPUI 的全視窗十字游標區域重疊，使用者仍看到十字，已移除。側欄的兩個圖示由 GPUI PathBuilder 繪製，翻譯只保留工具名稱。

## Mac GPUI 選單與成品匯出

`prototype/gpui/native/mac/build.sh` 複用 Swift 的 ImageExportFilename 和 SettingsWindowController。Mac 的 ExportCurrent 使用視窗內上次選取的格式，初始為 PNG。Bridge.swift 以非同步 NSSavePanel 取得路徑和當次 JPEG 選項，傳回 exportReady、exportCancel 或 exportFailed。Rust 的 store::finish_export 驗證格式、色彩和路徑後再以暫存檔原子寫入。只有原生面板確認的成品路徑可以取代既有檔案。拖出及另存專案仍拒絕覆蓋。匯出選項不改動 Doc、復原歷史或專案格式。

Mac 選單透過事件佇列呼叫編輯器。安裝版沿用 ShortcutPreferences 的工具設定，原生工具設定套用時重新傳送 toolKeys，Rust 將自訂組合及內建鍵用於派發和提示。擷取及錄影仍由 GPUI 的 capture.json 管理。Windows GPUI 流程見上方私下打包章節。

## Mac GPUI 畫布文字

native/mac/build.sh 一併編譯舊版 Sources/Capto/InlineTextView.swift 及 CanvasText.swift。GPUI NativeView 持有 NSScrollView，內部的 NSTextView 接收組字、選字、Return 和剪貼簿操作。src/mac_text.rs 經主執行緒同步讀回字串，非同步事件以編輯識別碼排除遲到回呼。組字中略過草稿，明確完成時先 unmarkText。Rust 處理文字標註、復原、專案及輸出。Windows GPUI 使用多行文字框，仍需實機驗證快捷鍵、組字及跨平台成品。

文字完成或取消時，Lab::finish 在釋放 NativeView 前呼叫 lab_text_prepare_detach。AppKit 將可見文字框與底圖暫存於 GPUI 下方，讓 Metal 更新前的開孔仍顯示原像素。新畫布呈現後會直接遮住暫存圖，150 ms 後移除該視圖。它不接收點擊，也不參與輸出。Rust 主程式與 Swift 橋接庫須成對建置。

可執行 `swift prototype/gpui/native/mac/test-text-transition.swift /path/to/Capto.app/Contents/Frameworks/libCaptoLab.dylib`，在離屏視窗比對移除文字框前後的像素、位置、滑鼠穿透及回收。實際螢幕的逐幀呈現須另外驗收。

## Mac GPUI 介面文案

編輯器使用 prototype/gpui/locales/en.json 和 zh-Hant.json。build.rs 檢查兩個語言的鍵並產生 tr!、tr_format! 巨集。兩套字串隨程式內建，可在執行期間切換。

AppKit 選單、擷取、錄影、快捷鍵及平台錯誤使用 Sources/PlatformContracts/MacText.swift。繁中為內建預設。其他語系可在簽署前把對應的 MacUI.strings 放入 App 的 Contents/Resources/語系代碼.lproj，保留 Foundation 格式參數。系統權限說明由 Info.plist 提供，另可用 InfoPlist.strings 翻譯。macOS、Sparkle 及系統傳回的錯誤各自管理翻譯。

## Mac GPUI 快捷鍵顯示

src/shortcuts.rs 共用編輯器按鍵對照與按鈕提示，別名保留，按鈕採主要組合。全域提示依已成功註冊的鍵更新。capture.json 新增 hide_shortcuts，缺欄位視為 false。Mac 選單透過 hints 同步顯示狀態，不重新註冊熱鍵。

## Mac GPUI 工作恢復

src/recovery.rs 以單一背景工作依次載入成品縮圖，關閉時取消待處理工作並釋放紋理。貼圖前後各建立恢復點，最多保留 20 次跨工作復原，記憶體只保留編輯歷史和識別碼，切換時從磁碟載入底圖。一般切換會重設此歷史。新編輯清除重做，延時提示用序號避免舊計時器影響下一次貼圖。縮圖功能更新前的 GPUI 版備份在 `codex/local/capto-switch-ql2tghj7/Capto.app`。

## GPUI 本機升級與回退

在專案根目錄執行 `prototype/gpui/build-installed-mac.sh`，可用 CAPTO_APP_OUTPUT 指定 build/ 下全新的 Capto.app。腳本沿用已驗簽的本機版 Info.plist、資源與 Sparkle，需同一 Apple Development 憑證。原生橋接以 CAPTO_INSTALLED 編譯，Rust 使用 installed feature。預設 cargo 與 run-mac.sh 仍建置 Lab。

先用建置版 Contents/MacOS/Capto 的 `--audit-recovery "$HOME/Library/Application Support/Capto/Recovery"` 逐份唯讀驗證。停止錄影、完成寫檔並正常退出兩個版本後，執行 `python3 prototype/gpui/switch-mac.py build/gpui/Capto.app`，路徑換成當次輸出。腳本會檢查程序、簽署要求和整包雜湊，保留原件於 codex/local，核對安裝並開啟。回退同樣先退出，再把參數換成此前輸出的備份路徑。本次原版為 `codex/local/capto-switch-he6pq1_9/Capto.app`。先將需帶回的工作另存為 .capto。

Mac 的 Capto/GPUI 與 Windows portable 的 Data/GPUI 保存新恢復點、樣式和擷取設定。舊 Recovery 保持唯讀。更新器發出 prepareUpdate，編輯器完成組字及保存後才回傳 installUpdate，忙碌或保存失敗時延後。未在公開來源上測試安裝。

Windows x64 在已安裝 MSVC、Windows SDK、Rust、.NET 10 的 Windows 桌面執行 `./prototype/gpui/package-windows.ps1 -Version $Version`，可傳入 -SignTemplate。輸出到 build/windows-gpui，未傳簽署參數只供測試。Capto.exe 啟動 Velopack、取得單例並以 stdin 轉送檔案至 Capto.Editor.exe。編輯器以 --bridge 啟動同一宿主提供擷取及更新服務。封裝不會上傳或更新公開清單。驗收缺口見 [Phase 3](../codex/phases/GPUI-phase3.md)。

## 原生舊版開發記錄

2026-10-06，Mac 0.1.14（build 14）／Windows 0.1.12。

## 工具鏈與指令

已使用 macOS 27.0 (26A428)、arm64、Swift 6.4、macOS SDK 27.0，`xcode-select -p` 為 `/Library/Developer/CommandLineTools`。最低 deployment target 為 macOS 14，尚未在舊 OS 實測。

```sh
./scripts/build.sh          # debug arm64 App bundle + Apple Development codesign
./scripts/build.sh release  # 最佳化本機版本，非公開發佈
./scripts/test.sh           # Swift Testing
./scripts/run.sh           # 沿用已有 App；不存在 bundle 才建置
./scripts/run.sh --smoke-fixture  # 僅在沒有既有 App 時載入合成示範
```

App 輸出為 `build/Capto.app`，bundle ID 固定 `app.capto.local`。建置預設選用鑰匙圈內唯一有效的 Apple Development 簽署身分；若有多個，需透過 `CAPTO_SIGN_IDENTITY` 指定 SHA-1。沒有合適憑證時會停止，不降級為 ad-hoc。私人 team／憑證不寫入共用設定。建置前必須正常退出同一輸出位置的 Capto，腳本會拒絕覆蓋仍在執行的 bundle。App 未 sandbox；圖片／剪貼簿仍本機處理，網路僅供更新檢查及下載，不背景讀取或上傳剪貼簿。

## Mac 本機功能的預設交付流程（2026-10-07）

依 [專案協作規則](../AGENTS.md)，Mac 本機功能或介面修正完成並通過相關驗證後，直接建置、更新本機 App 及重開，不另外等待 build／安裝批准。純文件修改不觸發此流程；本次使用者另有指示時優先遵循。

1. 確認既有 App 行程與安裝路徑，目前為 `/Applications/Capto.app`；保留既有工作與設定。
2. 將本機產物建置到另一個輸出位置，例如 `CAPTO_APP_OUTPUT="$PWD/build/local-mac/Capto.app" ./scripts/build.sh`，先驗證建置與簽署，不覆寫執行中的 App。
3. 正常退出舊版並保存工作，確認主行程已結束；錄影／寫檔未完成時先等待，關閉視窗不等於退出。
4. 保留舊 bundle 至忽略的 `codex/local/` 備份，驗證 staged bundle 後替換安裝位置，失敗則還原。核對安裝後簽署與建置產物一致，不清除專案／恢復資料。
5. 從同一安裝位置開啟新版、取回更新前工作並維持單一實例；分開記錄程式驗證、建置安裝與原生操作證據。

此預設只限 Mac。Windows 不自動建置或更新；正式版本號、公開 ZIP／appcast、R2、feed／latest pointer 及網站部署均不屬於本機交付。只有使用者明確要求本次發布／deploy 時才執行，過往發布授權不延伸至後續本機功能。

## Mac 設定元件與錄影資料夾（2026-10-07 本機新版）

`SettingsWindowController` 由 AppController 持有，重用單一 NSWindow／NSTabViewController；一般、擷取、錄影、工具、更新各自是 SettingsPane view controller，SettingsGroup 負責組內佈局，可捲動的內容支援後續擴充。一般設定與資料夾即時套用，快捷鍵透過各分頁獨立套用。AppController 以 Actions closures 提供服務操作，保留既有 UserDefaults keys、全域 Carbon 註冊失敗保留舊鍵與工具鍵唯一性檢查。App 主選單的 `showSettings` 使用 keyEquivalent `,`／command；工具設定入口開啟相同視窗的工具頁。

`MacPlatform.RecordingDestination` 將自選資料夾絕對路徑保存於 `recordingDirectoryPath`。目前 App 未 sandbox，因此不需要 security-scoped bookmark；未設定時才解析 Foundation Downloads，選擇與開始均檢查存在／目錄／可寫。自選目錄失效不靜默 fallback，也不自動重建被移除的目錄。AppController 在選區前解析並 snapshot 至 `ScreenRecordingOptions.outputDirectory`（optional URL，nil 供既有呼叫沿用 Downloads）；MacScreenRecording 在開始時再檢查，RecordingWriter 的實際開檔仍為最終寫入驗證。路徑變更只影響下一段錄影，不搬移既有成品，完成／Finder reveal 使用實際 output URL。新增測試使用隔離 UserDefaults suite 與 temporary directories。

## Mac 區域錄影（R1，0.1.14 已發布）

使用者 2026-10-06 授權 Mac 先行。錄影與單張 `CaptureService` 分開，不擴充 `CaptureMode` 或 `.capto` 文件格式。EditorCore／EditorSession／RecoveryStore 不持有影片或串流；MacPlatform 負責 ScreenCaptureKit SCStream、AVAssetWriter、輸出檔與 frame queue，Capto 負責十字框入口、選項及停止 UI。

最低 macOS 14／arm64 不變，影片為 MP4／H.264，最高 30fps；靜音預設不加入音訊擷取，系統聲音選項使用 AAC，排除 Capto 自身聲音，不加入 microphone output。選區使用單一顯示器 logical points，依 SCK pixel scale 換算影片像素，編碼尺寸對齊偶數，超大選區等比例縮至長邊最多 4096 像素。錄影服務契約位於 `PlatformContracts/ScreenRecording.swift`，Mac 實作位於 `MacPlatform/ScreenRecording.swift`，`MacCapture.selectRecordingRegion()` 使用 `RecordingRegionPicker` 在每個 NSScreen 建立 overlay，重用 RegionView；以實際開始框選的 overlay displayID 與 display-local 左上座標回傳，啟動位置僅決定初始鍵盤焦點。新螢幕起點會清除其他屏未完成的兩次點擊選區，完成／Esc 一次關閉所有 overlay。每個原生 overlay 以指定 NSScreen 的零起點 contentRect 建立，再核對全域 frame；`RegionView` 使用 `.activeInActiveApp` 游標追蹤，進入另一屏時切換鍵盤焦點並維持十字。`.activeAlways` 不可與 `.cursorUpdate` 合用。錄影 overlay 使用可成為 key 的 `.nonactivatingPanel` NSPanel、`.floating` level、isFloatingPanel=true、becomesKeyOnlyIfNeeded=false；collectionBehavior 包含 canJoinAllSpaces／fullScreenAuxiliary／canJoinAllApplications／stationary，ignoresMouseEvents=false、hidesOnDeactivate=false。只檢查 NSWindow.isVisible 不足以證明副屏真正顯示；原生需另核對 WindowServer on-screen、active Space／occlusion 及事件落點。Debug build 記錄 present／enter／mouseDown 的幾何、active／frontmost PID、activeSpace／occlusion／key／mouse routing metadata，不擷取畫面。系統 Downloads 預設目錄由 Foundation 解析，不寫死帳號路徑；本機新版可自訂錄影資料夾，每次輸出用唯一名稱。

框選完成直接呼叫 start，聲音選項在工具列預先選擇並於開始框選前 snapshot，當次 App 啟動預設 false，不寫入偏好。錄影／處理期間停用聲音開關。`RecordingInfoView` 保留最新成功影片 metadata，使用 AVURLAsset 讀實際 duration／naturalSize，FileManager 讀 bytes；缺失欄位顯示未取得，Finder reveal 使用 NSWorkspace.activateFileViewerSelecting。`RecordingInfoView` 的 hitTest 將資訊文字／空白處導向整條 bar 的 NSDraggingSource，保留 folderButton 的點擊。允許背景首拖，移動 3 points 才建立 copy-only 拖曳，使用 NSURL pasteboard writer 傳現有成品 fileURL，由 AppKit 提供標準檔案拖曳表示，不讀入整段影片、不改全域剪貼簿、不移動原檔；完成前沒有可拖出的 URL，檔案已移動／刪除則提示。資料僅在本次 App 執行期間保留，不加入圖片恢復格式。

停止快捷鍵固定 ⌘⇧5：獨立 MacHotkey instance 在框選完成、串流啟動前以 `kEventHotKeyExclusive` 暫時註冊，idle／停止寫檔／失敗時解除；不改系統快捷鍵偏好、不加入 event tap 或額外權限。速拍仍拒絕 symbolic conflicts。每個 Carbon registration 使用跨 instance 唯一 ID，handler 解析 EventHotKeyID 並只處理目前自己的 signature／ID，其他或 stale events 回傳 eventNotHandledErr。註冊失敗不阻止錄影，UI 明示改用停止按鈕。

錄影、停止及完成寫檔需保持狀態序列化；第一個有效 video sample 作為時間基準，停止時延長最後完整畫面至停止時間，處理靜止桌面只有 idle samples 的情況；有編碼 backpressure 時短暫等待尾幀可寫，再完成 writer 才回報路徑。未完成輸出僅可清理該次建立的檔案，不能刪除同目錄其他影片。重啟／更新安裝／退出須先處理錄影，避免留下無法播放的 MP4。合成 buffers 的影片／音軌檢查與真實 SCK／TCC／native 操作分開記錄。

本輪新增功能已於 Mac 0.1.14 發布；發行套件不替換正在執行的使用者 App。產物、簽署及公開核對見 [0.1.14 發布證據](../codex/evidence/release-0.1.14.md)，原生驗收範圍見 [R1 證據](../codex/evidence/macos-region-recording.md)。

## Mac 更新

Capto executable 透過 Swift Package 使用固定 Sparkle 2.10.0；EditorCore、Application 及平台契約不依賴 Sparkle。`scripts/build.sh` 複製 framework 與授權文件，從內至外重簽 XPC／Autoupdate／Updater.app／framework／主 App，並加入 `@executable_path/../Frameworks` rpath。`Package.resolved` 必須保留。

`Info.plist` 設定正式 HTTPS appcast、公鑰、強制 signed feed／解壓前驗證。自動檢查開啟，靜默自動安裝關閉；Capto 及選單列都有「檢查更新…」，由 Sparkle 呈現下載／安裝 UI。`shouldPostponeRelaunchForUpdate` 先提交文字、checkpoint、保存 RestartStore 快照及原子 `pending-update.json` UUID，再鎖定編輯並呼叫安裝 callback；忙碌或保存失敗可從「繼續安裝更新」重試。更新失敗清除 marker 才解鎖，清除失敗保持鎖定並提供重試。新行程從 marker 恢復文件、projectURL 與 dirty，成功 checkpoint 後清 marker／快照。Undo／Redo、選取與縮放不跨行程保存。

Mac 與 Windows 同用私有 `capto-updates` R2 bucket、Worker 及自訂網域，但各自使用 `macos/latest.json`／`windows/latest.json`。Mac ZIP 及版本 appcast 不可變，固定 appcast `no-store`；發布先驗簽、上傳並回讀驗 hash，最後切 pointer。私鑰只在 repo 外，完整操作見 [Mac 發布指南](macos-release.md)。開發簽署與更新 Ed25519 驗證不等於 Developer ID／Apple 公證；目前未公證。

本機只有 Command Line Tools，沒有 XCTest，測試使用隨工具鏈提供的 Swift Testing。`scripts/test.sh` 會從 `xcrun --find swiftc` 推導 TestingMacros 插件位置並顯式載入，處理 CLT 27 增量新增測試檔時偶爾漏載插件的問題；沒有該插件路徑則使用工具鏈預設。請使用腳本，不依賴本機快取恰好讓裸 `swift test` 成功。SDK linker 會顯示缺少 `CommandLineTools/Developer/Library/Frameworks` 等搜尋路徑的警告；實際建置與測試通過，不需更改全域 Xcode 設定。

原方案的 Xcode App target 改為 Swift Package executable 加可重現 bundle 腳本，避免把完整 Xcode 當本機必要條件。可用 Xcode 開啟 Package.swift，但目前沒有 `.xcodeproj`。

重新載入必須先正常退出目前 Capto，再啟動；run 不會自動終止使用者的未保存工作。LaunchServices、Info.plist 與啟動時的 bundle ID 檢查共同防止重複 App。

App 內「重新啟動」經 `AppRelaunchService`／`MacAppRelaunch` 執行。先完成文字編輯與 recovery checkpoint，再以 `RestartStore` 在 Application Support/Capto/Restart 的獨立 UUID 目錄保存文件、來源、原 projectURL 與 dirty 狀態；快照寫入或 helper 啟動失敗均不退出。`Resources/relaunch.sh` 以獨立參數接收 PID、bundle 路徑、token，等待原 PID 結束後才 `open --args --resume-restart <UUID>`，最多等待 30 秒，不終止行程，也不使用 `open -n`。建置時將 helper 複製至 bundle Resources 後簽署。

新 App 驗證並載入快照，恢復目的地與 dirty 狀態，成功後只刪除該次交接快照。原專案與 recovery 版本不被刪除；載入失敗保留快照。Undo／Redo、選取與觀看縮放不跨行程保存。此流程重啟目前已建置的 bundle，不執行編譯。

App 圖示母檔為 `Resources/AppIcon/AppIcon.png`（1024×1024，透明外框），採用使用者選定的藍底白色 C／游標設計。`scripts/build-icon.sh` 透過系統 sips 產生 16–512pt 的 1×／2× 圖片，再用 iconutil 打包；`build.sh` 在簽署前把 ICNS 以 `AppIcon-<內容雜湊>.icns` 放進 bundle Resources，並把實際檔名寫入 bundle 的 `CFBundleIconFile`，使圖片變更能更新系統圖示快取的資源路徑。建置後 touch bundle 並以 `lsregister -f` 更新該 App 的 LaunchServices 註冊；啟動時直接從 bundle 載入 ICNS 至 `NSApp.applicationIconImage`，避免執行中的 Dock 圖示依賴舊的註冊快取。更新母檔後，先正常退出 App，再重新 build 並啟動即可，不需 Xcode asset catalog。

## 模組

| 模組 | 責任 |
| --- | --- |
| EditorCore | 純 Foundation 資料、座標、標註、驗證、History；無 AppKit／SwiftUI／ScreenCaptureKit |
| PlatformContracts | Capture、Clipboard、Renderer、Hotkey、DocumentStorage 介面，以及平台無關的圖片／擷取資料 |
| Application | EditorSession：開啟、原子有效編輯、擷取成功後替換、歷史、輸出與保存狀態 |
| DocumentStore | `.capto` 包、版本／資源路徑／大小檢查、同磁碟 staging 與安全替換、恢復版本 |
| MacPlatform | ScreenCaptureKit、原生框選、AppKit 渲染、ImageIO 編碼／sRGB 正規化、剪貼簿、Carbon hotkey |
| Capto | AppKit MacUI、主視窗／選單、畫布輸入、原生文字編輯與檔案對話框、使用案例組合 |

Windows 僅保留資料與介面邊界；Mac renderer／UI 仍須移植，並非直接跨平台編譯。

## 工具面板與狀態同步

macOS 0.1.11 的 `CanvasView.copy/paste` 分別派送至 `AppController.copySelection/pasteContent`；NSTextView first responder 的標準文字複製／貼上保持原路徑。選中物件時 `MacAnnotationClipboard` 寫入版本 1 的 `app.capto.annotation` JSON（單一 Annotation，無底圖、無 PNG fallback）；僅明確貼上時讀取，限制 16 MiB 並以 Document 驗證物件。未知版本／無效資料直接報錯，不退回圖片取代。貼上產生新 UUID；AppController 以 documentID＋MacAnnotationClipboard.changeCount 記錄成功貼上次數，原圖座標依次偏移 (20,20)、(40,40)、(60,60)…，重新複製／剪貼簿變更或切換文件後重置。只有 session.edit 成功才增加次數，以單次「貼上標註」History 提交；未選中物件的 ⌘C、⇧⌘C 與頂部按鈕仍使用完整 renderer／MacClipboard PNG+TIFF。兩種剪貼簿類別可注入 NSPasteboard，測試使用私有 pasteboard，不改使用者剪貼簿。

`prepareDocumentReplacement` 是開檔／拖入／恢復開檔、圖片貼上及速拍到編輯器的共同 gate：有文件時先以預設「取消」的 NSAlert 確認，完成文字後無條件寫入 RecoveryStore（包含已保存文件），成功才可呼叫 session.open 並清除舊 History；保存失敗不取代。圖片／專案先解碼驗證，再詢問。背景框選不經此 gate。既有清除畫布確認改用 `checkpoint(forceRecovery:true)`，確保已保存文件也符合恢復點提示。`replacementConfirmation` 允許測試注入 modal response；原生預設使用 NSAlert.runModal。驗證見 [macOS 標註剪貼簿與取代保護](../codex/evidence/macos-clipboard-replacement.md)。

工具列及「檔案」選單共用 `AppController.newBlankCanvas`。先建立 1200 × 900 px 的不透明白色 PNG，再經 `prepareDocumentReplacement` 保存目前文件，最後以 `EditorSession.open` 開啟新工作並寫入恢復點。白色底圖與匯入圖片共用文件格式和輸出流程。切換後使用 AppKit 短淡入，遵循系統的減少動態效果設定。

0.1.11 的 Windows 同步行為由 `Capto.Core/AnnotationClipboard.cs` 的 `AnnotationClipboardCodec`／`AnnotationPasteSequence`／`TextClickInteraction` 提供純模型規則。private `app.capto.annotation` v1 JSON 限制 16 MiB，以嚴格 CaptoJson document reader 驗證嵌套 Annotation；WPF DataObject 使用原始 MemoryStream（不把 byte[] 當序列化 object），拒絕無效 payload 且不退回圖片取代。MainWindow Ctrl+C/V 選中標註優先，Ctrl+Shift+C/V 固定整圖，TextBox 焦點保持標準文字操作。GetClipboardSequenceNumber 在讀取前後核對；documentID＋sequence 決定 20／40／60… 原圖偏移，Edit 成功後才計數。EditorCanvas 先記錄 selected，再在無拖曳／無 handle 的 mouseUp 判斷第二次點擊編輯；不依賴 double-click。

Windows `PrepareDocumentReplacement` 共用預設 Cancel 的 MessageBox，說明 Ctrl+Z 不能還原整圖取代與恢復入口，確認後 FinishText＋TryCheckpoint(force:true)；Open／拖入／圖片 paste／恢復及 toEditor capture 取代前都經此 gate，背景 capture 不經確認。速拍的確認在成功取得圖片之後、SetDocument 之前；Mac 則在開始速拍前確認。清除畫布也 force checkpoint。Open 回傳成功／取消，恢復對話框僅在成功後更改 path／dirty。21 個核心情境涵蓋 codec／驗證／副本 UUID／History／連續 offset 與文字選取 policy，25 項更新檢查及 WPF crossbuild 通過；Windows 原生剪貼簿、焦點及對話框尚待驗收。[0.1.11 發布證據](../codex/evidence/release-0.1.11.md)。

`Capto/ToolSidebar.swift` 承載 AppKit 工具格、選取繪製、輔助使用名稱／狀態、操作提示與依工具變動的樣式面板。11 個工具直接可見，取代原本沒有 active state 的群組 NSPopUpButton；ToolTile 使用 NSButton toggle 語意，額外繪製高對比邊框、勾號與底色，不依賴系統灰色 bezel 表現選取。

`CanvasView.tool` 是目前繪圖工具來源，`AppController.chooseTool` 對所有按鈕／選單／快捷鍵使用同一條路徑，清除舊物件選取後刷新側欄。`updateToolSidebar` 區分 active tool 與 inspected object，編輯事件／選取事件／樣式還原／快捷鍵更改都同步更新；底部檔案狀態不影響工具指示。

ToolSidebar 的 style callback 只修改被操作的欄位，填色會從選取物件回填。反白的寬度乘 4 以符合 renderer，UI 再反換回模型參數；並未改變文件格式。點同一工具仍維持單選；選取沒有物件時只顯示說明。

`RecentAnnotationColors` 以本機 UserDefaults 保存最近 10 個色票，使用 8 位元 sRGB／Alpha 作為去重依據，保留原樣式精度。成功選色及新建彩色標註會將顏色移至首位。首次升級可由既有的最近工具樣式帶入一個色票。原生色井及色票共用樣式套用流程，改變既有標註的顏色可單步還原。色票以 AppKit 按鈕提供焦點、選取外框及短縮放回饋，遵循系統的減少動態效果設定。

Mac 反白選取框使用 `AnnotationInteraction.selectionBounds`，依 renderer 相同的平滑曲線、四倍線寬、butt cap／round join 計算 stroked path 範圍；控制點使用該範圍的對角。`bounds` 及模型路徑範圍保留原義，避免畫布擴充重複加入筆刷半徑。CanvasView 拉反白控制點時將滑鼠位移套至原路徑角，避免外框與中心路徑的偏差導致筆畫跳位；不縮放筆刷粗度。

尺寸控制使用 `LiveValueSlider`，`isContinuous = true` 在 AppKit tracking loop 內持續更新顯示數值及 tooltip；滑鼠追蹤期間僅更新側欄暫存樣式，`mouseDown` 返回後才派送一次提交 action。鍵盤與輔助使用 action 直接提交。避免每個中間位置觸發 renderer、UserDefaults 或 History；反白數值由實際四捨五入後的模型尺寸換算，避免放開時數字跳成另一個值。

側欄是可捲動的固定 216pt 面板；預覽可用寬度相應減少。空白畫布在首度 layout 完成與清除文件後重新計算視口，避免初始 0 寬度導致提示被裁切。驗證紀錄見 [工具列重設計](../codex/evidence/sidebar-redesign.md)。

## 座標、變換、渲染

原圖左上角是 `(0,0)`，單位是原圖像素。物件永久留在這個座標系。Document 記錄 crop（可延伸至原圖外的可見畫布矩形）、quarterTurns（0–3）、最終輸出尺寸；`outputPoint`／`sourcePoint` 是共同正反轉換。先套可見畫布／裁剪，之後旋轉，最後縮放；從目前視圖裁剪時先反轉換回原圖。

Canvas 的 zoom 只在 UI。輸出 CTM 由三個基準點計算，同一個 MacRenderer 用於畫布、PNG／JPEG、剪貼簿與拖出。預覽最多 2400px、拖曳時 1600px，成品使用完整輸出尺寸。原圖解碼快取按 Data 值復用。

固定順序為底圖 → 像素化底圖區域 → 非像素化物件的堆疊順序；整體再經文件變換。像素化不遮蔽後加的解說文字。文字先畫白色輪廓，再填彩色字，避免白邊吃掉中文字筆畫。成品不包含選取 UI 或原圖 metadata／附件。

輸入 ImageIO 先檢查尺寸、套用 EXIF 方向，再透過 sRGB CGContext 轉換像素，非只更換色彩標籤。JPEG 明確畫底色；PNG 保留 alpha。專案載入後由平台圖片解碼再次驗證資源可解碼與像素尺寸符合 Document。

## 直接操控與畫布文字

`CanvasView` 在所有非裁剪工具優先測試已選物件控制點，再由上至下測試物件本體；Option 略過命中以新增重疊標註。3pt 拖曳門檻區分文字點擊與移動。文字本體在 mouseDown 先記錄是否已選中；首次點擊只選取，再次點擊已選中物件且 mouseUp 無拖曳／無控制點才進入編輯。這不依賴 event.clickCount 或雙擊時間；控制點優先與文字拖曳保留。`MacPlatform/AnnotationInteraction` 將實際路徑轉換到 view points，再擴大 10pt 命中範圍；端點有 12pt 半徑，保留縮小、旋轉與非等比尺寸下的可操作性。箭頭多邊形與 renderer 共用；空心圖形僅命中邊緣，文字使用平台字型的實際多行尺寸。

`ToolCursor` 使用自行繪製的 40pt 向量 NSImage 建立 NSCursor，不依賴 Skitch 資源。Canvas 快取目前工具／顏色游標，切換時失效；cursor rect、tracking area 的 cursorUpdate／mouseMoved／進出事件及修飾鍵共同更新。文字編輯區、控制點、物件拖動與空白鍵平移優先於工具游標；可擴充畫布的工具在圖片外保留工具游標。

### macOS 自動擴充畫布（0.1.12）

`Document.expandCanvas(toInclude:)` 在純核心按 source-space bounds 擴大 crop，以目前旋轉後 X／Y 輸出比例重算整數尺寸；sourceWidth／sourceHeight、原圖 Data 及物件座標不改。新增 optional `imageClip`：nil 保持舊文件規則，首次擴充時記錄當時可見的原圖區；後續裁剪收窄 clip，避免再次擴充露出已裁掉的原圖。crop 可有負座標；clip 必須位於原圖內，擴充 crop 單邊 ≤16000、輸出 ≤40MP。超限交由 `EditorSession.edit` 驗證拒絕，History／source 不變。

`AnnotationInteraction.expandCanvas(_:for:)` 共用實際箭頭翼／文字 bounds、描邊粗細及兩個輸出像素的防切邊間距。箭頭、文字、形狀、線、pen／highlight 可擴充；pixelate／crop／select／legacy stamp 不擴充。新增／移動／調整、文字提交／草稿恢復、方向鍵、標註貼上／複製及樣式修改皆在原 edit transaction 內擴充；刪除不收縮。

本機 Mac 的 `CanvasView.imagePadding=48` 共用於 imageRect、resizeCanvas 及 AppController.fitImage 的雙側留白；固定 view-point 尺寸不隨 zoom 縮小。drawImageSurround 以 even-odd clip 排除圖片，僅在 visibleRect／dirtyRect 的 48pt 外圈畫24pt淺灰／近白棋盤格（0.86／0.95灰階），低對比且固定觀看尺寸，不影響 renderer、輸出、document crop 或透明棋盤格。外圍單击在完成文字後清 selected，使既有 copySelection 回落整圖複製；文字圖外新增需 Option-click，其他可擴充工具延至超過 3pt 拖曳才建立 draft。crop／標註控制點及 space pan 仍優先處理，事件繼續依 committed imageRect 換算。

`CanvasView.draftDocument` 只建立暫存預覽，事件座標固定依 committed document／imageRect 換算，`previewRect(for:)` 把擴充 crop 映回原 view transform，避免上／左擴充讓箭頭跟滑鼠漂移。8pt 箭頭門檻在擴充前判斷，Esc／誤點／拉回取消不改歷史；放開後才提交一次。文字完成前由 inline editor 顯示，完成後才更新正式畫布。`MacRenderer` 在 CTM 下以 even-odd 區域填白，原圖及像素化限於 imageClip，標註在擴充畫布合成；原圖 alpha 保留。預覽、完整 PNG／JPEG、剪貼簿、拖出與專案縮圖共用 renderer。

擴充專案由 `ProjectStore` 寫 manifest v2，讀取接受 v1／v2 並檢查 version 與 imageClip 是否一致；未擴充仍寫 v1。Mac／Windows 0.1.12 loader 均接受 v1／v2；0.1.11 及更舊 loader 會拒絕 v2，避免忽略 clip 而顯示原本已裁去的圖片內容。雙平台 v2 模型／原圖 bytes 往返由真實 Swift／C# 存取器驗證，GUI 交互編輯仍待驗。RecoveryStore 與 RestartStore 使用同一 ProjectStore；原圖資源格式／路徑保持原樣。測試見 `CanvasExpansionTests` 與[本輪證據](../codex/evidence/macos-canvas-expansion.md)。

`AnnotationInteraction.arrowPoints` 共用於 renderer、命中區與選取 bounds；尾部半寬 0.08w、肩部 0.65w，短箭頭以 length/6 限制 w，避免大線寬短箭變成扁三角。`canCreateArrow` 使用 document.outputPoint 後的距離乘 zoom，需達 8 view points；Canvas 新增預覽及 mouseUp 共用判斷，mouseUp 取實際放開位置，且需有拖曳事件。既有物件的移動／端點編輯不套新增門檻，取消不呼叫 session.edit。文件格式不變，原有箭頭也套用新外觀。

針對性驗證：`./scripts/test.sh --filter 'InteractionTests|RendererTests'`。如需檢查向量游標圖片，先建立輸出目錄，設定 `CAPTO_CURSOR_PREVIEW_DIR` 後執行 `--filter toolCursorsHaveVisibleArtworkAndDrawingHotspots`，會輸出各工具 PNG；此圖片檢查不等同實機游標切換驗收。

`InlineTextView` 是 Canvas 的原生 NSTextView 子視圖，獨立 UndoManager 保留選字、貼上與 IME 組字。父容器以原圖座標的字級、文件旋轉及兩軸縮放定位。編輯中使用清楚的彩色字，完成後 renderer 套用白邊／陰影；不使用文字 NSAlert。無組字時 ⌘Return 完成、Esc 取消；普通 Return 換行。失焦、工具／文件切換、輸出、保存及正常退出會先提交，有效修改只有一個文件 History 步驟。超過 10,000 字的輸入會被拒絕。

`recoveryProject()` 合併正在輸入的草稿但不改 History，保留既有物件的堆疊順序。textChanged 的 0.8 秒 timer 呼叫不結束編輯的 checkpoint，取消後重新寫入已還原內容；正式操作的 checkpoint 則先完成文字，避免讀到舊文件。未改專案 schema 或 EditorCore 平台邊界。驗證見 [直接編輯紀錄](../codex/evidence/direct-edit.md)。

## 文字框自動適應與圖章移除

`Tool.available` 排除 stamp，側欄、工具選單及快捷鍵設定使用此清單／對應 11 工具格，chooseTool 也拒絕 stamp。移除圖章設定與建立／編輯路徑；`Tool.stamp` 和舊 renderer 僅為 `.capto` 讀取／輸出相容保留，互動命中會跳過它，避免繼續提供圖章編輯功能。

文字的 `points` 單點表示既有自然排版，兩點表示左上／右下文字框；`Annotation.textBox` 為計算屬性，不新增 JSON 欄位。舊單點文件保持原排版，第一次拖角才建立文字框。框單邊 8–16000 原圖像素；字級允許 0.1–512 以容納較小框，手動字級滑桿的下限會適應已縮小的文字。

`MacPlatform/TextLayout` 共用段落／字型、換行測量、內距和二分搜尋，找出框內可容納的最大字級，保留手動換行。Canvas 四角縮放固定對角、禁止翻轉；每次從原物件重新計算，拖動 draft 即時預覽，mouseUp 單步提交。編輯完成及恢復快照重新 fit，重新輸入時沿框寬換行，完成後再適應高度；不在 IME 組字期間重設字型。手動字級修改會同比例改框再 fit。Renderer 以相同 content rect、排版選項及白邊繪製，clip 到外框；選取 bounds／hit／handles 共用同一框。控制點改為最近者優先，以免縮小時容差重疊命中錯角。

文字框沿原圖座標儲存，因此現有 crop／旋轉／非等比輸出轉換與 History／ProjectStore 可沿用。新文字框檔案應使用新版 Capto 開啟；舊版不理解兩點的自動換行語意。測試見 TextBoxTests，包含中英文換行、四角固定錨點、尺寸與內容改動的 fit、旋轉／縮放命中、序列化及 renderer 範圍。

## 裁剪互動

`EditorCore/CropSelection` 是純資料的暫存裁剪框，以目前輸出像素為座標；八個 Handle 沿畫面方向調整，整框移動保持尺寸，數字輸入與拖曳限制在輸出邊界內。尺寸量化到整數輸出像素，最小值同時確保回到 source space 後至少一個原圖像素，避免放大圖片上看似有效卻無法套用的微小裁剪。`sourceRect(in:)` 在提交時才反轉換，支援 crop／90 度旋轉／非等比輸出組合。

`CanvasView` 進入 crop 時建立全圖選框，按下時保存 cropOriginal，後續每次拖曳從同一起始幾何計算，防止 delta 累加。優先命中最近控制點、邊線，再判斷框內移動／框外重畫；固定 view-point 命中範圍。暗化遮罩、三分線和八個白色控制點只畫在 UI。CropBar 取代正常上方操作列，提供即時寬高、數字輸入及取消／套用；文字框內 Return 提交尺寸，畫布 Return 套用，Esc 取消。

預覽不呼叫 session.edit，套用只提交一次「裁剪」，取消／換工具不改 History。套用／取消返回先前工具；文件或變換發生變更時重建選框，避免舊座標套到新文件。PNG／JPEG 共用既有 Document crop，不會輸出裁剪控制 UI。針對性測試包含 CropTests、CoreTests、InteractionTests、RendererTests。

## 擷取、快捷鍵

使用 [SCScreenshotManager](https://developer.apple.com/documentation/ScreenCaptureKit/SCScreenshotManager/captureImage%28contentFilter%3Aconfiguration%3AcompletionHandler%3A%29)，只有速拍才擷取圖片；使用者進入App時亦可查詢ScreenCaptureKit的可用內容以驗證權限，但不擷取或保存螢幕圖片。`CGPreflightScreenCaptureAccess` 僅供狀態查詢，不作為擷取前的硬性阻擋；以實際 SCK 結果為準，只把 `SCStreamErrorDomain/userDeclined` 映射為權限錯誤，其餘錯誤保留原始資訊。從 ad-hoc 切換至開發憑證後，使用者可能需在系統設定移除舊 Capto 項目，加入目前 `build/Capto.app` 並重新授權一次。不要以 `tccutil reset All` 或修改 TCC 資料庫處理。

自身 application 排除於顯示器擷取；UI 視窗在擷取期間隱藏，完成或錯誤時恢復。框選視窗關閉後等待 compositor，再取單張圖片。

`SCStreamConfiguration.backgroundColor` 在 SDK 是 `assign CGColorRef`；不得指定短生命週期的 `NSColor.cgColor` 後跨越非同步等待。此處保留 SCK 預設透明背景；回歸測試在 autorelease pool 結束和 async suspension 後複製實際 configuration，覆蓋曾發生的 `CGColorCreateCopy` 崩潰路徑。

macOS 邏輯點與輸出像素透過 `SCContentFilter.pointPixelScale` 換算，CaptureResult 使用 ImageAsset 回傳實際 CGImage 尺寸，核心不做第二次 Retina 縮小。

視窗選擇目前採 SCShareableContent 清單加 App／標題選單；沒有採用 SCContentSharingPicker。理由是單次 capture 能直接使用明確的 desktopIndependentWindow filter，無需維持串流與 picker observer；此選擇的視窗辨認／陰影體驗仍需真實速拍驗收，不能稱作官方 picker 已測。

Hotkey使用Carbon RegisterEventHotKey，預設停用；新版設定可錄製組合，檢查系統／內部保留與工具重複，註冊失敗保留原設定。內部工具鍵仍為⌥⌘字母。其他App沒有註冊到系統、只在自己視窗處理的快捷鍵無法完整列舉，不承諾偵測所有衝突。

## 文件與保護

`.capto` v1（一般文件）／v2（含擴充畫布）：

```text
manifest.json          version / documentID / 固定 asset 相對路徑
assets/original.png    正規化 sRGB 原圖
document.json         文件、物件、順序、crop / rotation / output 設定
preview.png            可選 640px 成品縮圖
```

資源路徑固定為 `assets/original.png`，load 會解析 symlink 並要求留在包內。Mac／Windows loader 接受 v1／v2，未知版本拒絕；既有 v1 文件不需遷移，首次擴充並保存才寫 v2。manifest ≤64 KiB、document ≤32 MiB、原圖檔 ≤256 MiB；原圖／輸出單邊 ≤16000、總像素 ≤40M；物件 ≤10000、單筆點數 ≤100000。

寫入先在目標父資料夾建 staging，完整寫入並回讀驗證，之後 `FileManager.replaceItemAt` 或 move；失敗不把半套資料當成功。無效模型在任何寫入之前拒絕。

History 儲存共享原圖以外的 Document 值快照，Swift Copy-on-Write 不會逐步拷貝整張 raster；上限 100 步與 32 MiB 序列化狀態估算。這是估算預算，不是實體記憶體硬限制。取消、匯出、複製與觀看倍率不建立歷史；原生文字組字由 NSTextView 自行處理，完成畫布文字編輯時單步提交。

恢復採主執行緒同步序列寫入，0.8 秒 debounce，沒有背景舊快照覆蓋新資料的競爭；切換／結束需同步完成。有效目前版本先存為 previous，再寫最新；損壞 latest 不覆蓋 previous。正常保存正式專案後清除同 ID 恢復副本；修改中的文件與尚待同步的文字恢復快照會 checkpoint。恢復載入後標成未正式保存。

2026-10-05 Mac 0.1.13：`RecoveryStore.maximumWorks` 預設 20，按文件 ID 合併 current／previous，依兩版最新修改時間排序；同名不同 ID 分開，previous-only／損壞資料仍計數。checkpoint 成功後才淘汰最舊工作，保護本次寫入 ID，連同 previous 刪除。啟動及進入索引時執行 `enforceLimit()` 整理既有超額資料。只枚舉 UUID 命名的實體 `.capto` 資料夾，排除 symlink／非本系統檔名；`remove(id:)` 只移除枚舉所得的 owned 版本。這次使用者明確改為 20 份，取代 Mac 舊「不淘汰未保存工作」策略；没有總 bytes 上限，Windows 不改。

`Capto/RecoveryIndexView.swift` 是同一主視窗的第二頁，編輯頁僅隱藏，保留 session／history。`ProjectStore.document(at:)` 用原本版本／路徑／大小檢查讀 metadata，列表不一次載入所有 raster。checkpoint 以共用 renderer 生成最長邊 480px 的 `preview.png`，preview 失敗仍保存可編輯資料，current 輪替至 previous 時保留對應縮圖。舊資料無 preview 時 MainActor task 每次載入一份、渲染後 yield，返回／重載取消；卡片只持有縮圖，renderer 快取一份原圖，不背景上傳／讀剪貼簿。不把 metadata 有效當成原圖已通過驗證，恢復時仍完整 load／decode／核對尺寸。

批次刪除由 AppController 取 owned IDs 與選取交集，預設取消確認後逐文件刪除兩版。若刪除的是正在編輯的 ID，取消 timer 並抑制未再編輯的普通 checkpoint，避免返回／關閉立即重建；下一次編輯或明確替換／清除的強制保留點會重新保存。恢復先完整讀入選中內容，再保存 outgoing 工作，避免 previous 輪替／淘汰改掉待讀內容。索引顯示時停用編輯專用選單操作，⌘A 全選工作，Esc 返回。保存／每張縮圖渲染仍在主執行緒，大原圖或慢磁碟可能短暫阻塞；尚未做 native 大圖索引效能驗收。

拖出暫存 PNG 在 OS temporaryDirectory，以 UUID 命名並保留供非同步接收者讀取；不包含專案。尚未改用 NSFilePromiseProvider，Finder／其他 App 拖出待驗證。

## 測試與限制

完整自動測試覆蓋幾何正反轉換、歷史分支與無效編輯保護、全部工具序列化與渲染、PNG alpha／JPEG 底色、sRGB、像素化層級、擷取 fake 的取消／拒絕／消失、Retina 像素保存、原子替換、symlink／未來版本／損壞拒絕、恢復上一版及 12MP／500 物件基準。

目前 40MP 是分配安全護欄，不是所有機器的效能保證。已量測 12MP 合成圖；真實照片、HDR／P3 來源色彩、macOS 14–26、多顯示器／倍率、IME 組字、權限撤銷、Finder 拖出、全域熱鍵及實際異常中止仍須驗收。所有結果見 [P3 report](../codex/evidence/P3/report.md)。

## Windows 移植（2026-09-26 新增授權）

原生 Windows 實作在 `windows/`，不改用 Swift bridge，不改既有 macOS target。此版本目前可在 macOS 交叉建置，Windows 原生執行／UI／更新套用仍需 Windows 證據；執行與驗收追蹤見 [Windows 階段](../codex/phases/W0-W5-windows-portable.md)。舊方案「首版不做 Windows」是歷史範圍，已由這次授權擴充。

### 工具與目標

`windows/global.json` 鎖定 SDK 10.0.401；`packages.lock.json` 鎖定 NuGet，Velopack／vpk 1.2.158。WPF 與 WindowsDesktop runtime 以 `win-x64` self-contained 發佈，不要求用戶另外安裝 .NET。專案本機 SDK 位於忽略的 `codex/local/dotnet/`；其他開發機安裝同版本 SDK 並以 `DOTNET_BIN` 指定可執行檔。命令及簽署／R2 發佈流程詳見 [Windows 發佈指南](windows-release.md)。

驗收目標為 Windows 10 22H2（19045）x64 及 Windows 11 x64；一般 Windows 10 22H2 已不在目前 Microsoft .NET 官方支援表，不能將相容性目標稱為官方支援承諾。SDK／OS 核對來源見 [環境證據](../codex/evidence/windows/environment.md)。不承諾舊 Windows 10、x86、ARM64 或像素完全相同的字型排版。

### 邊界與資料模型

- `Capto.Core`：純 .NET、無 WPF。包含原始像素座標、幾何正反轉換、版本 1 模型、裁剪／歷史及文件存取。文字兩點框與舊 stamp 資料保留。未知 JSON 欄位、工具或 package member 明確拒絕；不讀取後再默默丟失未知內容。
- `Capto.Windows`：WPF 視窗／畫布／TextBox、共用 renderer、Services 內的原生 Win32 截圖、單實例 IPC、portable 路徑及 RegisterHotKey。
- `Capto.Update`：Velopack coordinator、HTTPS／localhost test source 限制、簽署 release manifest 與 SHA256 套件檢查。沒有 R2 上傳憑證。
- `.capto` 仍是資料夾包，含 `manifest.json`、`document.json`、`assets/original.png`、可選 `preview.png`。在 Windows 不應把它當成單一 ZIP；跨機器搬移可先由檔案管理器 ZIP 整個資料夾，接收端解壓。
- 使用真實 Swift 模組的 `windows/interop/build.sh` 產生合成 fixture／驗證器；C# harness `--roundtrip input.capto output.capto` 可往返保存，再由 Swift 比對整份模型、原圖 bytes 與幾何。原始合成包放忽略的 `codex/local/windows-interop/`。

### 保存、DPI 與原生服務

Windows 專案保存先寫同目錄 stage 並驗證，再將舊版搬到具名 backup、移入新版；中斷時保留 backup，下一次 Load／recovery enumeration 找回。此為可恢復的目錄替換，不宣稱跨所有 Windows 檔案系統為單一原子 rename。恢復保留 current／previous，損壞 current 隔離；不能因 previous 寫入失敗就移走有效 current。

Portable `Root/Data` 與 Velopack 替換的 `Root/current` 分離；不自動移轉到 AppData、不提權。單實例以 portable root + Windows user 身分為 key，以 named mutex／CurrentUserOnly named pipe 傳遞再次開檔參數，限制大小／讀取時間。兩份不同 portable 資料夾各自擁有資料与實例，不能同時更新同一資料夾。

manifest 使用 PerMonitorV2、asInvoker。全螢幕／框選以游標所在螢幕的 Win32 physical pixel rect 為準，單一螢幕框選後返回 PNG；WPF DIP 僅用於顯示選取覆蓋層。視窗由 EnumWindows 清單選擇，PrintWindow 在背景執行並限制等待時間；失敗或全黑結果報錯，不用別的螢幕區域冒充成功。PrintWindow 受目標 App／保護內容限制；不宣稱所有 GPU／DRM 視窗或 HDR 色彩已通過。原生多螢幕與混合 DPI 仍須實測。

### 驗證

跨平台核心與更新測試可以在 macOS 執行；WPF native、IME、貼上、拖出和 Velopack 實際替換需在 Windows 執行。不能把靜態檢查、fixture 或 ZIP 產生當成原生驗收。完整證據與缺項在 `codex/evidence/windows/`。0.1.4起內建正式更新來源／公鑰；明確停用來源仍可編輯。正式 release manifest 信任公鑰與 Authenticode 為不同機制，hash 不構成發行者身分認證。

### 歷史更新服務（0.1.4，已停用）

`ReleaseUpdateSettingsLoader`從嵌入資源讀取 `windows/config/release-update-settings.json` 與RSA公鑰；存在 `Data/update-settings.json` 時改為單一完整覆蓋，空source停用、無效內容fail-closed，保留localhost smoke。更新與手動下載用同一份解析结果。

Cloudflare Worker及R2使用專用 `capto-updates`；HTTPS入口 `https://capto.update.kenlao.net/`，feed基底為 `/windows`。發布時先不可變套件及metadata、逐件遠端hash核對，再切換latest pointer；見 [發布指南](windows-release.md)。使用者已授權2026-09-28的網域、R2及正式上傳；此授权不代表Windows原生apply已驗收。

整合保護：套用更新從建立快照到套件驗證／退出期間鎖住編輯，避免 await 後讀到過時快照。速拍或更新期間從第二實例收到的開檔要求保存在 `Data/pending-opens.json`；速拍完成後處理，更新則由重開實例處理。已保存更新快照後的退出不重做第二次可失敗的 checkpoint。純 managed 更新互斥器不在未完成非同步操作仍使用時 Dispose；生命週期取消會中止檢查／下載。


## 0.1.2 背景速拍、常駐與登入設定

方案在 `codex/06-background-capture-plan.md`。十字框選一般入口改為直接輸出原始截圖到剪貼簿；成功後播放共用 `Resources/Capture.wav`，不建立新編輯文件、不顯示縮圖或成功通知。保留明確「十字框選並編輯」入口；全螢幕與視窗沿用編輯器流程。剪貼簿寫入失敗不播放成功聲音，取消不寫剪貼簿。聲音為本案合成的140ms單聲道PCM44100/16bit資源，Mac建置複製至bundle，Windows嵌入WPF資源；沒有外部音檔授權或下載依賴。

Mac透過狀態列、Windows透過NotifyIcon常駐；關閉主視窗先保存檢查點再隱藏，明確退出／更新／重啟仍完整結束。Windows使用OnExplicitShutdown，登入 `--background` 透過EnsureHandle初始化服務，避免先顯示再隱藏主視窗。安靜速拍還原先前視窗狀態與前景App；原生焦點及聲音仍需實機核對。

Mac以SMAppService.mainApp登記登入啟動，首次預設嘗試一次；持久化attempt標記避免使用者從系統移除後每次又被加入。requiresApproval交由系統設定，使用Apple登入啟動事件標記保持背景啟動。Windows使用HKCU Run的個人帳戶項目，指向portable根Capto.exe加 `--background`，不指向易替換的current版本；命令長度上限260字元，不要求提升權限。記錄本安裝曾寫入的命令，搬移修復只針對自己的項目，不蓋掉另一份portable安裝；OS停用不透過StartupApproved私有格式強制反轉。使用者可從App或系統停用。

Mac在顯示／回到App時以preflight快速判斷；若為false，再用實際SCK結果判斷，缺權限才顯示非模態引導，不索取輔助使用權限。Windows現有GDI／RegisterHotKey／剪貼簿路徑沒有對應的Mac螢幕錄製授權頁，故不顯示虛構授權對話框。實際錯誤仍由原生服務明確回報。

有新快捷鍵偏好時驗證再註冊，舊固定快捷鍵偏好會遷移；測試使用純政策／合成資料，不修改執行測試帳戶的登入項目或系統快捷鍵。Windows更新smoke不註冊登入啟動，避免污染測試機帳戶。

Mac可使用 `CAPTO_APP_OUTPUT="$PWD/build/background-capture/Capto.app" ./scripts/build.sh` 建立另一份簽署產物，預設位置仍為 `build/Capto.app`。此變數只控制輸出，不能繞過對目標正在執行bundle的保護；測試新版前需正常結束舊版，勿並行啟動兩份。打包不等於App已重啟或登入功能原生驗收。

官方API來源：[Apple SMAppService](https://developer.apple.com/documentation/servicemanagement/smappservice)、[Microsoft Run／RunOnce](https://learn.microsoft.com/en-us/windows/win32/setupapi/run-and-runonce-registry-keys)。Windows允許延後執行Run項目，不能承諾登入瞬間就已常駐。

## Windows 0.1.3 白畫面相容處理

Windows 11 使用者回報 0.1.2 的整個 WPF 用戶區白色，但視窗可拖動、X 可隱藏到通知區。這表示事件仍有處理，渲染路徑是優先排查方向；目前沒有現場堆疊／驅動資料，不能斷言唯一根因。

0.1.3 在建立 Application、控制項及通知區圖示之前設定 `RenderOptions.ProcessRenderMode = SoftwareOnly`，只影響 Capto 行程，不更改全系統登錄設定。這避開 GPU 繪製路徑，可能增加大圖／大量標註的 CPU 負擔，效能與白畫面結果都待 Windows 實測。官方依據：[Microsoft ProcessRenderMode](https://learn.microsoft.com/en-us/dotnet/api/system.windows.media.renderoptions.processrendermode?view=windowsdesktop-10.0)。開發比較可在啟動前設定環境變數 `CAPTO_RENDER_MODE=default`，完整退出既有實例後再啟動；空白或未知值仍選軟體繪製。

主實例會在 portable `Data/startup.log` 記錄版本、OS 版本、繪製模式、視窗建立、HWND、初始化及 `ContentRendered` 事件；未處理例外也記錄但不吞掉。啟動時超過 256 KiB 的紀錄轉為 `startup.previous.log`，寫入失敗不阻止 App。紀錄不讀取圖片或剪貼簿；例外可能含本機路徑，只留本機、不上傳。`content-rendered` 只代表 WPF 事件，不能當成使用者已看見正常畫面的證據。


## Windows 0.1.6 編輯器外觀

`Capto.Windows/Themes/EditorTheme.xaml` 為編譯的 WPF ResourceDictionary，由 MainWindow 載入；統一按鈕、選單、下拉、色碼輸入、Slider 與 CheckBox 樣式，含滑鼠、鍵盤焦點、停用及選取狀態。畫布內文字編輯器明確維持自身樣式，避免深色輸入框模板改變原有文字排版。`EditorIcons` 使用固定 24 DIP 座標的向量 Path，經 Viewbox 顯示，無額外圖示字型或網路資源。

頂／底列用三欄 Grid 分配兩端與中央位置；側欄寬 184 DIP，較矮視窗可捲動；最低視窗 900×620 DIP。狀態列独立於拖出列，避免原 DockPanel 將結果訊息排到可見高度之外。速拍模式由共用 `UpdateCaptureButton` 更新，模式選單選擇本身不開始速拍。復原／重做及輸出按鈕依文件／歷史狀態啟用。

`Services/WindowAppearance` 在 SourceInitialized 使用 DWM attribute 20 請求深色系統標題列；保留原生 Window chrome，若系統拒絕此外觀屬性則保留系統預設。現有軟體繪製設定、Ctrl+C 路由、Clipboard.SetImage、renderer、專案格式與恢復資料邏輯未改動。0.1.6 本機套件交叉編譯及完整性核對通過，原生 WPF 模板呈現、焦點、選單與混合 DPI 尚待 Windows 驗證。

## 2026-09-30 macOS 本機介面與 IME 修正

`EditorTheme.swift` 集中石墨灰／藍色 chrome token；`EditorButton` 保留 NSButton target/action、輔助使用、鍵盤焦點與停用語義，只統一繪製。`CaptureMenuButton` 保留 NSPopUpButton 選單行為。 `CaptureControlsView.swift` 將中央擷取區封裝成速拍分段／分隔線／錄影與聲音三組，局部採 32pt 控制項。CaptureActionButton 與 CaptureMenuButton 繪製同色連接邊；CaptureMenuButton 的 alignmentRectInsets 固定為零，避免原生 popup cell 顯示後的 bezel 邊距把分段繪製邊界撐大；RecordingActionButton 以固定尺寸及 isRecording 呈現停止狀態；SystemAudioButton 保留 NSButton toggle、target/action 與輔助使用，顯示喇叭／聲音／滑動開關，state 改變不影響寬度。AppController 仍持有相同控制項引用，開始／停止／停用及選項 snapshot 流程不變。AppController 將狀態訊息獨立到 24pt 底列；文件相關控制項由 `updateStatus()` 同步啟用狀態，DragHandle 亦檢查 isEnabled。工具列、裁剪列及拖出把手共用視覺風格，文件標註顏色不受 UI accent 影響。

`InlineTextView.editingSize` 量測實際 attributed text，包含 IME 提供的字型；`setMarkedText`、`insertText`、`unmarkText` 呼叫 super 完成後通知 Canvas 再排版，避免 delegate 通知時 marked range 尚未穩定。固定框僅在 hasMarkedText 時允許編輯 host 暫時變寬；不修改 Annotation.points，確認後恢復固定框，原本 TextLayout.fitted 提交流程不變。參考 [Apple NSTextInputClient](https://developer.apple.com/documentation/appkit/nstextinputclient/setmarkedtext(_:selectedrange:replacementrange:)) 的 marked text 契約。

測試 target 加入 Capto 依賴，以測實際 NSTextView 子類與 AppKit chrome。InlineCompositionTests 透過文字 API 測組字、確認、取消、手動換行；排版探針使用獨立 NSLayoutManager，避免存取 live text view.layoutManager 令 TextKit 2 降回 TextKit 1 並清除 marked text。EditorChromeTests 檢查 840／1180 寬度按鈕無重疊與文件控制項啟用狀態；設定 `CAPTO_PREVIEW_DIRECTORY` 可輸出離屏元件預覽，不啟動完整 App 或呼叫擷取／更新／登入服務。

本機產物：`CAPTO_APP_OUTPUT="$PWD/build/ui-ime-local/Capto.app" ./scripts/build.sh`。既有 `/Applications/Capto.app` 未替换、未重啟。離屏預覽與文字 API 自動測試不能代替真實 IME 候選字、跨 App 拖出或原生全流程驗收。

## 2026-09-30 Windows 本機介面與 IME 修正

沿用既有 WPF ResourceDictionary 與向量圖示，調整 `Themes/EditorTheme.xaml`、MainWindow 及 EditorCanvas 為石墨灰／藍色調，按鈕最低 34 DIP、工具面板 206 DIP，統一 hover／pressed／focus／disabled 與選取框。標註 Style.Color、CopyImage 路徑及快捷鍵語義保留。

文字 overlay 是 MainWindow 的 TextBox。透過 `AddHandler(..., handledEventsToo: true)` 監聽 TextInputStart／TextInputUpdate／TextInput；保存原編輯寬度及組字起點，依當前 Typeface／DPI 量測 CompositionText，暫放寬 host，提交後 Dispatcher.Background 還原寬度。組字期間 PreviewKeyDown 不攔截 Enter／Esc；FinishText 重置組字狀態。只改編輯 UI，不修改 Document bounds 或 TextLayout.Fit。實際 IME 取消、候選 Enter／滑鼠選字事件顺序仍需 Windows 驗收。

本機測試包使用 `windows/scripts/package.sh 0.1.6 "$PWD/build/windows/ui-ime-local"`，版本號僅沿用開發基準，內容不同於已發布 0.1.6；不得將此輸出覆蓋到正式 releases／R2。驗證 `python3 windows/scripts/verify-artifacts.py build/windows/ui-ime-local --published build/windows/publish`，檢查 ZIP／manifest／feed hash 與三個 Capto DLL 一致，不代表 Windows 原生操作通過。

## 0.1.7 正式更新來源（2026-09-30）

使用者追加發布授權後，兩版重新以正式新版本打包並上傳既有 R2。Mac 的 Resources/Info.plist 為 0.1.7／build 7，appcast 描述同步為本次 UI／IME 內容；Windows 由 package.sh 0.1.7 注入版本。既有本機 ui-ime-local 測試包保留，不作正式更新物件。先上傳並回讀驗證不可變物件，最後才更新各平台 latest pointer；Worker 程式未變，不需重部署。正式產物位於 build/macos/releases/0.1.7 與 build/windows/releases/0.1.7。詳細測試、簽章與公開 HTTPS 核对見 [發布證據](../codex/evidence/release-0.1.7.md)。


### Windows 0.1.8：介面尺寸與框選放開完成

`Preferences.UiScale` 保存於既有 portable `Data/settings.json`（`AppPaths.SettingsFile`），預設 0.85，允許 0.60–1.25；舊設定缺少欄位沿用預設，超界數值回復 0.85，保留其他設定。設定視窗即時預覽，取消還原；保存失敗會還原記憶體與顯示尺寸並報錯。設定視窗維持固定可讀大小，不隨預覽縮小。

MainWindow 共用 `ScaleTransform`，僅對 Menu、上方 header、底部 footer/status、側欄 ScrollViewer 及 cropBar 套用 `LayoutTransform`；側欄 ColumnDefinition 同步為 `206 * UiScale` DIP，視窗最小尺寸跟隨縮放並設下限。EditorCanvas、文字編輯 layer、scroll、renderer 及文件幾何不套此 transform，圖片觀看倍率與匯出尺寸不變。Windows 原生標題列及系統對話框不縮放。

`Services/RegionSelectionGesture` 使用 physical-pixel 起點及 MouseUp 終點判斷拖曳（距離大於 3px），不再從 MouseMove 的 LeftButton 狀態推斷完成。MouseUp 先取終點與更新狀態，再 ReleaseMouseCapture／Finish；有效區域仍由 overlay 的 2px 邊長與螢幕邊界檢查限定。短點擊保留兩次點擊選取，孤立／重複 MouseUp 不觸發完成，Esc 沿用關閉覆蓋層。

跨平台測試直接編入同一份 Preferences 與 gesture 原始碼，覆蓋舊設定遷移、範圍端點／保存重讀、錯誤值不影響其他設定、沒有 move 事件也能在首次 release 完成、反向拖曳、短點擊／兩次點擊與重複 release。WPF 實際排版、混合 DPI、真實滑鼠框選仍須 Windows 原生確認。


### Windows 0.1.9：工具、文字焦點、設定与 App 內速拍

EditorCanvas.Tool 改為 private setter，切換工具、滑鼠放開及空白鍵結束都經 RestoreToolCursor：Text 為 IBeam，Select／Arrow 為 Arrow，Pen／Highlight 為 Pen，其餘繪圖／裁剪保留 Cross。頂部速拍／下拉取消固定藍色選取樣式，側欄仍以當前 canvas.Tool 標示。

新增文字時先停止拖曳及 ReleaseMouseCapture，再呼叫 EditText。畫布消費處理過的 MouseDown／左鍵 MouseUp，避免父容器再次處理焦點；文字 TextBox 的 Loaded 後以 DispatcherPriority.Input 呼叫 Keyboard.Focus，等待 layout 與原始滑鼠事件完成。回呼檢查同一 editor、可見及主視窗 active；LostKeyboardFocus 也比對同一 editor，避免舊回呼完成新文字。提交成功後先清掉 editor 狀態再移除視覺元素，避免失焦重入；提交失敗保留編輯器。焦點處理依 [Microsoft WPF Focus Overview](https://learn.microsoft.com/en-us/dotnet/desktop/wpf/advanced/focus-overview) 的 Loaded／Dispatcher 建議；無 Windows 原生輸入證據，這是針對程式流程的修正，不宣稱已證明現場唯一根因。

額外 Menu 列改為工具列 More 按鈕的 ContextMenu，原命令、復原／重做狀態與快捷鍵保持；分類及項目均用 EditorIcons 的向量圖示。單行工具列以 Auto／Star／Auto／Star／Auto 分配三組操作，保留必要寬度，避免等分欄擠壓右側操作。齒輪直接開啟設定入口。SettingsDialog 統一載入同一 ResourceDictionary、暗色 title bar、字型／背景，內容採 heading、wrap 說明及自動高度；工具快捷鍵列表可捲動，套用／取消固定底部。登入啟動保留既有 registry reconciliation 與失敗回滾。

Windows App 內中央速拍一律 Capture(mode,true)，十字框選也載入編輯器。通知區、全域 hotkey 與明確「並複製」維持 Capture(Crosshair,false)（預設 false）；模式名稱不再暗示默認複製。toEditor 路徑先 FinishText／TryCheckpoint，再擷取／SetDocument；取消不替換，保存失敗不開始。Mac 行為維持原樣。這取代 B1 與 0.1.8 文檔中 Windows App 內中央十字框預設只複製的歷史描述。


### Windows 0.1.10：選單底欄與文字輪廓

ContextMenu 原本僅設定 Background／Foreground／BorderBrush，仍使用 WPF 系統模板，留下淺色 icon gutter；MenuItem 的透明 Frame 因此只在 hover／submenu open 的深色狀態遮住底欄。現在 ContextMenu 也提供完整 ControlTemplate：單一深色 Border → ScrollViewer → ItemsPresenter，圖示已在 Header 中，不再保留另一個系統 icon 欄。MenuItem 原有 hover／open／disabled 與 submenu 方向保持。模板參考 [Microsoft ContextMenu styles and templates](https://learn.microsoft.com/en-us/dotnet/desktop/wpf/controls/contextmenu-styles-and-templates)。

TextLayout.Draw 原本為四份 ±2px DrawText 白字加一份彩字，改成 FormattedText.BuildGeometry 的單一字形輪廓，先畫白色 rounded Pen，再以同一 geometry 填入標註顏色，避免描邊吃掉字體內側。描邊總寬依字級 `clamp(fontSize * 0.12, 1, 6)`，保持現有 Padding 與文字框 clip。字形 geometry 由 WPF 在最終畫布 transform 下繪製，不先將文字轉成 bitmap；renderer 仍由畫布／複製／匯出共用，未增加 supersampling raster 緩衝。Typeface 與編輯器相同採 Segoe UI／Microsoft JhengHei UI fallback，保留 Bold、換行及文字框 fitting。原文字與專案 schema 不變，重開舊專案也套用新描邊。參考 [Microsoft FormattedText.BuildGeometry](https://learn.microsoft.com/en-us/dotnet/api/system.windows.media.formattedtext.buildgeometry?view=windowsdesktop-10.0)。

BuildGeometry 不使用 ClearType 與整數像素 baseline snapping；小字級可能比 DrawText 更模糊，需一併檢查小字與非整數倍率。以上程式與 WPF／XAML 編譯已核對；未在 Windows 原生查看 antialias、非整數倍率／混合 DPI、中文字幕或實際 PNG／JPEG 成品，不把交叉編譯視為目視品質驗收。

## Windows 自動擴充畫布（0.1.12）

`CaptoDocument.ImageClip`、`ExpandCanvas`、`ApplyCrop` 與 Swift 同義；一般文件省略 optional clip，沿用 v1。`CaptoJson` 對新增 clip 檢查必要欄位及有限／非負／原圖內 bounds，ProjectStore 核對 manifest v2 與 clip 一致性；RecoveryStore 使用同一 loader。

純 `CanvasExpansion` 共用漸粗箭頭幾何、8pt 判斷、墨跡／anti-aliasing padding 與暫存 Preview。WPF `WindowsRenderer` 提供實際文字 bounds，在 source CTM 下以 Exclude geometry 補白，底圖／像素化限制於 clip，標註在擴充 canvas 上繪製；PNG／JPEG／複製／拖出共用此路徑。`EditorCanvas` 保留 committed ImageRect 供 mouse 座標，preview crop 映回 view placement，拖曳不改 History。MouseUp 重讀箭頭 release 終點，拉回／Esc 不提交；MainWindow 編輯、Undo／Redo 皆更新畫布／scroll 尺寸。文字提交／恢復草稿、貼上／複製與樣式修改納入同一次擴充，空文字不擴充。

`windows/scripts/test.sh` 涵蓋 26 核心情境及 25 更新檢查。`windows/interop/verify.sh` 依序驗 v1 Swift→C#→Swift、v2 Swift→C#→Swift 及 v2 C#→Swift 重存→C#；模型、clip、變換及 source bytes 比對。WPF 可交叉建置，沒有 Windows runner；核心／交叉建置／公開更新驗簽不代表 Windows 渲染、真實鼠鍵、IME 或 update apply 驗收。[0.1.12 證據](../codex/evidence/release-0.1.12.md)。


## 2026-10-07 Mac 設定快捷鍵客製化（local）

設定中的全域十字速拍、停止錄影及工具快捷鍵分別顯示目前值與待套用組合；未設定明確標示，錄製與清除先更新草稿，成功套用後才保存。工具不再從固定鍵表補預設值，舊 `toolKeys` 只遷移明確保存的項目；新的完整組合偏好保留未指派狀態。

工具組合不固定修飾鍵，與其他工具、全域操作及既有選單／畫布操作衝突時整批拒絕，避免部分套用。選單和 Sidebar 提示共用保存組合；文字輸入焦點保留原生輸入行為。全域速拍仍使用原有安全限制及 macOS symbolic hotkey 檢查，註冊新組合成功後才取代舊組合；啟動註冊失敗時設定顯示已保存值與無法啟用狀態。

停止錄影初始沿用 ⌘⇧5，可更改或停用，僅錄影時註冊，結束後解除；只有原 ⌘⇧5 保留既有 exclusive 接管系統截圖鍵行為。其他組合依正常系統衝突規則註冊。錄影選區、開始、錄影及寫檔期間拒絕更改停止鍵，避免當段錄影的註冊與 UI 不一致。錄製快捷鍵期間攔截 App 快捷操作，Escape 取消錄製，Tab 離開欄位，不把草稿當成已保存設定。

本次不改 Windows、公開版本或更新 feed；Swift／合成事件及原生設定證據分開記錄於 `codex/evidence/macos-custom-shortcuts.md`。

## 獨立 GPUI 原型

在 `prototype/gpui` 使用 rustup 與鎖定的 Rust 1.100.1、Cargo.lock。舊 1.99.1 無法編譯 GPUI 0.3.0 巨集使用的 trim_prefix。Mac 執行 `./run-mac.sh`，在 target 下產生 Apple Development 簽署的 Capto Lab.app，已開啟時重用視窗。重建前先正常退出 Lab。使用 runtime_shaders 與 font-kit，無需切換系統 Xcode。Windows x64 需 MSVC C++ 建置工具、含 fxc.exe 的 Windows SDK 及 rustup MSVC，PowerShell 執行 `.\run-windows.ps1`。Windows 腳本與原生建置待驗。

Phase 1 的 src/main.rs 管理操作與工作切換，view.rs 管理 GPUI 畫面，input.rs 改編自 GPUI Apache-2.0 input 範例，授權見 LICENSE-GPUI。model.rs 保留 Swift／C# 的原圖座標和欄位，page.rs 以 tiny-skia 與 cosmic-text 合成，畫面與輸出共用渲染器。圖片、裁剪中間圖及輸出限制為單邊 16,000、總像素 4,000 萬。歷史保留最多 100 步，過去狀態的序列化預算為 32 MiB。色彩管理及文字度量尚未對齊兩端原生渲染器。

store.rs 按 imageClip 選擇 manifest v1／v2，固定 assets/original.png。讀取時核對文件 ID、版本、尺寸、路徑、連結及容量。新專案在同層暫存目錄寫入及讀回驗證後改名。可用 `cargo run --locked -- --roundtrip input.capto output.capto` 重存合成測試專案，目的地必須不存在。圖片匯出亦只建立新檔。

恢復資料在系統本機資料目錄下的 `Capto Lab/Recovery/<工作 UUID>/`，Mac 使用 ~/Library/Application Support，Windows 使用 LocalAppData。原圖獨立存一次，提交和未組字的非空文字草稿以暫存檔原子替換 current.json，保留 previous.json。讀取失敗時先嘗試前一版，再嘗試其他工作。Lab 不掃描正式版恢復資料，不自動淘汰工作。剪貼簿只在操作時讀取，標註使用 GPUI 文字附帶的 Lab 專屬資料，跨版本請用 .capto。詳見 [Phase 1 驗收](../codex/phases/GPUI-phase1.md)。

### Phase 2 擷取服務

從 prototype/gpui 執行啟動腳本以便連同平台模組一起建置。單獨 cargo run 只適合編輯器開發，缺少原生模組時會顯示未連線。Mac 的 native/mac/build.sh 以 SwiftPM 編譯既有 MacPlatform、PlatformContracts、EditorCore，連結 Bridge.swift。run-mac.sh 在獨立暫存 bundle 放入簽署的 Frameworks/libCaptoLab.dylib 及提示音，驗證後替換 target/Capto Lab.app 並將前一個 Lab 留在忽略的 codex/local 目錄。--package-built 只用於已核對 Rust 與 Swift 產物的本機重新打包。Mac 要求 Apple Silicon 及 macOS 14 或以上。Swift 在同一程序處理 ScreenCaptureKit、AVAssetWriter、Carbon 快捷鍵及 NSStatusItem，Lab 權限獨立。

Windows 的 run-windows.ps1 另需 .NET 10 SDK 與 Windows Desktop Runtime、Visual C++ x64 執行階段及 Media Foundation。依 native/windows/packages.lock.json 還原 ScreenRecorderLib 7.0.1，再以 framework-dependent 模式輸出到主程式旁的 native/。保留整個目錄。此版本重用 WPF 截圖、全域快捷鍵與 Capto.Core，錄影使用單一顯示器實體像素及 loopback 音訊，未自動安裝任何 Windows 軟體。Windows N／KN 可能需要 Media Feature Pack。

src/session.rs 管理擷取狀態和快捷鍵提交，src/native.rs 管理本機介面。Mac 以 C ABI 傳入 JSON 指令，回呼將資料複製到事件佇列。Windows 父子程序以 stdin 傳送單行 JSON，stdout 回傳事件名稱長度 u8、ASCII 名稱、資料長度 u32 little-endian 及內容。擷取 PNG 經記憶體傳送。拖出的 PNG 使用 Lab 暫存檔，下一次拖出或 Lab 正常退出時清理。設定檔位於本機資料目錄 Capto Lab/capture.json，不保存聲音開關。參見 [Phase 2 驗證及限制](../codex/phases/GPUI-phase2.md)。


2026-12-17 起，run-mac.sh 對最終 bundle 和嵌入的 libCaptoLab.dylib 使用同一 Apple Development 身分。預設找唯一開發憑證，有多個時以 CAPTO_SIGN_IDENTITY 選定，拒絕使用臨時簽署。維持 app.capto.gpui.lab 為 Lab 專用識別碼。以 codesign -dr - 檢查識別條件，從 ad hoc 升級可能需要重新授權。MacCapture.sourcePicker 將 SCWindow.windowID 或 SCDisplay.displayID 存在選單項目的 representedObject，避免同名項目被合併後依索引擷取到其他內容。
