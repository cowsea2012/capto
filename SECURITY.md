# Security Policy

## 回報安全漏洞 / Reporting a Vulnerability

請勿在公開 Issue、Discussion 或 Pull Request 中揭露尚未修復的安全漏洞。

如發現安全問題（例如更新驗簽繞過、本機資料外洩、權限提升或 CI／供應鏈風險），請使用本倉庫的 **GitHub Private Vulnerability Reporting**（Repository → Security → Advisories → Report a vulnerability）私下回報。

回報時請盡量提供：

- 受影響的平台與版本（macOS / Windows / Update Worker）
- 重現步驟或最小驗證範例
- 潛在影響範圍與建議修補方向（如有）

## 安全邊界與設計原則

- **本機優先**：截圖、錄影、剪貼簿、專案（`.capto`）與恢復資料皆於本機處理，不上傳使用者圖片或背景讀取剪貼簿。
- **更新驗證**：
  - macOS 更新使用 Sparkle Ed25519 簽章驗證 appcast 與 ZIP。
  - Windows 更新使用 RSA-PSS / SHA-256 簽章清單驗證 feed 與完整套件。
  - 倉庫內僅保存對應的**公鑰**；所有正式簽署私鑰、Apple 憑證與 Cloudflare 部署憑證皆保存於倉庫外部。
- **版本控管原則**：本倉庫不接受任何私鑰、憑證、API Token、環境設定檔（`.env`）、帳號識別碼或含個人隱私的截圖／使用者資料。
