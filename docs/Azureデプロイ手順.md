# Phycock Azureデプロイ手順

PhycockをWindows Azure App ServiceとAzure SQL Databaseへ初回配置する手順です。
2026-07-28にFree App Serviceプランで、ログイン、Member作成、体調・睡眠登録、週次の印刷・PDF保存まで確認しました。

- サンプルサイト: <https://phycock-e8a6gwh3h3h8hgh7.japanwest-01.azurewebsites.net/>
- 公開用アカウントはREADMEに記載します。公開環境へ実データを登録しません。
- Bootstrap用パスワード、接続文字列、発行資格情報はリポジトリへ保存しません。READMEの公開デモ用パスワードだけは例外です。

## 1. 構成

| リソース | 設定 |
|---|---|
| App Service | Windows / Japan West / Free F1（動作確認時） |
| アプリ名 | `phycock` |
| Azure SQL Database | `PhycockDB` |
| アプリ環境 | `ASPNETCORE_ENVIRONMENT=Azure` |
| 発行方式 | MSDeploy / Azure構成 / 自己完結 `win-x86` |
| AzureでのPDF | 認証済みブラウザの印刷画面からPDF保存 |

App Service、App Serviceプラン、SQL Databaseは、可能なら同じリソースグループとJapan Westに作成します。
既存App Serviceを別プランへ移動する場合、移動先プランは元プランと同じリソースグループ、リージョン、OS種別で作成する必要があります。

## 2. リソースグループ

Azureポータルでリソースグループを作成します。

```text
名前: rg-phycock-prod
リージョン: Japan West
```

## 3. Azure SQL Database

1. 「SQLデータベース」からデータベースを作成します。
2. データベース名を `PhycockDB` にします。
3. 新しいSQL Serverを作成し、SQL認証の管理者情報を設定します。
4. 利用可能ならAzure SQL Databaseの無料オファーを選択します。
5. 無料枠超過時の動作は、意図しない課金を避けるため停止を選択します。

接続文字列はAzureポータルから取得し、公開ファイルへ貼り付けません。

### SQLファイアウォール

App Serviceの「プロパティ」に表示される送信IPアドレスを確認し、SQL Serverのファイアウォール規則へ個別に登録します。
「Azureサービスおよびリソースにこのサーバーへのアクセスを許可する」は、必要がなければ有効にしません。

App Serviceプラン変更後は送信IPを再確認し、変わった場合だけ規則を更新します。

## 4. App Service

1. Webアプリを作成します。
2. 公開は「コード」、ランタイムは.NET、OSはWindowsを選択します。
3. リージョンはJapan Westを選択します。
4. App Serviceプランを選択または新規作成します。
5. Free F1では1GBストレージを共有するため、他アプリと同じプランへ入れず専用プランにすると配置容量を確保しやすくなります。

App Serviceプラン名はAzure全体ではなく、対象リソースグループ内で一意にします。

## 5. App Service設定

### アプリケーション設定

App Serviceの「環境変数」または「構成」で次を登録します。

```text
ASPNETCORE_ENVIRONMENT=Azure
```

`web.Azure.config` もAzure発行時に同じ環境名を設定します。`PLAYWRIGHT_BROWSERS_PATH` はAzureでは不要です。

### 接続文字列

App Serviceの「接続文字列」に次を登録します。

| 名前 | 種類 | 値 |
|---|---|---|
| `PhycockConnection` | `SQLAzure` | Azure SQLの接続文字列 |

アプリは `ConnectionStrings:PhycockConnection` がない場合、曖昧な状態で起動せず設定エラーとして停止します。

### 初回Admin

初回起動時だけ、次のアプリケーション設定を登録します。

```text
BootstrapAdmin__Enabled=true
BootstrapAdmin__Email=<管理者メールアドレス>
BootstrapAdmin__UserName=<管理者ユーザー名>
BootstrapAdmin__Password=<強力な一時パスワード>
```

初回ログインを確認したら、`BootstrapAdmin__*` をすべて削除してApp Serviceを再起動します。
既存ユーザーのパスワードは再起動時に上書きされません。

## 6. Visual Studioから発行

1. Phycockプロジェクトを右クリックし「発行」を選択します。
2. Azure App Service（Windows）を選択し、対象の `phycock` を接続します。
3. 構成が `Azure` であることを確認します。
4. ターゲットフレームワークを `net10.0`、配置モードを自己完結、ターゲットランタイムを `win-x86` にします。
5. 発行します。

Visual Studioが生成するAzure用 `.pubxml` と `.pubxml.user` はサブスクリプション情報や発行資格情報を含み得るため、Git管理外です。

CLIで発行物だけを確認する場合:

```powershell
dotnet publish Phycock/Phycock.csproj -c Azure -r win-x86 --self-contained true -o C:/tmp/PhycockAzurePublish
```

## 7. 初回起動と確認

初回起動時にEF Coreマイグレーションとロール作成が実行されます。

確認順:

1. App ServiceのURLを開く。
2. BootstrapAdminでログインする。
3. Admin画面からMemberを作成する。
4. Memberでログインする。
5. 体調記録を登録する。
6. 睡眠記録を登録する。
7. 統計の週次で「印刷・PDF保存」を実行する。
8. 統計の月次でも「印刷・PDF保存」を実行する。
9. グラフ、所感、改ページを確認し、ブラウザの印刷先で「PDFに保存」を選ぶ。
10. BootstrapAdmin設定を削除し、既存Adminで再ログインできることを確認する。

Azureではサーバー側の `ExportPdf` を公開せず、認証済みブラウザ自身が印刷用ページを描画します。
その他の環境では従来どおりPlaywrightでPDFを直接生成します。

### サンプルデータの投入（公開デモ環境のみ）

グラフや統計を確認できる状態にするには、対象Memberを作成したあとに約2年分のサンプルデータを投入します。

```bash
sqlcmd -S <server>.database.windows.net -d <db> -U <user> -P <password> -f 65001 -i scripts/sample-data.sql
```

- 対象ユーザーはスクリプト先頭の `@TargetEmail`（既定 `member1@sample.jp`）。事前に作成しておくこと。
- 冪等なので再実行しても重複しません。作り直す場合は `@Purge` を `1` にすると、生成前に対象ユーザーの既存データを削除します。
- 実データが入った環境では実行しないでください。
- ポータルのクエリエディターへ貼る場合は、先頭の `SET` 2行と `GO` を削ってから貼ります（クエリエディターは既定で `QUOTED_IDENTIFIER` が ON）。2026-08-11 にこの経路で投入しました。

## 8. トラブルシューティング

### HTTP 500.31

```text
ANCM Failed to Find Native Dependencies
```

.NET 10ランタイムがApp Serviceにない場合に発生します。Azure構成を自己完結 `win-x86` で発行します。

**発行プロファイルを再インポートした直後は要注意です。** ポータルから取得した `.PublishSettings` を読み込むと `phycock - Web Deploy.pubxml` が上書きされ、次の設定が既定値へ戻ります。

| プロパティ | 正しい値 | 戻ると起きること |
|---|---|---|
| `LastUsedBuildConfiguration` | `Azure` | `Release` だと全OS分のPlaywright Nodeと `appsettings.Production.json` が混入する |
| `RuntimeIdentifier` / `SelfContained` | `win-x86` / `true` | フレームワーク依存発行になり **500.31** が出る |
| `EnableMSDeployBackup` | `false` | バックアップが共有1GBを二重消費する |
| `SkipExtraFilesOnServer` | `false` | 旧発行物の残骸がサーバーに残る |

発行前に「設定の編集」で 構成=`Azure` / ターゲットランタイム=`win-x86` / 自己完結=オン を目視確認してください。`.pubxml` はgit管理外のローカルファイルです。

### MSDeploy 0x80070070

```text
There is not enough space on the disk.
```

Freeプランの1GBストレージが不足しています。

- Kuduで `site/wwwroot` の旧配置物を確認する。
- 同一プランの別アプリが容量を使っていないか確認する。
- 必要ならPhycockを専用App Serviceプランへ移動する。
- MSDeployバックアップを無効化し、発行時の二重消費を避ける。

削除前に対象が `site/wwwroot` であることを必ず確認します。Data Protection鍵は `%HOME%/DataProtectionKeys/Phycock` にあり、配置フォルダとは分離されています。

### HTTP 500.30

起動直後はマイグレーションやApp Service再起動に時間がかかる場合があります。少し待って再確認し、継続する場合だけログを有効にします。

### 一時stdoutログ

Kuduで `site/wwwroot/web.config` の `stdoutLogEnabled` を一時的に `true` にすると、`%HOME%/LogFiles/stdout_*.log` に起動・アプリログが出ます。
確認後は必ず `false` に戻します。接続文字列や個人データをログから公開しないでください。

### AzureでPlaywright PDFが失敗する

Windows App ServiceではChromiumの内部アクセスが制限され、実動確認ではループバックが `ERR_NETWORK_ACCESS_DENIED`、公開URLへの自己アクセスがHTTP 503になりました。
Azure環境ではChromiumを導入せず、画面に表示される「印刷・PDF保存」を使います。

## 9. 発行前後のチェック

発行前:

```powershell
dotnet build Phycock.slnx /p:UseSharedCompilation=false
dotnet test Phycock.slnx --no-build /p:UseSharedCompilation=false
```

発行後:

- HTTPSでログインできる
- AdminとMemberの権限が分離されている
- 体調・睡眠・予定が登録できる
- 週次・月次の印刷・PDF保存ができる
- Bootstrap設定を削除済み
- App Serviceのファイルログを無効化済み
- SQLファイアウォールが必要な送信IPだけを許可している
