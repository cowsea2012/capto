# Capto

[English](README.md) · **繁體中文**

[官網與互動示範](https://capto.kenlao.net/) · [下載最新版](https://github.com/cowsea2012/capto/releases/latest) · [使用說明](docs/user-guide.md) · [安全政策](SECURITY.md)

截取區域、單一視窗或整個螢幕，加上箭頭和文字後，直接複製或拖到其他程式。Capto 也可以將指定區域錄成 MP4。圖片、影片和可編輯專案都留在本機。

## 安裝

| 平台 | 系統需求 | 安裝方式 |
| --- | --- | --- |
| macOS | Apple Silicon、macOS 14 或以上 | 解壓後將 Capto.app 移至「應用程式」。 |
| Windows Portable | Windows 10 22H2 或 Windows 11，x64 | 完整解壓至可寫入的資料夾，執行最外層的 Capto.exe。移動時保留 Data 資料夾。 |

開啟前請比對 ZIP 的 SHA-256 與[官網](https://capto.kenlao.net/)同版本的數值。macOS 可用 `shasum -a 256 檔名.zip`，Windows PowerShell 可用 `Get-FileHash 檔名.zip -Algorithm SHA256`。若數值不符，請勿執行。

Mac 版使用 Apple Development 簽署，尚未公證。Windows 版尚無 Authenticode 簽章。兩平台的程式內更新分別使用 Sparkle Ed25519 和 RSA-PSS 簽署清單驗證更新檔。

## 快速上手

- **介面設定**　開啟 **Settings → General（設定 → 一般）**，可切換英文與繁體中文、調整按鈕大小、顯示快捷鍵提示及減少動態。變更會自動儲存，按「完成」或 Esc 返回畫布。
- **截圖與標註**　選擇十字框選、全螢幕或視窗。按 A 畫箭頭、T 輸入文字、V 選取。可裁剪、調整尺寸、旋轉及像素化。支援複製圖片、拖出 PNG、匯出 PNG 或 JPEG，也可另存為可編輯的 `.capto` 專案。
- **區域錄影**　點「區域錄影」，在單一螢幕上拖曳框選。系統聲音預設關閉。Windows 可在錄影框外的浮動列按「停止錄影」。若框外空間不足，開始前會提示停止快捷鍵。
- **儲存位置**　在「設定 → 擷取與匯出」分別指定錄影和圖片匯出資料夾。按各自的「重設」可恢復至「下載」。按「設定 → 關於 Capto」可查看版本、平台和更新來源，也可檢查更新。
- **快捷鍵**　Windows 可在「設定 → 快捷鍵」自訂全域十字速拍鍵，例如 Ctrl+Shift+J。Ctrl+C 同時複製 PNG 和點陣圖，選取標註時保留可編輯資料。

## 建置與文件

編輯器採用 Rust 和 GPUI，整合 macOS 和 Windows 原生功能。在 macOS 上可於 `prototype/gpui` 執行 `cargo test --locked --features installed`。建置、簽署及發佈方式請參閱以下文件。

[開發指南](docs/developer-guide.md) · [Mac 發佈指南](docs/macos-release.md) · [Windows 發佈指南](docs/windows-release.md) · [公開倉庫安全清單](docs/github-public-security.md) · [舊版開發記錄](docs/legacy-development.md)
