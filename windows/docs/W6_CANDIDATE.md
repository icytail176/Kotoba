# Kotoba for Windows · 0.3.0 W6 RC

[中文](#中文) · [日本語](#日本語) · [English](#english)

## 中文

**Windows 11 x64 发布候选版**　使用随包的 `Kotoba-Preview-0.3.0-W6-x64-setup.exe` 安装到当前用户。安装程序未签名，安装前请对照随包的 SHA-256 清单。缺少 WebView2 时首次安装需要联网。安装后，词库与学习记录保存在本机，可离线学习。若另有 MSI，只选一种安装方式。已用 W2 EXE 安装的用户请继续用 EXE。

**从 W2 升级**　程序名称仍为 Kotoba Preview，版本号仍为 0.3.0。请在「设置」底部确认显示 W6 发布候选版。

1. 在 W2 的设置里将 Windows 备份导出到应用数据目录之外。完全退出程序，另行复制整个 `%APPDATA%\com.fumi.kotoba.windows.preview` 文件夹。
2. 安装 W6 并打开一次。数据库将从结构 4 升到 5。核对当前词书、学习记录、收藏和自动备份。
3. W2 无法直接打开结构 5。若需回退，先导出 W6 备份并退出，另存整个 W6 数据目录。仅用升级前的副本恢复 W2，保留两份数据。

**今日学习**　Enter 续学或执行首页建议，R 复习，L 学新词，Ctrl+F 搜索，Esc 暂停。每日新词目标默认 20，各词书分开计算。错词强化不改变正式复习时间。

**备份范围**　支持 Windows v1/v2 JSON，导出 v2。自动备份最多保留 7 个本地日期。暂停中的组仅保存在原数据库，JSON 不含暂停位置或本机设置。Mac V3 备份不兼容，两端没有同步。CSV 用于搬运词条。

**macOS**　[下载 Kotoba 0.3.0 Build 5](https://github.com/icytail176/Kotoba/releases/tag/v0.3.0)。Windows 安装包与 Mac 应用分开提供。

## 日本語

**Windows 11 x64 リリース候補版**　同梱の `Kotoba-Preview-0.3.0-W6-x64-setup.exe` で現在のユーザーにインストールします。インストーラーは未署名です。実行前に SHA-256 一覧と照合してください。WebView2 がない場合、初回インストール時にインターネット接続が必要です。学習はオフラインで利用できます。MSI との併用は避けてください。W2 を EXE でインストールした場合は、引き続き EXE を使います。

**W2 からの更新**　アプリ名とバージョンは Kotoba Preview 0.3.0 のままです。「设置」の下部に W6 と表示されます。

1. W2 の「设置」から Windows バックアップをアプリのデータフォルダー外に書き出します。アプリを終了し、`%APPDATA%\com.fumi.kotoba.windows.preview` フォルダー全体も別の場所にコピーします。
2. W6 を起動するとデータベースのスキーマが 4 から 5 に更新されます。単語帳、学習履歴、お気に入り、自動バックアップを確認してください。
3. W2 ではスキーマ 5 を開けません。元に戻す場合は W6 のバックアップを書き出し、終了後にデータフォルダーを別途保存してください。W2 では更新前のコピーを使います。

**学習**　Enter で続きやおすすめの学習を開始します。R は復習、L は新出語、Ctrl+F は検索、Esc は一時停止です。新出語の目標は単語帳ごとに 1 日 20 語が初期値です。間違えた単語の練習では復習予定は変わりません。

**バックアップ**　Windows の JSON v1/v2 を読み込み、v2 で書き出します。自動バックアップは最大 7 日分です。一時停止位置と端末の設定は JSON に含まれません。Mac V3 との互換性や端末間の同期はありません。CSV で単語を移せます。

**macOS**　[提供中の Kotoba 0.3.0 Build 5](https://github.com/icytail176/Kotoba/releases/tag/v0.3.0) をお使いください。

## English

**Windows 11 x64 release candidate**　Use the included `Kotoba-Preview-0.3.0-W6-x64-setup.exe` for a per-user installation. The installer is unsigned. Compare its SHA-256 with the included list before running it. Setup needs internet access if WebView2 is missing. Study works offline. Choose one installer format. If you installed W2 with the EXE, keep using the EXE.

**Upgrading from W2**　The app still identifies as Kotoba Preview 0.3.0. Look for W6 at the bottom of 设置.

1. Export a Windows backup from W2 to a separate folder. Quit the app and copy the entire `%APPDATA%\com.fumi.kotoba.windows.preview` folder to a safe location.
2. Install and open W6. The database upgrades from schema 4 to 5. Verify your wordbook, history, favorites and automatic backups.
3. W2 cannot open schema 5. To roll back, export a W6 backup, quit and preserve the W6 folder separately. Use the pre-upgrade copy with W2.

**Study**　Enter resumes a group or follows the recommendation. Press R to review, L for new words, Ctrl+F to search and Esc to pause. Each book tracks its own daily goal, initially 20 new words. Mistake practice leaves the formal schedule unchanged.

**Data**　Windows reads local JSON v1/v2 and exports v2. Automatic backups cover up to seven local dates. JSON excludes the paused position and device settings. Mac V3 backups are incompatible. There is no cross-device sync. CSV transfers vocabulary.

**macOS**　[Download Kotoba 0.3.0 Build 5](https://github.com/icytail176/Kotoba/releases/tag/v0.3.0) separately.
