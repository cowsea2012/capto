# Capto

**[Capto 官網 · capto.kenlao.net](https://capto.kenlao.net/)** · [下載最新版](https://github.com/cowsea2012/capto/releases/latest) · [使用說明](docs/user-guide.md) · [開發文件](docs/developer-guide.md) · [安全政策](SECURITY.md)

Capto 是 macOS 和 Windows 的截圖、標註與區域錄影工具。截圖後可以直接畫箭頭、加文字、遮蔽敏感內容，再複製、拖出或匯出圖片。圖片、錄影和可編輯專案都留在本機。

## 從官網下載

到 [capto.kenlao.net](https://capto.kenlao.net/) 試用互動標註示範，或選擇對應平台的 ZIP。官網列出版本與 SHA-256，檔案由 GitHub Releases 提供。

| 平台 | 系統需求 | 安裝方式 |
| --- | --- | --- |
| macOS | Apple Silicon、macOS 14 或以上 | 解壓後將 Capto.app 移至「應用程式」 |
| Windows Portable | Windows 10 22H2 或 11、x64 | 完整解壓至可寫入的資料夾，執行最外層的 Capto.exe |

開啟前請比對 ZIP 的 SHA-256 與官網相同版本的數值。macOS 可用 `shasum -a 256 檔名.zip`，Windows PowerShell 可用 `Get-FileHash 檔名.zip -Algorithm SHA256`。若數值不符，請勿執行。

Mac 版使用 Apple Development 簽署，尚未公證。Windows 版尚無 Authenticode 簽章。兩平台的程式內更新分別使用 Sparkle Ed25519 和 RSA-PSS 簽署清單驗證更新檔。

## 使用提示

Windows 可在「擷取設定 → 全域十字速拍鍵」自訂 Ctrl+Shift+J 等組合。十字遮罩涵蓋各顯示器，單次框選限於起始螢幕。Ctrl+C 同時提供 PNG 與 Windows 點陣圖，選取標註時保留可編輯資料。

## 舊版開發記錄

2026-10-06：Mac 0.1.14 區域錄影已發布，十字框選、預設靜音／可選系統聲音，停止後自動保存 MP4 至下載資料夾。包含跨屏起框修復、⌘⇧5 停止及整條成品列拖出影片；Windows 保持 0.1.12。

原生 macOS 截圖與標註工具，沿用 Skitch 式佈局與操作習慣。Apple Silicon 優先，離線本機處理。

Mac 0.1.13 新增主界面恢復縮圖卡片、最新 20 份工作及確認批次刪除。兩版保留圖片外標註自動擴充白色畫布，支援單步還原、成品輸出及可互通的 v2 專案；既有 v1 專案保持相容。87 項 Swift、26 個 Windows 核心情境及 25 項更新檢查通過，真實 Swift↔C# 雙向文件／原圖比對通過；原生鼠鍵、Windows 外觀／DPI／IME、跨 App 與更新套用仍待驗收。

## 建置與執行

GPUI 正式版打包請參考 [macOS](docs/macos-release.md) 與 [Windows](docs/windows-release.md)。以下保留舊版 Swift 開發命令。

需要 macOS 14+ 與可用的 Swift 工具鏈；已測 macOS 27、Swift 6.4／Command Line Tools。Swift Package 鎖定 Sparkle 2.10.0，供 Mac 更新使用。

```sh
./scripts/build.sh
./scripts/test.sh
./scripts/run.sh
```

產出 `build/Capto.app`。run 沿用既有實例；修改後先正常退出再重啟。`./scripts/run.sh --smoke-fixture` 可在沒有既有實例時載入合成示範畫布。使用本機 Apple Development 憑證簽署，尚未 Apple 公證；建置前需正常結束同一輸出位置的 Capto。多個簽署身分時以 `CAPTO_SIGN_IDENTITY` 指定，詳見開發指南。

Mac 0.1.5 之前且沒有更新入口的舊版需先手動安裝目前版一次，之後從「Capto → 檢查更新…」下載並安裝重啟。更新前保存文件快照；目前開啟的舊實例不會被建置或發布流程替換。打包、Ed25519 簽署與 GitHub Releases 發布見 [Mac 發布指南](docs/macos-release.md)。

## 已提供功能

三種速拍路徑、圖片開啟／貼上／拖入；箭頭、可自動適應文字框的文字、形狀、手繪、反白、像素化；物件編輯、Undo／Redo；裁剪、旋轉、尺寸與觀看縮放；PNG／JPEG 匯出、PNG／TIFF 複製與 PNG 拖出；可編輯 `.capto` 專案與本機恢復；狀態列及可設定快捷鍵。

## 文件

- [使用說明](docs/user-guide.md)
- [開發說明](docs/developer-guide.md)
- [Mac 發布指南](docs/macos-release.md)
- [Windows 發布指南](docs/windows-release.md)
- [安全政策](SECURITY.md)
- [GitHub 公開倉庫安全清單](docs/github-public-security.md)

## 舊版 Windows WPF 開發記錄

新版已內建更新來源及 RSA 驗簽；0.1.2／0.1.3 須先手動換新版一次。Win11 白畫面相容處理已包含，但原機結果及原生更新套用仍待驗。

Windows C#／WPF 程式位於 `windows/`，已可交叉建置 self-contained win-x64 portable；本機核心／格式互通與更新來源測試不代表 Windows 原生驗收。目標 Windows 10 22H2 x64／Windows 11 x64，未完成 Windows 實機 UI／更新套用；詳見 [Windows 發布指南](docs/windows-release.md)。正常使用入口是 portable ZIP 解壓根目錄的 `Capto.exe`，搬移／備份時連同 `Data` 整個資料夾保留。

## 0.1.2 背景速拍

Mac／Windows 新增自訂快捷鍵、十字框選只複製並播放聲音、常駐與預設登入自啟、缺權限引導。Mac 新版在 `build/background-capture/Capto.app`，Windows 新版在 `build/windows/releases/0.1.2/`。
