# eBay出品自動化システム 設計書（API方式・初版）

作成日：2026-12-18
状態：設計案（実装前）。PC環境の調査（`survey_env.ps1`）とExcelの列構成の確認がまだのため、それらに依存する部分は「仮」と記しています。

---

## 0. 方針の更新（2026-12-18）

利用者の希望により、**出品と在庫切れ管理はセラーノート（aione）に任せ**、このシステムでは出品前のデータ準備と価格調査を自動化する方針に変更します。

| 機能 | 担当 | 方法 |
|---|---|---|
| 最安値の把握（出品中の商品） | このシステム | eBay Browse API（公式。出品者本人のログインは不要） |
| 出品データの準備（タイトル・価格・利益計算） | このシステム | Excelを読み取り、出品用の一覧ファイルを作る |
| 出品 | セラーノート | Chrome拡張機能で入力補助し、最終送信は利用者本人が行う（半自動） |
| 在庫切れ管理 | セラーノート | 出品した商品は自動で在庫監視に登録される（拡張機能の説明による） |
| SOLD実績 | 当面は手作業 | 公式のMarketplace Insights APIは利用制限あり。Seller HubのProduct Researchで確認する |

- セラーノートにCSVの取り込みやAPIがあるかは不明です（公開情報なし）。分かった時点で、出品データの出力形式を合わせます。
- 下の1〜8章（Inventory APIで直接出品する設計）は、**セラーノートで対応できない場合の代替案** として残しておきます。

### 改訂版の開発段階

| 段階 | 内容 | 完了の条件 |
|---|---|---|
| A | PC環境の調査、Excelの列構成の確認 | `survey_env.ps1` の結果とExcelの見出し行を共有済み |
| B | eBay開発者登録、Browse API用のキー発行 | 本番キーで検索が1件成功する |
| C | 最安値調査ツール：Excelの商品一覧 → 最安値・件数を別ファイルに出力 | 手作業で調べた結果と一致する |
| D | 出品データの準備：利益計算と出品用一覧の出力 | 利用者がその一覧を見てセラーノートで出品できる |
| E | セラーノートの取り込み形式が分かれば、出力をその形式に合わせる | ― |

---

## 1. 目的と範囲

- Excelで管理している商品情報をもとに、eBayへの出品を **eBay公式API（Sell Inventory API）** で自動化する。
- 画面操作（Playwright / PADによるブラウザ操作）での出品は行わない。
- 今回の範囲：新規出品（固定価格・単一SKU）、価格と在庫数の更新、結果のExcelへの書き戻し。
- 範囲外（後日検討）：バリエーション出品、オークション、受注・発送処理、仕入れ先リサーチの自動化。

## 2. 公式資料で確認できた事項（2026-12-18 時点）

出典：developer.ebay.com の「Inventory API Overview」「Required fields for publishing an offer」「publishOffer」の各ページ。

### 2.1 出品の流れ（Inventory API）

| 順番 | 内容 | メソッド・パス |
|---|---|---|
| 0 | 在庫拠点の登録（初回のみ） | `POST /location/{merchantLocationKey}` |
| 1 | 商品（在庫アイテム）の登録・更新 | `PUT /inventory_item/{sku}` |
| 2 | オファー（出品条件）の作成 | `POST /offer` |
| 3 | 公開（＝実際の出品） | `POST /offer/{offerId}/publish` |
| ― | 価格・数量の一括更新 | `POST /bulk_update_price_quantity` |
| ― | 出品費用の事前見積もり | `POST /offer/get_listing_fees` |
| ― | 出品の取り下げ | `POST /offer/{offerId}/withdraw` |
| ― | 一括版 | `bulk_create_or_replace_inventory_item` / `bulk_create_offer` / `bulk_publish_offer` |

- 作成時には任意の項目でも、**公開時には必須**になるものがあります（例：`merchantLocationKey` がないと、オファーは作れても公開で失敗します）。

### 2.2 公開に必要な項目

- **在庫拠点**：`merchantLocationKey`、住所（「市区町村・州/県・国」または「郵便番号・国」）
- **在庫アイテム**：`sku`、数量、`condition`、`product.title`、`product.description`、`product.aspects`（商品の属性）、`product.imageUrls`（画像を1枚以上）
- **オファー**：`sku`、`availableQuantity`、`marketplaceId`、`format`、`categoryId`、`listingPolicies`（`paymentPolicyId`・`returnPolicyId`・`fulfillmentPolicyId`）、`merchantLocationKey`、`pricingSummary.price`、`listingDuration`

### 2.3 前提条件

- eBay Developers Programのアカウントが必要です。
- 出品者アカウントで **ビジネスポリシーへのオプトイン** が必要です。そのうえで、支払い・返品・配送の3つのポリシーをAccount API v1で用意します（3つとも公開に必須）。
- 認可：`sell.inventory` と `sell.account` の2スコープは、どちらも **Authorization Code Grant（出品者本人の許可によるユーザートークン）** が必要です。
- 推奨：「Out-of-Stock Control」を有効にしておく。在庫が0になっても出品が最大90日残るため、補充すればそのまま再開できます。

### 2.4 ⚠ 重要な制約

> **Inventory APIで作った出品は、Seller Hubなど他の画面やツールでは編集できません。修正はすべてInventory API経由で行う必要があります。**（Inventory API Overviewより）

- 運用上の影響：API化した商品は、手作業でSeller Hubから直すことができなくなります。修正もこのシステムから行う前提になります。
- 既存の出品をAPI管理に移す `bulkMigrateListings` もありますが、追加の条件があります。既存出品は当面そのまま手作業で管理し、**新規出品だけをAPIで扱う** ことを推奨します。

### 2.5 未確認の事項（実装前に確認する）

- APIのベースURL（本番・Sandbox）、トークンの有効期限、APIの呼び出し回数の上限
  - OAuthのガイドページは、このセッションからは403で取得できませんでした。
- カテゴリごとの必須属性（aspects）と商品状態（condition）の値の一覧：Taxonomy API / Metadata APIで取得する想定です。
- サイズ表記の標準化（衣類・靴）、コインの状態の標準化の具体的な項目名

## 3. 全体構成

```
[Excel：商品マスタ]
   │ 読み込み（openpyxl。Excel本体は使わない）
   ▼
[Python 出品ツール ebay_lister]
   ├─ 入力チェック（必須項目・文字数・価格・画像URL）
   ├─ 変換（Excelの1行 → InventoryItem / Offer のJSON）
   ├─ eBay APIクライアント（OAuth・再試行・ログ）
   └─ 結果の書き戻し（結果ファイルへ）
   │
   ▼
[eBay Sell Inventory API]  ← まずSandboxで検証し、その後本番へ
```

- **言語**：Python。PCの調査結果を見てバージョンを決めます。
- **主なライブラリ（予定）**：`requests`、`openpyxl`、`keyring`（認証情報の保管）、`pydantic`（入力チェック）
- **PADの役割**：任意。決まった時刻にPythonスクリプトを起動するだけにします。フローの中身はPythonに集約し、既存のPADフローには手を入れません。
- **Playwright**：出品では使いません。

## 4. 処理の流れ（1回の実行）

1. 設定を読み込む（本番/Sandboxの切り替え、マーケットプレイスID、ポリシーID、拠点キー）
2. Excelを **読み取り専用** で開き、「出品対象」フラグが立っている行を取り出す
3. 各行の入力をチェックする。問題のある行はスキップし、理由を記録する
4. 実行モードに応じて処理する
   - `--dry-run`（既定）：送信するJSONと見積もり費用（`get_listing_fees`）だけを出力し、何も出品しない
   - `--publish`：「在庫アイテム登録 → オファー作成 → 公開」を実行する
5. 結果（SKU・offerId・listingId・エラー内容）を **別の結果ファイル** に書き出す
   - 元のExcelには書き込みません。どう書き戻すかは利用者と相談して決めます。

### 冪等性（同じ処理を2回実行しても壊れないこと）

- SKUを商品の一意なキーにします。`PUT /inventory_item/{sku}` は上書き型なので、再実行しても安全です。
- オファーは同じSKUで重複して作られないよう、作成前に `GET /offer?sku=...` で既存のものを確認します。

## 5. Excel入力の列構成（仮・確認が必要）

| 列 | 対応するAPIの項目 | 備考 |
|---|---|---|
| SKU | `sku` | 一意。既存の管理番号を流用できるか確認 |
| タイトル | `product.title` | 80文字以内（要確認） |
| 説明 | `product.description` | HTML可 |
| カテゴリID | `categoryId` | |
| 状態 | `condition` | eBayの列挙値に変換が必要 |
| 属性（ブランド・サイズ等） | `product.aspects` | カテゴリにより必須の属性が異なる |
| 画像URL（1〜n） | `product.imageUrls` | 公開されたURLが必要。画像のアップロード方法は別途検討 |
| 価格（USD） | `pricingSummary.price` | 利益計算シートとの関係を確認 |
| 数量 | `availableQuantity` | |
| 出品対象フラグ | ― | ツールが処理する行の判定に使う |

`Check02.xlsx`・`eBay_profit_test.xlsx`・`C:\eBay_benchmark.xlsx` の実際の列は、まだ確認できていません。

## 6. 安全対策

- **Sandboxを先に使う**：本番に切り替えるには、設定と実行時の明示的なオプションの両方が必要です。
- **dry-runを既定にする**：`--publish` を付けない限り、出品は行いません。
- **件数の上限**：1回の実行で出品する件数に上限を設けます（例：初期値は5件）。
- **認証情報**：App ID・Cert ID・リフレッシュトークンはWindows資格情報マネージャー（`keyring`）に保管します。Excel、ソースコード、Gitには入れません。
- **ログ**：送信したデータと応答を日付ごとのファイルに残します。トークンは記録しません。
- **元ファイルの保護**：入力用のExcelは読み取り専用で開きます。

## 7. 開発の段階

| 段階 | 内容 | 完了の条件 |
|---|---|---|
| 0 | PC環境の調査、Excelの列構成の確認 | `survey_env.ps1` の結果を共有済み |
| 1 | 開発者登録・Sandboxのキー発行・OAuth接続 | Sandboxでトークンが取得できる |
| 2 | ポリシーと在庫拠点の確認・作成（Sandbox） | ポリシーIDと拠点キーを取得できる |
| 3 | Excel → JSON変換と入力チェック、dry-run | dry-runの出力が人の目で正しいと確認できる |
| 4 | Sandboxで出品（1件 → 5件） | 公開に成功し、listingIdが記録される |
| 5 | 本番で1件だけ試験出品 | 画面で内容を確認できる |
| 6 | 価格・在庫の更新、PADからの定時起動 | 運用手順書ができる |

## 8. 決めていただきたいこと

1. 出品するマーケットプレイス（例：eBay US `EBAY_US`）と主な商品カテゴリ
2. 衣類・靴、コインを扱うかどうか（標準化ルールの対象になるか）
3. 既存の出品は手作業のまま残し、新規出品だけをAPIにする方針でよいか（2.4の制約による）
4. 商品画像の保管場所（公開URLが必要）
5. 結果をどこに書き戻すか（別ファイル／元のExcelの専用列）
