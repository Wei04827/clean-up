# Clean UP

A local-only disk cleaner for macOS, written in SwiftUI. No network, no telemetry, no Xcode project: one script builds it. Covers caches for creative apps (Adobe, DaVinci, Final Cut, CapCut, Lightroom), dev caches, duplicate files, similar photos, app removal with leftovers, a space map, and a menu bar free-space indicator. Everything goes to the Trash by default.

![Clean UP dashboard](screenshots/dashboard.jpg)

（以下為中文說明）

只在本機運作的 macOS 硬碟清理工具。不連網、不收集資料，不用 Xcode 專案檔，一行指令就能編譯。

- 原始碼：`Sources/`
- 編譯腳本：`build.sh`
- 圖標：repo 不附，想要的話把自己的 `AppIcon.icns` 放在專案資料夾
- 安裝位置：`/Applications/Clean UP.app`
- 最低系統：macOS 13，macOS 26 會使用 Liquid Glass

## 原始碼結構

| 檔案 | 內容 |
|---|---|
| `Models.swift` | 資料結構、分類定義、排序 |
| `Utils.swift` | 共用工具、資料夾、JSON 存取、系統指令 |
| `Scanners.swift` | 所有掃描邏輯 |
| `Store.swift` | 狀態、清理、鍵盤、執行中 App 檢查 |
| `MapView.swift` | 空間地圖 |
| `SettingsView.swift` | 清理紀錄、設定 |
| `Sheets.swift` | 移除 App 確認視窗、趨勢圖 |
| `MenuBar.swift` | 選單列 |
| `Preview.swift` | 快速查看預覽、縮圖 |
| `MainView.swift` | 主視窗 |
| `CleanUPApp.swift` | 進入點 |

## 編譯與安裝

```sh
sh build.sh
```

腳本會：

1. 專案裡有 `AppIcon.icns` 就用它，沒有就用系統預設圖標
2. 刪掉拆檔前留下的 `App.swift`
3. 用 `swiftc -Osize` 編譯 `Sources/` 全部檔案、`strip` 去除符號
4. 版本號用編譯日期，例如 `2026.11.17`，組建號到分鐘
5. 有「CleanUP Local」憑證就用它簽署，沒有就臨時簽署
6. 關掉執行中的舊版，安裝到「應用程式」並開啟

第一次開啟要到「系統設定 > 隱私權與安全性 > 完全取用磁碟」加入 Clean UP。

### 讓權限在重新編譯後保留

臨時簽署的 App 每次重新編譯，系統都當成新的 App，完全取用磁碟要重給一次。做一張自己的簽署憑證就能避免，只要做一次：

1. 打開「鑰匙圈存取」
2. 選單列「鑰匙圈存取 > 憑證輔助程式 > 製作憑證」
3. 名稱填 `CleanUP Local`，身分類型選「自簽根憑證」，憑證類型選「程式碼簽署」
4. 按「製作」
5. 重新執行 `build.sh`，最後一次到完全取用磁碟把 Clean UP 移除再加回來

之後重新編譯就不用再給權限。

## 清理分類

| 區塊 | 分類 | 內容 | 預設勾選 |
|---|---|---|---|
| 清理 | 應用程式快取 | `~/Library/Caches`，排除 Apple 系統快取 | 是 |
| 清理 | 瀏覽器快取 | Chrome、Firefox、Edge、Brave、Arc 等 | 是 |
| 清理 | 通訊與雲端快取 | Discord、Teams、LINE、Notion、Pixelmator 等沙盒 App 的快取，Dropbox、Google Drive 本機快取 | 快取是，Google Drive 否 |
| 清理 | 記錄檔 | `~/Library/Logs` | 是 |
| 清理 | 郵件附件 | 郵件 App 開附件時存的本機副本 | 是 |
| 清理 | 垃圾桶 | 永久刪除，含插著的外接硬碟垃圾桶（`/Volumes/*/.Trashes/<使用者編號>`），連同 exFAT 的 `._` 影子檔與孤兒影子檔 | 否 |
| 清理 | 下載舊檔 | 下載資料夾 90 天沒動的項目 | 否 |
| 創作軟體 | 影音創作快取 | Adobe 媒體快取、DaVinci CacheClip、CapCut 與剪映快取、Final Cut 算圖檔、Lightroom 預覽 | 快取是，代理檔、轉碼檔、智慧型預覽否 |
| 創作軟體 | 音樂製作資源 | Logic、GarageBand、Native Instruments 音色庫與取樣 | 否 |
| 媒體與大檔案 | 影片 | 100 MB 以上 | 否 |
| 媒體與大檔案 | 照片與圖片 | 10 MB 以上 | 否 |
| 媒體與大檔案 | 截圖與螢幕錄影 | 依檔名判斷 | 否 |
| 媒體與大檔案 | 安裝檔與壓縮檔 | 5 MB 以上的 dmg、pkg、iso、ipa、zip、rar、7z | 否 |
| 媒體與大檔案 | 虛擬機 | Parallels、UTM、VMware、VirtualBox | 否 |
| 媒體與大檔案 | 其他大檔案 | 300 MB 以上，含照片圖庫等整包 | 否 |
| 深度清理 | 重複檔案 | 1 MB 以上內容相同的檔案，按了才掃 | 否 |
| 深度清理 | 相似照片 | 連拍、重複匯入，按了才掃 | 否 |
| 深度清理 | 空間地圖 | 逐層點進資料夾看佔用 | 不適用 |
| 軟體 | 已安裝軟體 | 全部 App，大小為本體加資料 | 否 |
| 軟體 | 閒置軟體 | 180 天沒開或沒有使用紀錄 | 否 |
| 軟體 | 殘留檔案 | Library 裡找不到對應 App 的資料 | 否 |
| 開發 | Xcode 垃圾 | DerivedData、裝置支援檔、模擬器 | 快取是，封存檔與模擬器裝置否 |
| 開發 | Homebrew 快取 | 下載的安裝檔 | 是 |
| 開發 | Node 快取 | npm、Yarn、Bun、pnpm | pnpm 否，其餘是 |
| 開發 | Python 快取 | pip、uv、Poetry、conda 套件快取 | conda 否，其餘是 |
| 開發 | 其他開發快取 | Gradle、Android、Cargo、Maven，`~/.cache` 裡其他資料夾逐個列出 | Maven 與 `~/.cache` 否，其餘是 |
| 開發 | 容器與 AI 模型 | Docker 虛擬磁碟、OrbStack、Ollama、HuggingFace、LM Studio | 否 |
| 系統與裝置 | iPhone 備份與韌體 | iOS 裝置備份、韌體更新檔 | 韌體是，備份否 |
| 系統與裝置 | 背景啟動項 | LaunchAgents、LaunchDaemons，檢查簽章 | 否 |
| 系統與裝置 | 登入項目 | 登入時開啟的 App，只能看 | 不適用 |
| 系統與裝置 | 本機快照 | Time Machine 本機快照，頂部顯示系統可回收空間估算 | 否 |

每個分類分成兩區：

- **可放心刪**（綠色）：刪了軟體會自己重建
- **需自己檢查**（橘色）：刪了可能要重新下載，或是個人檔案

### 找檔方式

- Final Cut 圖庫（`.fcpbundle`）和 Lightroom 編目檔（`.lrcat`）用 Spotlight 找，有建索引的外接硬碟也找得到，同時補掃預設資料夾
- Adobe 媒體快取與 DaVinci CacheClip 改過位置的話，用 Spotlight 依資料夾名稱找
- 殘留檔案比對時，用 Spotlight 找出所有位置的 App，裝在「應用程式」以外的 App 不會被當成已移除

### 不會被讀取的檔案

- iCloud 只留佔位、內容不在本機的檔案：配置大小為 0，掃描、雜湊、縮圖、預覽都跳過，不會觸發下載
- 下載舊檔用最後開啟、最後修改、加入資料夾三個時間裡最新的一個算 90 天

### 重複檔案的額外處理

- **硬連結**：同一個實體檔案的多個路徑，只留一筆
- **APFS 複製檔**：跟原檔共用磁碟區塊，大小改成刪掉後真正能釋放的量，整組省不到 1 MB 就不列
- **開發專案資料夾**：預設跳過 `.git`、`node_modules`、`Pods`、`venv`、`.venv`、`DerivedData`、`build`、`dist`、`target`、`vendor`、`Carthage`、`__pycache__`，頁面上可以關掉

### 深度清理的勾選

- 預設都不勾
- 重複檔案：「每組留最舊一份」
- 相似照片：「每組留最清晰一張」，保留畫素最多的，畫素一樣比檔案大小
- 整組都勾了的話，那組標題會出現警告，確認視窗也會提醒

### 深度清理的比對方式

| 分類 | 第一關 | 第二關 |
|---|---|---|
| 重複檔案 | 大小相同，排除硬連結，再抽樣頭、中、尾各 1 MB 算 SHA-256 | 通過的候選讀完整個檔案算 SHA-256，不限大小 |
| 相似照片 | 9×8 灰階縮圖差異雜湊，差 12 位元以內列為候選 | 系統內建 Vision 影像特徵距離確認，寬嚴可調 |

## App 管理

| 功能 | 操作 | 結果 |
|---|---|---|
| 完整移除 | 已安裝軟體或閒置軟體按「移除」 | App 本體加 Library 相關檔案一起進垃圾桶 |
| 拖曳移除 | 從 Finder 把 App 拖進視窗 | 跳出完整移除清單 |
| 重置 | 對 App 按右鍵選「重置…」 | 只刪資料，保留本體 |
| 只刪本體 | 勾選後按「清理已選」 | 資料留著 |

相關檔案用 Bundle ID 與 App 名稱比對這些位置：Application Support、Caches、Logs、Preferences、Saved Application State、HTTPStorages、WebKit、Containers、Application Scripts、Cookies、Group Containers、LaunchAgents。

另外用簽章的開發者團隊 ID 找 Group Containers 裡的共用資料夾。這類資料同一家廠商的其他 App 可能也在用，列在清單裡但預設不勾。

## 清理前的檢查

按「清理已選」時會檢查勾選的項目跟哪些執行中的 App 有關，比對 Bundle ID、廠商名稱、App 名稱。有的話確認視窗會列出 App 名稱，多一個「略過執行中 App 的項目」按鈕。

每週自動清理一律略過執行中 App 的項目。

## 刪除方式

| 項目類型 | 「清理」 | 「直接永久刪除」 |
|---|---|---|
| 一般檔案 | 移到垃圾桶，可救回 | 立刻刪除，救不回來 |
| 垃圾桶內的項目 | 永久刪除 | 永久刪除 |
| 本機快照 | 永久刪除，要管理員密碼 | 永久刪除，要管理員密碼 |

「直接永久刪除」只作用在這次勾選的項目，垃圾桶裡原有的東西不受影響。

每次清理記在「清理紀錄」，含時間、項數、釋放空間、手動或自動。

## 介面

- **儀表板**：使用率圓環、可用空間、四張數字卡、可用空間趨勢圖、佔用最多的分類
- **預覽欄**：點任何一列在右邊開快速查看，影片可播、圖片與文件可看
- **縮圖**：媒體類分類顯示實際縮圖
- **排序**：依大小、日期、名稱，可切換升降冪
- **搜尋**：每個分類上方篩選名稱或路徑
- **外觀**：自動、淺色、深色，玻璃材質面板

## 鍵盤

| 按鍵 | 動作 |
|---|---|
| ↑ ↓ | 換列 |
| 空白鍵 | 開關預覽 |
| Return | 勾選或取消 |
| ⌘ Return | 在 Finder 顯示 |
| ⌘ I | 不再列出 |
| ⌘ R | 重新掃描 |

空間地圖另外有：

| 按鍵 | 動作 |
|---|---|
| → 或 Return | 進入資料夾 |
| ← | 回上一層 |
| ⌘ ⌫ | 移到垃圾桶 |

## 選單列

- 顯示圖案與剩餘空間
- 圖案可選 18 個內建符號，或自訂圖片
- 自訂圖片可切換單色或原色
- 可用空間低於門檻時跳通知，圖案變成警告符號，門檻預設 20 GB

## 設定

| 項目 | 說明 |
|---|---|
| 在選單列顯示 | 開關選單列圖案 |
| 顯示剩餘空間數字 | 選單列圖案旁的數字 |
| 空間不足提醒 | 0 到 500 GB，每 5 GB 一格 |
| 登入時啟動 | 需安裝在「應用程式」資料夾 |
| 每週自動清理 | 只清「可放心刪」且會進垃圾桶的項目，略過執行中 App，App 要開著才會執行 |
| 忽略清單 | 右鍵「不再列出」或 ⌘ I 加入，在這裡移除 |
| 相似照片寬嚴 | 在相似照片頁右上角的滑桿調整 |

## 已知限制

- 背景啟動項只檢查簽章，不是防毒掃描
- 登入項目讀不到「允許在背景執行」那區
- 相似照片的 Vision 距離門檻沒有用你的照片調過，結果太多或太少要自己拉滑桿
- 相似照片最多分析 15,000 張，超過時取檔案最大的
- 殘留檔案與 App 相關檔案用名稱比對，可能漏抓或多抓
- 執行中 App 的比對用名稱判斷，可能多報或漏報
- DaVinci、Adobe、CapCut 的快取用預設路徑，改過快取位置會掃不到
- Spotlight 沒有索引的磁碟找不到 Final Cut 圖庫與 Lightroom 編目檔
- 本機快照無法單獨計算大小，頂部的可回收空間是系統整體的估算
- APFS 複製檔的可釋放空間是系統回報的數字，讀不到時照檔案大小算
- 掃描在較低的優先順序執行，前景有工作時會比較慢
- 關掉視窗不會結束 App，要從選單列選「結束 Clean UP」

## 資料存放

| 內容 | 位置 |
|---|---|
| 設定、忽略清單 | `~/Library/Preferences/local.cleanup.app.plist` |
| 清理紀錄，最多 500 筆 | `~/Library/Application Support/CleanUP/history.json` |
| 可用空間趨勢，最多 365 天 | `~/Library/Application Support/CleanUP/trend.json` |
| 自訂選單列圖片 | `~/Library/Application Support/CleanUP/` |

舊版存在偏好設定裡的紀錄與趨勢，第一次開啟時會自動搬到 JSON 檔。


## License

MIT
