# 伪装壳图标（自前代项目迁入，可直接复用）

10 个 activity-alias，图标 + 名称对照（来源：前代 App AndroidManifest.xml）：

| alias | label | 图标文件 |
|---|---|---|
| AliasCalc | 计算器 | ic_disguise_calc.xml |
| AliasNotes | 备忘录 | ic_disguise_notes.xml |
| AliasCalendar | 日历 | ic_disguise_calendar.xml |
| AliasBrowser | 浏览器 | ic_disguise_browser.xml |
| AliasWeather | 天气 | ic_disguise_weather.xml |
| AliasCamera | 相机 | ic_disguise_camera.xml |
| AliasMusic | 音乐 | ic_disguise_music.xml |
| AliasClock | 时钟 | ic_disguise_clock.xml |
| AliasFiles | 文件管理 | ic_disguise_files.xml |
| AliasMail | 邮件 | ic_disguise_mail.xml |

- `ic_app.xml`：本体图标（启动器默认入口）。
- 均为矢量 drawable，迁入新工程时放 `app/src/main/res/drawable/`。
- `_manifest_aliases_raw.txt`：从前代 Manifest 提取的原始 name/label 行，留档对照。

> 说明：上表为**通用形象名**（计算器、备忘录等），不指向任何真实第三方应用；
> App 内置的其余伪装形象同样为本项目原创，图标与名称均不含真实应用信息
> （见 [THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md) 第 5 节）。
