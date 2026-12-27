<p align="center">
  <img src="Kotoba/Assets.xcassets/AppIcon.appiconset/256.png" width="112" height="112" alt="Kotoba">
</p>

<h1 align="center">Kotoba</h1>

<p align="center">
  <strong>JLPT N5–N1</strong>　·　macOS 26.5+ (Apple silicon / Intel)　·　Windows 11 x64
</p>

<p align="center">
  <a href="#简体中文">简体中文</a>　·　<a href="#日本語">日本語</a>　·　<a href="#english">English</a>
</p>

## 简体中文

Kotoba 是为中文使用者设计的日语背词应用，支持 macOS 和 Windows。用内置的 **10,609 个 JLPT 词条**练习读音、拼写和词义。学习记录保存在本机，无需注册账号。

**[↓ macOS · Build 5 (ZIP)](https://github.com/icytail176/Kotoba/releases/download/v0.3.0/Kotoba-0.3.0-Build5-macOS-local-signed.zip)**　·　**[↓ Windows 11 x64 (EXE)](https://github.com/icytail176/Kotoba/releases/download/v0.3.0/Kotoba-0.3.0-Windows-x64-setup.exe)**　·　[更新说明](https://github.com/icytail176/Kotoba/releases/tag/v0.3.0)

### Windows 11 x64

Windows 版支持每日目标、暂停续学、错词强化和自动备份。安装包未签名，首次安装若缺少 WebView2，需要联网下载。安装后请从开始菜单打开 **Kotoba**，在「设置 → 关于 Kotoba」中查看 Windows 0.3.0。

**更新旧版**　先导出 Windows JSON 备份，退出应用，再将 `%APPDATA%\com.fumi.kotoba.windows.preview` 整个文件夹复制到安全位置。运行上方 EXE，使用默认安装位置。新版沿用原数据目录。若开始菜单中有两个入口，请只打开 **Kotoba**。从 W2 升级后，旧版无法读取更新后的数据库。两端不自动同步，JSON 备份不互通。可用 CSV 转移单词。

[Windows 使用指南](windows/README.md)

### macOS 版更新与使用指南

| 功能 | 变化 |
| --- | --- |
| **今日学习** | 新首页优先显示未完成的学习组，再推荐到期复习和新词。应用图标也已更新。 |
| **每日目标** | 每本词书默认每天学 20 个新词，可调整或关闭。只差 5 个达标时，下一组就出 5 个。达标后还可以加学。 |
| **暂停续学** | 在同一台 Mac、同一词库中，可从卡片学习、卡片重试或拼写中断处继续。只保留一组进度，未提交的答案不会保存。 |
| **错词强化** | 按词义、单词拼写或假名重练今天或近 7 天的错词，不影响正式评价、今日进度和复习时间。 |
| **自动备份** | 默认开启。在本机保留最近 7 个备份日的副本，每天只留最后一次成功的备份。 |

<kbd>Return</kbd> 执行推荐操作　<kbd>R</kbd> 复习　<kbd>L</kbd> 学新词　<kbd>⌘ F</kbd> 搜索

### 安装与更新

1. 下载 `Kotoba-0.3.0-Build5-macOS-local-signed.zip`。GitHub 的 Source code 压缩包只包含源码。
2. 如果已安装旧版，先在「设置」中导出 JSON 备份，然后退出 Kotoba。
3. 解压 ZIP，将 `Kotoba.app` 拖入「应用程序」文件夹，更新时替换旧版，然后打开应用。

> **首次打开**　此版本采用本地签名，尚未经过 Apple 公证。如果 macOS 阻止启动，确认下载来源可信后，可在「系统设置 → 隐私与安全性」中选择「仍要打开」。无需关闭 Gatekeeper。

### 内置词书与使用指南

| JLPT N5 | JLPT N4 | JLPT N3 | JLPT N2 | JLPT N1 | 合计 |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 802 | 755 | 1,817 | 3,206 | 4,029 | **10,609** |

<details>
<summary><strong>卡片、拼写与五十音图</strong></summary>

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

</details>

<details>
<summary><strong>单词管理、复习预测与学习统计</strong></summary>

#### 单词详情与管理

查看单词的读音、词源、活用形式、学习状态、下次复习时间和最近的正式复习记录。可以收藏单词、取消收藏，也可以将单词重置为未学习状态。

支持按单词、假名、中文释义、外来语原词或罗马音搜索。可按词书、JLPT 等级、词性、标签及学习状态筛选，也可单独查看收藏和易错词。排序方式包括默认顺序、最近学习时间、下次复习时间和遗忘次数。

#### 进度与统计

首页显示未来 7 天的复习预测。统计页可以查看近 7 天或 30 天的正式评价次数、新学单词数、手动和自动熟练数、拼写首答正确率、每日学习量、评价分布和易错词，还能查看累计学习词数与连续学习天数。

#### 键盘操作

主要学习操作都可通过键盘完成。点击应用内的「?」可查看快捷键列表。

</details>

<details>
<summary><strong>CSV 导入导出、备份恢复与隐私</strong></summary>

#### CSV 导入与导出

导入 UTF-8 CSV 时，可以预览词条、查看出错行号和原因，并选择如何处理重复词条。词书可导出为标准 CSV。

#### JSON 备份与恢复

JSON V3 备份包含词书、词条、学习进度和复习记录。导入前会校验数据，支持选择重复数据处理方式，失败时会回滚。恢复会把记录导入现有词库，保留仅在本机存在的词条。

自动备份不包含设置、未完成学习组的暂停位置或未提交的答案。JSON 文件未加密。如果需要在另一台设备上留存副本，可从设置中导出到可信的存储位置。

修改词条或恢复备份后，继续学习前可能需要先核对有变化的词。

#### 数据与隐私

数据通过 SwiftData 保存在本机。应用不依赖云端数据库、在线 AI 服务或在线词典，未集成广告或跟踪 SDK。

</details>

<details>
<summary><strong>从源码构建与测试</strong></summary>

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

</details>

<details>
<summary><strong>第三方数据、署名与软件许可</strong></summary>

#### egg rolls / anki-jlpt-decks

内置 JLPT 词书、音调标签和外来语原词字段基于 [egg rolls / anki-jlpt-decks](https://github.com/5mdld/anki-jlpt-decks) 的数据整理和修改，原数据采用 [知识共享署名－非商业性使用 4.0 国际许可协议（CC BY-NC 4.0）](https://creativecommons.org/licenses/by-nc/4.0/)。

#### JMdict

外来语词源补充数据来自 Electronic Dictionary Research and Development Group 提供的 [JMdict](https://www.edrdg.org/jmdict/j_jmdict.html)。仅采用能与单词及读音明确匹配的 `lsource` 信息。JMdict 采用 [知识共享署名－相同方式共享 4.0 国际许可协议（CC BY-SA 4.0）](https://www.edrdg.org/edrdg/licence.html)。

生成方法与匹配规则见 `Scripts/generate_loanword_etymology.py`，完整声明见 `Kotoba/Resources/JMdict_NOTICE.txt`。复用第三方数据时，请遵守相应的许可和署名要求。

#### 软件许可

本仓库目前没有单独的软件 `LICENSE` 文件。上述第三方数据各自适用相应许可。使用、修改或再分发其余代码及项目资源，需取得仓库所有者许可。

</details>

[↑ 回到顶部](#kotoba)

---

## 日本語

Kotoba は、中国語話者向けの日本語学習アプリで、macOS と Windows に対応しています。JLPT N5〜N1 の **10,609 語**で、読み・表記・意味を練習できます。学習記録は端末に保存され、アカウント登録は不要です。

**[↓ macOS · Build 5 (ZIP)](https://github.com/icytail176/Kotoba/releases/download/v0.3.0/Kotoba-0.3.0-Build5-macOS-local-signed.zip)**　·　**[↓ Windows 11 x64 (EXE)](https://github.com/icytail176/Kotoba/releases/download/v0.3.0/Kotoba-0.3.0-Windows-x64-setup.exe)**　·　[リリースノート](https://github.com/icytail176/Kotoba/releases/tag/v0.3.0)

### Windows 11 x64

Windows 版では、毎日の目標設定、学習の中断と再開、苦手な単語の練習、自動バックアップが使えます。インストーラーは未署名です。WebView2 がない場合は初回インストール時にネット接続が必要です。スタートメニューから **Kotoba** を起動し、「设置 → 关于 Kotoba」で Windows 0.3.0 と表示されることを確認してください。

**旧版からの更新**　Windows 版の JSON バックアップを書き出して終了し、`%APPDATA%\com.fumi.kotoba.windows.preview` フォルダー全体を別の場所にコピーしてください。上の EXE を実行し、既定の場所にインストールします。データの保存先は変わりません。スタートメニューに 2 つの項目がある場合は **Kotoba** のみを起動してください。W2 では更新後のデータベースを開けません。両 OS 間の自動同期はなく、JSON バックアップに互換性はありません。単語の移行には CSV を使えます。

[Windows 版ガイド](windows/README.md)

### macOS 版の変更点と使い方

| 機能 | 変更点 |
| --- | --- |
| **ホーム** | ホーム画面とアイコンを一新しました。中断した学習、期限の来た復習、新出語の順に案内します。 |
| **毎日の目標** | 単語帳ごとに 1 日 20 語が初期設定です。残り 5 語なら次の出題は 5 語。達成後も追加で学べます。目標は変更・無効化できます。 |
| **学習の再開** | 同じ Mac とデータベースで、カード、再出題、2 段階のスペリング練習を再開できます。保存は 1 グループまでで、未送信の入力は含みません。 |
| **苦手な単語** | 今日または直近 7 日間に間違えた単語を、意味・表記・読み別に練習できます。正式な評価、今日の進捗、復習予定には影響しません。 |
| **自動バックアップ** | 初期設定で有効です。バックアップに成功した直近 7 日分を、各日最後の 1 件ずつこの Mac に保存します。 |

<kbd>Return</kbd> おすすめの操作　<kbd>R</kbd> 復習　<kbd>L</kbd> 新出語　<kbd>⌘ F</kbd> 検索

### インストールとアップデート

1. `Kotoba-0.3.0-Build5-macOS-local-signed.zip` をダウンロードします。GitHub の「Source code」には実行可能なアプリは含まれていません。
2. 更新する場合は、設定から JSON バックアップを書き出し、Kotoba を終了します。
3. ZIP を展開し、`Kotoba.app` を「アプリケーション」フォルダに移動します。更新時は旧バージョンを置き換えてから起動します。

> **初回起動**　このビルドはローカル署名済みで、Apple の公証は受けていません。起動がブロックされた場合は、入手元を確認したうえで「システム設定 → プライバシーとセキュリティ」から「このまま開く」を選択できます。Gatekeeper を無効にする必要はありません。

### 内蔵単語帳と使い方

| JLPT N5 | JLPT N4 | JLPT N3 | JLPT N2 | JLPT N1 | 合計 |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 802 | 755 | 1,817 | 3,206 | 4,029 | **10,609** |

<details>
<summary><strong>カード・スペリング・五十音図</strong></summary>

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

</details>

<details>
<summary><strong>単語管理・復習予測・学習統計</strong></summary>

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

</details>

<details>
<summary><strong>CSV・バックアップ・プライバシー</strong></summary>

#### CSV インポート・エクスポート

UTF-8 CSV の事前検証、プレビュー、行単位のエラー表示、重複処理に対応しています。単語帳は標準 CSV 形式で書き出せます。

#### JSON バックアップ

JSON Backup V3 で、単語帳、単語、学習進捗、復習記録をバックアップおよび復元できます。インポート前の検証、重複データの処理方法の選択、失敗時のロールバックに対応しています。

自動バックアップは初期設定で有効です。保存済みの変更があると、この Mac に 1 日 1 件、直近 7 日分の成功したバックアップを残します。設定や学習の中断位置、入力途中の内容は含まれません。JSON ファイルは暗号化されていません。別の端末にも保存するには、設定から書き出してください。復元は既存のデータに取り込む方式で、端末にしかない単語は残ります。

単語の編集やバックアップの復元後は、再開前に変更内容の確認が必要になる場合があります。

#### データとプライバシー

- 学習データは、この Mac 上の SwiftData ストアに保存されます。
- アカウント登録は不要です。
- 現行バージョンはクラウドデータベース、オンライン AI / LLM、オンライン辞書に依存しません。
- 現行のソースコードには、広告 SDK やトラッキング SDK は含まれていません。

</details>

<details>
<summary><strong>ソースからのビルドとテスト</strong></summary>

Swift、SwiftUI、SwiftData を使用しています。サードパーティーのランタイム依存関係はありません。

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

</details>

<details>
<summary><strong>第三者データ・出典・ライセンス</strong></summary>

#### egg rolls / anki-jlpt-decks

内蔵 JLPT 単語帳、ピッチアクセントのタグ、外来語の原型フィールドは、[egg rolls / anki-jlpt-decks](https://github.com/5mdld/anki-jlpt-decks) のデータを整理・変更して使用しています。このデータは [Creative Commons Attribution-NonCommercial 4.0 International (CC BY-NC 4.0)](https://creativecommons.org/licenses/by-nc/4.0/) の下で提供されています。

#### JMdict

外来語の語源データを補うため、Electronic Dictionary Research and Development Group が提供する [JMdict](https://www.edrdg.org/jmdict/j_jmdict.html) のうち、単語と読みに明確に対応する `lsource` 情報のみを保守的に使用しています。JMdict は [Creative Commons Attribution-ShareAlike 4.0 International (CC BY-SA 4.0)](https://www.edrdg.org/edrdg/licence.html) の下で提供されています。

生成方法と照合規則は `Scripts/generate_loanword_etymology.py`、詳細な声明は `Kotoba/Resources/JMdict_NOTICE.txt` にあります。第三者データを再利用する場合は、それぞれのライセンスとクレジット表記の要件を確認してください。

#### ライセンス

このリポジトリには、現時点でソフトウェア本体を対象とする独立した `LICENSE` ファイルは含まれていません。上記の第三者データには、それぞれのライセンスが適用されます。それ以外のコードとプロジェクト資産の利用、変更、再配布には、リポジトリ所有者の許可が必要です。

</details>

[↑ 先頭へ戻る](#kotoba)

---

## English

Kotoba is a macOS and Windows app for Chinese-speaking learners of Japanese. Practice readings, spelling and meanings with **10,609 JLPT entries**. Progress stays on your device. No account required.

**[↓ macOS · Build 5 (ZIP)](https://github.com/icytail176/Kotoba/releases/download/v0.3.0/Kotoba-0.3.0-Build5-macOS-local-signed.zip)**　·　**[↓ Windows 11 x64 (EXE)](https://github.com/icytail176/Kotoba/releases/download/v0.3.0/Kotoba-0.3.0-Windows-x64-setup.exe)**　·　[Release notes](https://github.com/icytail176/Kotoba/releases/tag/v0.3.0)

### Windows 11 x64

Windows supports daily goals, session resume, mistake practice and automatic backups. The installer is unsigned. Setup needs internet access if WebView2 is missing. Open **Kotoba** from the Start menu. 设置 → 关于 Kotoba shows Windows 0.3.0.

**Upgrading**　Export a Windows JSON backup, quit the app and copy the entire `%APPDATA%\com.fumi.kotoba.windows.preview` folder to a safe location. Run the EXE above and use the default installation location. Kotoba reuses your data folder. If you see two Start menu entries, open only **Kotoba**. W2 cannot open the upgraded database. There is no cross-device sync. Windows and macOS use incompatible JSON backups. Use CSV to transfer vocabulary.

[Windows guide](windows/README.md)

### macOS release notes and guide

| Feature | Changes |
| --- | --- |
| **Home** | Home prioritizes unfinished groups, then due reviews and new words. Kotoba also has a new icon. |
| **Daily goals** | Start with 20 new words a day per book. If five remain, the next group has five. You can study more after reaching your goal, change it or turn it off. |
| **Resume** | Continue one unfinished group on the same Mac and database, including card retries and both spelling rounds. Draft answers are discarded. |
| **Mistake practice** | Revisit meanings, spellings or readings missed today or in the last seven days. Formal ratings, daily totals and review dates stay unchanged. |
| **Local backup** | On by default. Kotoba keeps the last successful copy from each of the seven most recent backup dates. |

<kbd>Return</kbd> Suggested action　<kbd>R</kbd> Review　<kbd>L</kbd> New words　<kbd>⌘ F</kbd> Search

### Installation and updates

1. Download `Kotoba-0.3.0-Build5-macOS-local-signed.zip`. The GitHub source archives contain only the source code.
2. If upgrading, export a JSON backup from Settings and quit Kotoba.
3. Extract the ZIP and move `Kotoba.app` to Applications. Replace the old copy if updating, then open Kotoba.

> **First launch** This build is locally signed and has not been notarized by Apple. If macOS blocks it, verify the download source before using **Open Anyway** under System Settings → Privacy & Security. Leave Gatekeeper enabled.

### Wordbooks and guides

| JLPT N5 | JLPT N4 | JLPT N3 | JLPT N2 | JLPT N1 | Total |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 802 | 755 | 1,817 | 3,206 | 4,029 | **10,609** |

<details>
<summary><strong>Flashcards, spelling and the kana chart</strong></summary>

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

</details>

<details>
<summary><strong>Word management, review forecast and statistics</strong></summary>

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

</details>

<details>
<summary><strong>CSV, backups and privacy</strong></summary>

#### CSV Import and Export

UTF-8 CSV import includes preflight validation, a preview, row-level error reporting, and duplicate handling. Wordbooks can be exported in the standard CSV format.

#### JSON Backup

JSON Backup V3 can back up and restore wordbooks, vocabulary, learning progress, and review records. Imports support validation, duplicate-handling strategies, and rollback on failure.

Automatic backup is on by default. After saved changes, Kotoba keeps the latest successful local copy for each of up to seven distinct backup dates. Settings, session checkpoints and draft answers stay outside the backup. The JSON files are unencrypted. Use Settings to export a separate copy to trusted storage. Restoring imports records into the current library and keeps words found only on this Mac.

After editing words or restoring a backup, you may need to review changes before resuming.

#### Data & Privacy

- Learning data is stored in a SwiftData store on your Mac.
- No account is required.
- The current version does not depend on a cloud database, online AI / LLM services, or an online dictionary.
- The current source does not include advertising or tracking SDKs.

</details>

<details>
<summary><strong>Build and test from source</strong></summary>

Kotoba uses Swift, SwiftUI and SwiftData with no third-party runtime dependencies.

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

</details>

<details>
<summary><strong>Third-party data, attribution and licensing</strong></summary>

#### egg rolls / anki-jlpt-decks

The built-in JLPT wordbooks, pitch-accent tags, and loanword source-form fields are based on organized and modified data from [egg rolls / anki-jlpt-decks](https://github.com/5mdld/anki-jlpt-decks). That data is provided under the [Creative Commons Attribution-NonCommercial 4.0 International license (CC BY-NC 4.0)](https://creativecommons.org/licenses/by-nc/4.0/).

#### JMdict

As a supplement to the loanword etymology sidecar, Kotoba conservatively uses only explicit `lsource` information from [JMdict](https://www.edrdg.org/jmdict/j_jmdict.html) that can be matched unambiguously by word and reading. JMdict is provided by the Electronic Dictionary Research and Development Group under the [Creative Commons Attribution-ShareAlike 4.0 International license (CC BY-SA 4.0)](https://www.edrdg.org/edrdg/licence.html).

The generator and matching rules are in `Scripts/generate_loanword_etymology.py`, and the full notice is preserved in `Kotoba/Resources/JMdict_NOTICE.txt`. Review the applicable license and attribution requirements before reusing third-party data.

#### License

This repository currently does not include a standalone `LICENSE` file for the software itself. The third-party data described above remains subject to its respective license. Permission from the repository owner is required to use, modify, or redistribute the remaining code and project assets.

</details>

[↑ Back to top](#kotoba)
