# GitHub 公開倉庫安全清單與上線步驟

本文件整理將 Capto 設為 GitHub Public 倉庫前與上線當下的必要安全步驟，確保：

1. **所有合入 `main` 的程式碼都必須經過倉庫擁有者（`@cowsea2012`）核准**。
2. **私密資料、簽署私鑰、Cloudflare 帳號識別碼與本機工作截圖不會進入 GitHub 檔案或 Git 歷史**。

---

## 目前發佈檢查

新發佈版本須啟用 Immutable Releases，保護 `v*` 標籤免遭移動與刪除。Windows 簽署前驗證 GitHub 建置來源，Mac 簽署前檢查 ZIP 內路徑，官網只同步有有效下載簽章的新版。詳見 [發佈流程](windows-release.md)。下列初始建倉步驟僅供歷史參考。

## 一、公開前本機檢查（已完成準備）

已在本機配置的安全項目：

- `.gitignore`：排除 `/codex/`、`/.codex/`、`.env*`、`.dev.vars*`、私鑰／憑證（`*.key`、`*.pem` 僅放行公鑰 `windows/config/release-public-key.pem`、`*.p12`、`*.p8`、`*.pfx`、`*.mobileprovision`）、建置產物與使用者 `*.capto`／`Data/`。
- Cloudflare 帳號解除硬編碼：`infrastructure/update-site/wrangler.jsonc` 與 `windows/scripts/release-cloudflare.py` 改由環境變數 `CLOUDFLARE_ACCOUNT_ID` 注入。
- `.github/CODEOWNERS`：全倉庫指定 `* @cowsea2012`。
- `SECURITY.md`、`.github/dependabot.yml`、`.github/PULL_REQUEST_TEMPLATE.md`。
- 稽核腳本：`python3 scripts/check-public-safety.py`。

每次準備推送前，請先執行：

```sh
python3 scripts/check-public-safety.py
```

---

## 二、建立乾淨公開歷史（避免舊 commit 殘留截圖與個人 Email）

本機早期 commit 曾收錄 `codex/references/skitch-editor-layout.png` 等內部參考截圖與個人 Gmail。**不可直接將舊分支歷史 `git push` 到公開倉庫**。

準備公開時，建議以乾淨的無歷史分支（orphan branch）搭配 GitHub noreply email 建立初始公開 commit（原本地分支保留在本機備份，不推送）：

```sh
# 1. 確認本機安全稽核通過，且 codex/ 未被追蹤
python3 scripts/check-public-safety.py
git ls-files codex

# 2. 在目前工作樹狀態上建立無歷史分支（請先確認沒有不該提交的暫存檔）
git checkout --orphan public-main
git config user.name "cowsea2012"
git config user.email "<your-github-id>+cowsea2012@users.noreply.github.com"

# 3. 加入所有非忽略檔案並再跑一次安全稽核
git add -A
python3 scripts/check-public-safety.py
git status --short

# 4. 建立乾淨初始 commit
git commit -m "chore: initial public release of Capto"
```

---

## 三、轉為 Public 之後立即套用的 GitHub 安全設定

> 注意：免費方案帳號的 GitHub 倉庫必須在 **Public** 狀態下，才支援 Branch Protection / Rulesets 與免費 Secret Scanning。因此請在推送乾淨分支並轉為 Public 後**立刻**完成以下設定。

假設公開倉庫為 `cowsea2012/<repo>`，預設分支為 `main`：

### 1. 保護 `main` 分支（必須經你才能 Merge）

> **單人倉庫重要提醒**：GitHub 不允許 PR 作者自己 Approve 自己的 PR。若在單人倉庫同時開啟「強制 1 人 Approve」且「連管理員都不可繞過（Enforce Admins）」，你自己將無法合併自己的 PR。
> 建議配置：**強制所有外部人／協作者走 PR 並由 CODEOWNER（`@cowsea2012`）核准，同時僅保留 Repository Admin（你自己）的 Bypass 權限**，並全面禁止刪除分支與 Force Push。

在 GitHub 網頁：**Settings → Rules → Rulesets → New branch ruleset**（套用於 Default branch `main`）：

- Enforcement status：`Active`
- Bypass list：僅勾選 **Repository admin**（可選 `Pull requests only`，防誤直接 push 到 `main`）
- 勾選：
  - **Restrict deletions**（禁止刪除 `main`）
  - **Block force pushes**（禁止 force push）
  - **Require a pull request before merging**
    - Required approvals：`1`
    - 勾選 **Dismiss stale pull request approvals when new commits are pushed**
    - 勾選 **Require review from Code Owners**（讀取 `.github/CODEOWNERS` 的 `@cowsea2012`）
    - 勾選 **Require conversation resolution before merging**

若要以 `gh api` 快速建立同等 Ruleset（將 `<repo>` 改為實際倉庫名稱）：

```sh
gh api -X POST repos/cowsea2012/<repo>/rulesets --input - <<'JSON'
{
  "name": "Protect main",
  "target": "branch",
  "enforcement": "active",
  "bypass_actors": [
    {
      "actor_id": 5,
      "actor_type": "RepositoryRole",
      "bypass_mode": "pull_request"
    }
  ],
  "conditions": {
    "ref_name": {
      "include": ["~DEFAULT_BRANCH"],
      "exclude": []
    }
  },
  "rules": [
    { "type": "deletion" },
    { "type": "non_fast_forward" },
    {
      "type": "pull_request",
      "parameters": {
        "required_approving_review_count": 1,
        "dismiss_stale_reviews_on_push": true,
        "require_code_owner_review": true,
        "require_last_push_approval": false,
        "required_review_thread_resolution": true
      }
    }
  ]
}
JSON
```

### 2. 開啟防外洩與漏洞防護

在 GitHub 網頁：**Settings → Code security（或 Security & analysis）** 開啟：

- **Private vulnerability reporting**（配合 `SECURITY.md`）
- **Dependency graph**
- **Dependabot alerts** 與 **Dependabot security updates**
- **Secret scanning** 與 **Push protection**（在 `git push` 階段自動攔截誤推的金鑰／Token）

### 3. 收緊 GitHub Actions 權限

在 GitHub 網頁：**Settings → Actions → General**：

- **Fork pull request workflows from outside collaborators**：選擇 **Require approval for all outside collaborators**（防止陌生人開惡意 PR 濫用 runner）
- **Workflow permissions**：維持 **Read repository contents and packages permissions**，取消勾選 **Allow GitHub Actions to create and approve pull requests**
- Windows 建置工作流程（`.github/workflows/build-windows.yml`）已採手動 `workflow_dispatch`、輸入白名單驗證、Actions 40 碼 commit SHA 鎖定與 `contents: read` 最小權限；轉為 Public 後 Actions 產物（`capto-windows-x64-portable`，保留 3 天）會對外可下載，請確認不含任何簽署私鑰或個人資料

### 4. 核對成員與存取權限

- **Settings → Collaborators**：確認只有 `@cowsea2012` 具備寫入／管理權限。
- **Settings → Secrets and variables**：確認沒有殘留私人憑證。
