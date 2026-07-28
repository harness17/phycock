# Phycock（ピーコック）

**個人向け体調管理Webアプリ**

体調・睡眠・スケジュールを記録し、週次・月次の統計グラフとPDFレポートで日々の状態を可視化します。

[Azure サンプルサイト](https://phycock-e8a6gwh3h3h8hgh7.japanwest-01.azurewebsites.net/)

公開用アカウント:

| ロール | メールアドレス | パスワード |
|---|---|---|
| Admin | `admin1@sample.jp` | `Admin1!` |
| Member | `member1@sample.jp` | `Member1!` |

公開環境にはサンプルデータだけを登録してください。Adminは全Memberの閲覧・管理ができます。

---

## スクリーンショット

| ダッシュボード | 体調記録 |
|---|---|
| ![ダッシュボード](docs/screenshots/dashboard.png) | ![体調記録](docs/screenshots/health-record.png) |

| スケジュール（カレンダー） | スケジュール追加 |
|---|---|
| ![スケジュール](docs/screenshots/schedule-calendar.png) | ![追加フォーム](docs/screenshots/schedule-form.png) |

| 統計ページ |
|---|
| ![統計](docs/screenshots/statistics.png) |

---

## 主な機能

| 機能 | 内容 |
|---|---|
| **体調記録** | 起床時・開始時・終了時・就眠時など複数タイミングで体調・気分・症状・メモを記録 |
| **睡眠記録** | 本睡眠・仮眠を区別して時刻・時間を記録。1日複数回対応 |
| **スケジュール管理** | FullCalendar で外出・在宅・プログラム等の予定を登録・カレンダー表示 |
| **週次統計** | 体調・気分・睡眠の折れ線/棒グラフ＋24時間タイムライン |
| **月次統計** | 月次複合チャート・日別カレンダーグリッド・所感入力 |
| **PDF出力** | 週次・月次レポートに対応。Azureではブラウザ印刷からPDF保存、その他の環境ではPDFを直接生成 |
| **ユーザー管理** | Admin が複数 Member を管理。対象ユーザー切替に対応 |
| **モバイル対応** | Bootstrap 5 によるレスポンシブデザイン |

---

## 技術スタック

| レイヤー | 技術 |
|---|---|
| フレームワーク | ASP.NET Core 10 MVC |
| ORM | Entity Framework Core 10 |
| 認証 | ASP.NET Core Identity |
| データベース | SQL Server（開発: LocalDB） |
| フロントエンド | Bootstrap 5 / FullCalendar.js / Chart.js |
| PDF生成 | Playwright（ローカル/IIS）/ ブラウザ印刷（Azure Windows App Service） |
| テスト | xUnit + Moq |

---

## セットアップ

### 前提条件

- [.NET 10 SDK](https://dotnet.microsoft.com/download)
- SQL Server または SQL Server LocalDB

### 手順

```bash
# 1. リポジトリをクローン
git clone https://github.com/harness17/phycock.git
cd phycock

# 2. 接続文字列を設定
#    appsettings.Development.json を作成するか
#    環境変数 ConnectionStrings__PhycockConnection を設定する

# 3. 依存パッケージ復元 & DB マイグレーション
dotnet restore
dotnet ef database update --project Phycock --startup-project Phycock

# 4. Playwright Chromium インストール（PDF出力用）
dotnet build Phycock
pwsh Phycock/bin/Debug/net10.0/.playwright/package/bin/playwright.ps1 install chromium

# 5. 起動
dotnet run --project Phycock
```

ブラウザで `http://localhost:5232` を開いてください。

### 初期ユーザー

固定ユーザーや固定パスワードはソースに含めません。初回だけ次の環境変数を設定して起動します。

```text
BootstrapAdmin__Enabled=true
BootstrapAdmin__Email=<管理者メールアドレス>
BootstrapAdmin__UserName=<管理者ユーザー名>
BootstrapAdmin__Password=<強力な一時パスワード>
```

ログイン確認後は `BootstrapAdmin__*` をすべて削除して再起動してください。再起動しても既存ユーザーのパスワードは変更されません。

---

## Azure App Service

Windows App Service + Azure SQL Database 構成で動作確認済みです。

```text
ASPNETCORE_ENVIRONMENT=Azure
```

- App Serviceの「接続文字列」に `PhycockConnection` を種類 `SQLAzure` で登録します。
- Azure 用ビルド構成は `Azure` です。
- 32-bit App Service プランでは、自己完結型 `win-x86` として発行します。
- Azureではサーバー側Chromiumを使わず、「印刷・PDF保存」からブラウザのPDF保存機能を使用します。
- Freeプランでも確認できますが、CPU・メモリ・帯域・ストレージのクォータがあります。
- 接続文字列、初回ユーザー設定、発行資格情報、Data Protection 鍵は Git に追加しません。

リソース作成、SQLファイアウォール、初回ユーザー、発行、ログ確認、既知エラーの対処は
[Azureデプロイ手順](docs/Azureデプロイ手順.md)を参照してください。

---

## テスト

```bash
dotnet test
```

---

## ライセンス

[MIT License](LICENSE)

---

## 作者

[harness17](https://github.com/harness17)
