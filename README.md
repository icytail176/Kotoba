# Kotoba

[简体中文](#简体中文) · [日本語](#日本語) · [English](#english)

## 简体中文

Kotoba 是一款为中文使用者设计的 macOS 日语背词应用。内置 JLPT N5 至 N1 词书，支持卡片学习、间隔复习、拼写练习和进度统计。学习数据保存在这台 Mac 上，无需注册账号。

**[下载 Kotoba 0.3.0（Build 5）](https://github.com/icytail176/Kotoba/releases/download/v0.3.0/Kotoba-0.3.0-Build5-macOS-local-signed.zip)** · [更新说明](https://github.com/icytail176/Kotoba/releases/tag/v0.3.0) · macOS 26.5 或更高版本 · Apple silicon / Intel

### 0.3.0 更新内容

- **今日学习**采用了新布局，应用图标也已更新。首页优先显示未完成的学习组，接着推荐到期复习和新词。按 `Return` 执行推荐操作，`R` 复习，`L` 学新词，`⌘F` 搜索全部词书。
- **每日新词目标**默认为每本词书 20 个，可在设置中调整或关闭。假如每组设为 10 个，今天只差 5 个就达标，下一组就只出 5 个。达标后仍可主动加学。
- **暂停与续学**支持卡片学习、卡片重试、原词拼写和假名拼写。在同一台 Mac 上使用同一个数据库，可以继续上次未完成的一组学习。未提交的输入不会保存。修改词条或恢复备份后，应用可能会请你先核对有变化的词。
- **错词强化**可以单独练习今天或近 7 天出错的词义、单词拼写和假名。练习不会改变正式评价、今日进度或下次复习时间。
- **本地自动备份**默认开启。Kotoba 会在本机保留最近 7 个备份日的副本，每天只留最后一次成功的备份。

### 安装与更新

1. 下载 `Kotoba-0.3.0-Build5-macOS-local-signed.zip`。GitHub 自动生成的 Source code 压缩包只包含源码。
2. 如果已安装旧版，建议先在「设置」中导出 JSON 备份，然后退出 Kotoba。
3. 解压 ZIP，将 `Kotoba.app` 拖入「应用程序」文件夹。更新时选择替换旧版。
4. 打开 Kotoba。此版本采用本地签名，尚未经过 Apple 公证。如果 macOS 阻止首次打开，确认下载来源可信后，可在「系统设置 → 隐私与安全性」中选择「仍要打开」。无需关闭 Gatekeeper。

### 主要功能

#### JLPT 词书

| 词书 | 词条数 |
| --- | ---: |
| JLPT N5 | 802 |
| JLPT N4 | 755 |
| JLPT N3 | 1,817 |
| JLPT N2 | 3,206 |
| JLPT N1 | 4,029 |
| 合计 | 10,609 |

#### 卡片学习与间隔复习

根据记忆情况选择「忘记」「模糊」「认识」或「熟练」，Kotoba 会据此安排复习。复习表现持续稳定的单词可以自动标记为「已熟练」。正式评价后，部分卡片会在本组再次出现。重试不会重复写入正式评价或更改复习时间。

#### 两轮拼写

1. 根据中文释义和例句语境输入日语原词。需要时可以查看假名提示。
2. 看日语单词，用假名输入读音。

答错的词会在同一轮稍后再次出现。

#### 读音、词源与五十音图

- 学习卡片和单词详情显示罗马音。有音调数据的词还会显示音调型。
- 部分外来语可查看原词、来源语言、是否为和制语以及是否为部分借用。
- 五十音图可切换平假名和片假名，涵盖清音、浊音、半浊音、拗音，并单独标出历史假名「ゐ／ヰ」「ゑ／ヱ」。

#### 单词详情与管理

查看单词的读音、词源、活用形式、学习状态、下次复习时间和最近的正式复习记录。可以收藏单词、取消收藏，也可以将单词重置为未学习状态。

支持按单词、假名、中文释义、外来语原词或罗马音搜索。可按词书、JLPT 等级、词性、标签及学习状态筛选，也可单独查看收藏和易错词。排序方式包括默认顺序、最近学习时间、下次复习时间和遗忘次数。

#### 进度与统计

首页显示未来 7 天的复习预测。统计页可以查看近 7 天或 30 天的正式评价次数、新学单词数、手动和自动熟练数、拼写首答正确率、每日学习量、评价分布和易错词，还能查看累计学习词数与连续学习天数。

#### 键盘操作

主要学习操作都可通过键盘完成。点击应用内的「?」可查看快捷键列表。

#### CSV 导入与导出

导入 UTF-8 CSV 时，可以预览词条、查看出错行号和原因，并选择如何处理重复词条。词书可导出为标准 CSV。

#### JSON 备份与恢复

JSON V3 备份包含词书、词条、学习进度和复习记录。导入前会校验数据，支持选择重复数据处理方式，失败时会回滚。恢复会把记录导入现有词库，保留仅在本机存在的词条。

自动备份不包含设置、未完成学习组的暂停位置或未提交的答案。JSON 文件未加密。如果需要在另一台设备上留存副本，可从设置中导出到可信的存储位置。

### 数据与隐私

数据通过 SwiftData 保存在本机。应用不依赖云端数据库、在线 AI 服务或在线词典，未集成广告或跟踪 SDK。

### 从源码构建

项目采用 Swift、SwiftUI 和 SwiftData，不依赖第三方运行库。

```bash
git clone git@github.com:icytail176/Kotoba.git
cd Kotoba
```

使用 Xcode 27 打开 `Kotoba.xcodeproj`，选择 `Kotoba` 方案并运行。也可以在项目根目录执行以下命令运行测试。

```bash
xcodebuild test \
  -project Kotoba.xcodeproj \
  -scheme Kotoba \
  -destination 'platform=macOS' \
  CODE_SIGNING_ALLOWED=NO
```

### 第三方数据与署名

#### egg rolls / anki-jlpt-decks

内置 JLPT 词书、音调标签和外来语原词字段基于 [egg rolls / anki-jlpt-decks](https://github.com/5mdld/anki-jlpt-decks) 的数据整理和修改，原数据采用 [知识共享署名－非商业性使用 4.0 国际许可协议（CC BY-NC 4.0）](https://creativecommons.org/licenses/by-nc/4.0/)。

#### JMdict

外来语词源补充数据来自 Electronic Dictionary Research and Development Group 提供的 [JMdict](https://www.edrdg.org/jmdict/j_jmdict.html)。仅采用能与单词及读音明确匹配的 `lsource` 信息。JMdict 采用 [知识共享署名－相同方式共享 4.0 国际许可协议（CC BY-SA 4.0）](https://www.edrdg.org/edrdg/licence.html)。

生成方法与匹配规则见 `Scripts/generate_loanword_etymology.py`，完整声明见 `Kotoba/Resources/JMdict_NOTICE.txt`。复用第三方数据时，请遵守相应的许可和署名要求。

### 软件许可

本仓库目前没有单独的软件 `LICENSE` 文件。上述第三方数据各自适用相应许可。使用、修改或再分发其余代码及项目资源，需取得仓库所有者许可。

---

## 日本語

Kotoba は、中国語話者のための macOS ネイティブ日本語単語学習アプリです。内蔵の JLPT N5〜N1 単語帳で、カード学習、復習、スペリング練習、進捗の確認ができます。学習データはこの Mac に保存され、アカウント登録は不要です。

**[Kotoba 0.3.0（Build 5）をダウンロード](https://github.com/icytail176/Kotoba/releases/download/v0.3.0/Kotoba-0.3.0-Build5-macOS-local-signed.zip)** · [リリースノート](https://github.com/icytail176/Kotoba/releases/tag/v0.3.0) · macOS 26.5 以降 · Apple silicon / Intel

### 0.3.0 の主な変更点

**0.3.0（Build 5）** では、ホーム画面とアプリのアイコンを一新しました。

- ホームで学習を再開したり、復習や新出語の学習を始めたりできます。Return でおすすめの操作、R で復習、L で新出語の学習、⌘F で検索ができます。
- 新出語の目標は単語帳ごとに 1 日 20 語です。設定で変更または無効にできます。目標まで残り 5 語の場合は 5 語だけ出題し、達成後も追加で学べます。
- カード、再出題、単語のスペリング、仮名の練習は、同じ Mac とデータベースで再開できます。保存できるのは進行中の正式な学習グループ 1 件です。未送信の入力内容は保存されません。単語の編集や復元後は、変更された単語の確認が必要になる場合があります。
- 今日または直近 7 日間の間違いを、意味、表記、読みごとに練習できます。この練習では復習予定や正式な学習記録は変わりません。
- 自動バックアップは初期設定で有効です。バックアップに成功した直近 7 日分を、各日 1 件ずつこの Mac に保存します。

### インストールとアップデート

1. `Kotoba-0.3.0-Build5-macOS-local-signed.zip` をダウンロードします。GitHub の「Source code」には実行可能なアプリが含まれていません。既存のアプリを更新する場合は、設定からバックアップを書き出し、Kotoba を終了してください。
2. ZIP を展開します。
3. `Kotoba.app` を「アプリケーション」フォルダに移動します。更新時は旧バージョンを置き換えます。
4. `Kotoba.app` を起動します。

このビルドはローカル署名されており、Apple の公証は受けていません。初回起動時に macOS によって起動がブロックされた場合は、Finder で `Kotoba.app` を右クリックして「開く」を選び、確認ダイアログでもう一度「開く」を選択してください。必要に応じて「システム設定」→「プライバシーとセキュリティ」から「このまま開く」を選択できます。

Gatekeeper を無効にしたり、システム全体のセキュリティ設定を変更したりする必要はありません。

### 主な機能

#### JLPT N5〜N1 単語帳

10,609 語を収録しています。

| 単語帳 | 収録語数 |
| --- | ---: |
| JLPT N5 | 802 |
| JLPT N4 | 755 |
| JLPT N3 | 1,817 |
| JLPT N2 | 3,206 |
| JLPT N1 | 4,029 |
| 合計 | 10,609 |

#### SRS 学習・復習

カードの評価に応じて次回の復習をスケジュールします。評価は「忘れた」「あいまい」「わかる」「習得済み」の 4 段階です。

#### 自動習得

十分に安定した復習履歴を持つ単語を、自動的に「習得済み」として扱います。

#### カード強化

正式なカード評価の後、同じ学習セッション内で追加の強化を行います。強化中の回答は、正式な復習記録やスケジュールを重複して更新しません。

#### 2 段階のスペリング練習

- 中国語の意味や例文の文脈から、日本語の単語を入力します。必要に応じて仮名のヒントを表示できます。
- 日本語の単語を見て、読みを仮名で入力します。

誤答した単語は同じ段階の後半でもう一度出題されます。

#### ローマ字

学習カードと単語詳細に、読みのローマ字表記を表示します。

#### ピッチアクセント

内蔵データに対応するアクセント情報がある場合、学習カードと単語詳細にアクセント型を表示します。

#### 外来語の語源

対応する外来語では、原語、言語、和製語、部分借用などの情報を表示します。

#### 五十音図

平仮名と片仮名を切り替えながら、清音、濁音・半濁音、拗音を確認できます。歴史的仮名遣いの「ゐ／ヰ」「ゑ／ヱ」も区別して掲載しています。

#### 単語詳細

読み、ローマ字、ピッチアクセント、外来語の語源、学習状態、復習予定、最近の復習履歴を確認できます。お気に入りの切り替え、活用形の確認、学習状態を未学習に戻す操作にも対応しています。

#### 検索・フィルター・並べ替え

単語、読み、意味、外来語の原語、ローマ字を検索できます。単語帳、JLPT レベル、品詞、タグのほか、「すべて」「未学習」「復習中」「習得済み」「お気に入り」「苦手な単語」で絞り込めます。標準順、最近学習した順、次回復習順、忘却回数順で並べ替えられます。

#### 学習進捗と復習履歴

進捗は「未学習」「復習中」「習得済み」の 3 区分で表示します。単語詳細では、その単語に限定した最近の正式な復習履歴を確認できます。

#### 7 日間の復習予測

ホーム画面に、今後 7 日間の復習予定を表示します。

#### 学習統計

7 日間または 30 日間の範囲で、正式評価数、新しく学習した単語数、手動・自動の習得数、スペリング初回正答率、日別学習量、評価分布、苦手な単語を確認できます。累計学習語数と連続学習日数も表示します。

#### キーボード操作

主要な学習操作をキーボードで行えます。現在利用できるショートカットは、アプリ内の「?」ボタンから確認できます。

#### CSV インポート・エクスポート

UTF-8 CSV の事前検証、プレビュー、行単位のエラー表示、重複処理に対応しています。単語帳は標準 CSV 形式で書き出せます。

#### JSON バックアップ

JSON Backup V3 で、単語帳、単語、学習進捗、復習記録をバックアップおよび復元できます。インポート前の検証、重複データの処理方法の選択、失敗時のロールバックに対応しています。

自動バックアップは初期設定で有効です。保存済みの変更があると、この Mac に 1 日 1 件、直近 7 日分の成功したバックアップを残します。設定や学習の中断位置、入力途中の内容は含まれません。JSON ファイルは暗号化されていません。別の端末にも保存するには、設定から書き出してください。復元は既存のデータに取り込む方式で、端末にしかない単語は残ります。

### データとプライバシー

- 学習データは、この Mac 上の SwiftData ストアに保存されます。
- アカウント登録は不要です。
- 現行バージョンはクラウドデータベース、オンライン AI / LLM、オンライン辞書に依存しません。
- 現行のソースコードには、広告 SDK やトラッキング SDK は含まれていません。

### 開発情報

- Swift
- SwiftUI
- SwiftData
- Xcode 27
- macOS ネイティブアプリ

サードパーティーのランタイム依存関係はありません。

### ソースからのビルド

```bash
git clone git@github.com:icytail176/Kotoba.git
cd Kotoba
```

`Kotoba.xcodeproj` を Xcode 27 で開き、`Kotoba` スキームを選択して実行します。

コマンドラインからテストを実行するには、次のコマンドを使います。

```bash
xcodebuild test \
  -project Kotoba.xcodeproj \
  -scheme Kotoba \
  -destination 'platform=macOS' \
  CODE_SIGNING_ALLOWED=NO
```

### 第三者データと出典

#### egg rolls / anki-jlpt-decks

内蔵 JLPT 単語帳、ピッチアクセントのタグ、外来語の原型フィールドは、[egg rolls / anki-jlpt-decks](https://github.com/5mdld/anki-jlpt-decks) のデータを整理・変更して使用しています。このデータは [Creative Commons Attribution-NonCommercial 4.0 International (CC BY-NC 4.0)](https://creativecommons.org/licenses/by-nc/4.0/) の下で提供されています。

#### JMdict

外来語の語源データを補うため、Electronic Dictionary Research and Development Group が提供する [JMdict](https://www.edrdg.org/jmdict/j_jmdict.html) のうち、単語と読みに明確に対応する `lsource` 情報のみを保守的に使用しています。JMdict は [Creative Commons Attribution-ShareAlike 4.0 International (CC BY-SA 4.0)](https://www.edrdg.org/edrdg/licence.html) の下で提供されています。

生成方法と照合規則は `Scripts/generate_loanword_etymology.py`、詳細な声明は `Kotoba/Resources/JMdict_NOTICE.txt` にあります。第三者データを再利用する場合は、それぞれのライセンスとクレジット表記の要件を確認してください。

### ライセンス

このリポジトリには、現時点でソフトウェア本体を対象とする独立した `LICENSE` ファイルは含まれていません。上記の第三者データには、それぞれのライセンスが適用されます。それ以外のコードとプロジェクト資産の利用、変更、再配布には、リポジトリ所有者の許可が必要です。

---

## English

Kotoba is a native macOS app for Chinese-speaking learners of Japanese. Study and review vocabulary with built-in JLPT N5–N1 wordbooks, practice spelling and track your progress. Your data stays on your Mac, and you can start without an account.

**[Download Kotoba 0.3.0 (Build 5)](https://github.com/icytail176/Kotoba/releases/download/v0.3.0/Kotoba-0.3.0-Build5-macOS-local-signed.zip)** · [Release notes](https://github.com/icytail176/Kotoba/releases/tag/v0.3.0) · macOS 26.5 or later · Apple silicon / Intel

### What’s new in 0.3.0

**0.3.0 (Build 5)** introduces a redesigned Home screen and a new app icon.

- Home prioritizes your unfinished group, due reviews and new words. Press Return for the suggested action, R for review, L for new words or ⌘F to search.
- The daily goal defaults to 20 new words per book. Adjust it or turn it off in Settings. If only five words remain in today’s plan, the next group contains five. You can choose to study more after reaching the goal.
- Resume one formal group on the same Mac and database, including card retries and both spelling rounds. Unsubmitted text is discarded. Editing words or restoring a backup may require reviewing changes before continuing.
- Practice missed meanings, spellings and readings from today or the last seven days. Practice leaves formal ratings, daily totals and review dates unchanged.
- Automatic backups are on by default. Kotoba keeps one local copy for each of the last seven dates with a successful backup.

### Installation and updates

1. Download `Kotoba-0.3.0-Build5-macOS-local-signed.zip`. The GitHub source archives contain no runnable app. If upgrading, export a backup from Settings and quit Kotoba first.
2. Extract the ZIP archive.
3. Move `Kotoba.app` to Applications, replacing the old copy if you’re updating.
4. Launch `Kotoba.app`.

This build is locally signed and is not notarized by Apple. If macOS blocks the first launch, right-click `Kotoba.app` in Finder, choose Open, and then confirm Open in the dialog. If necessary, use Open Anyway under System Settings → Privacy & Security.

You do not need to disable Gatekeeper or change system-wide security settings.

### Features

#### JLPT N5–N1 Wordbooks

Kotoba includes 10,609 vocabulary entries.

| Wordbook | Entries |
| --- | ---: |
| JLPT N5 | 802 |
| JLPT N4 | 755 |
| JLPT N3 | 1,817 |
| JLPT N2 | 3,206 |
| JLPT N1 | 4,029 |
| Total | 10,609 |

#### SRS Study and Review

Choose Forgot, Unsure, Know or Mastered on each card. Kotoba schedules the next review based on your rating.

#### Automatic Mastery

Words with a sufficiently stable review history can be marked as mastered automatically.

#### Card Reinforcement

After the formal card rating, Kotoba adds reinforcement within the same study session. Reinforcement answers do not create duplicate formal review records or reschedule the word.

#### Two-Stage Spelling Practice

- Enter the Japanese word from its Chinese meaning or example context. A kana hint is available when needed.
- Enter the kana reading from the Japanese word.

Missed words return later in the same stage until answered correctly.

#### Romaji

Study cards and word details show a romaji rendering of the reading.

#### Pitch Accent

When supported by the bundled data, study cards and word details show the pitch-accent pattern.

#### Loanword Etymology

Supported loanwords can show the source term, source language, wasei status, and partial-borrowing information.

#### Kana Chart

The kana chart switches between hiragana and katakana and covers basic kana, voiced and semi-voiced kana, and yōon combinations. Historical kana such as ゐ / ヰ and ゑ / ヱ are identified separately.

#### Word Details

Word details include the reading, romaji, pitch accent, loanword etymology, learning state, review schedule, and recent review history. You can also toggle favorites, inspect locally generated conjugations, or reset a word to the unlearned state.

#### Search, Filters, and Sorting

Search covers the expression, reading, meaning, loanword source term, and romaji. Filter by wordbook, JLPT level, part of speech, tag, or the All, Unlearned, Reviewing, Mastered, Favorites, and Difficult categories. Sort by default order, most recently studied, next review, or lapse count.

#### Learning Progress and Review History

Progress is summarized as Unlearned, Reviewing, or Mastered. Word details show recent formal review history scoped to the selected word.

#### Seven-Day Review Forecast

The Home screen shows scheduled reviews for the next seven days.

#### Learning Statistics

Choose a 7-day or 30-day range to inspect formal ratings, newly learned words, manual and automatic mastery, first-pass spelling accuracy, daily activity, rating distribution, and difficult words. Kotoba also shows total learned words and the current study streak.

#### Keyboard Control

Core study actions are available from the keyboard. The in-app `?` button lists the currently supported shortcuts.

#### CSV Import and Export

UTF-8 CSV import includes preflight validation, a preview, row-level error reporting, and duplicate handling. Wordbooks can be exported in the standard CSV format.

#### JSON Backup

JSON Backup V3 can back up and restore wordbooks, vocabulary, learning progress, and review records. Imports support validation, duplicate-handling strategies, and rollback on failure.

Automatic backup is on by default. After saved changes, Kotoba keeps the latest successful local copy for each of up to seven distinct backup dates. Settings, session checkpoints and draft answers stay outside the backup. The JSON files are unencrypted. Use Settings to export a separate copy to trusted storage. Restoring imports records into the current library and keeps words found only on this Mac.

### Data & Privacy

- Learning data is stored in a SwiftData store on your Mac.
- No account is required.
- The current version does not depend on a cloud database, online AI / LLM services, or an online dictionary.
- The current source does not include advertising or tracking SDKs.

### Development

- Swift
- SwiftUI
- SwiftData
- Xcode 27
- Native macOS application

Kotoba has no third-party runtime dependencies.

### Building from Source

```bash
git clone git@github.com:icytail176/Kotoba.git
cd Kotoba
```

Open `Kotoba.xcodeproj` in Xcode 27, select the `Kotoba` scheme, and run the project.

Run the tests from the project directory with the following command.

```bash
xcodebuild test \
  -project Kotoba.xcodeproj \
  -scheme Kotoba \
  -destination 'platform=macOS' \
  CODE_SIGNING_ALLOWED=NO
```

### Third-Party Data & Attribution

#### egg rolls / anki-jlpt-decks

The built-in JLPT wordbooks, pitch-accent tags, and loanword source-form fields are based on organized and modified data from [egg rolls / anki-jlpt-decks](https://github.com/5mdld/anki-jlpt-decks). That data is provided under the [Creative Commons Attribution-NonCommercial 4.0 International license (CC BY-NC 4.0)](https://creativecommons.org/licenses/by-nc/4.0/).

#### JMdict

As a supplement to the loanword etymology sidecar, Kotoba conservatively uses only explicit `lsource` information from [JMdict](https://www.edrdg.org/jmdict/j_jmdict.html) that can be matched unambiguously by word and reading. JMdict is provided by the Electronic Dictionary Research and Development Group under the [Creative Commons Attribution-ShareAlike 4.0 International license (CC BY-SA 4.0)](https://www.edrdg.org/edrdg/licence.html).

The generator and matching rules are in `Scripts/generate_loanword_etymology.py`, and the full notice is preserved in `Kotoba/Resources/JMdict_NOTICE.txt`. Review the applicable license and attribution requirements before reusing third-party data.

### License

This repository currently does not include a standalone `LICENSE` file for the software itself. The third-party data described above remains subject to its respective license. Permission from the repository owner is required to use, modify, or redistribute the remaining code and project assets.
