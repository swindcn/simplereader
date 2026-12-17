# F 版：五种 AI 封面与精简附页

2026-12-09，按用户确认处理 5 本对照样书；尚未批量替换 120 本或发布生产。

输出目录：`output/book-catalog-v1.2.0/comparison-5-f/`。

- [五本 EPUB 压缩包](../../output/book-catalog-v1.2.0/comparison-5-f/LucidRead-5-books-F-ai.zip)
- [书城封面资源包](../../output/book-catalog-v1.2.0/comparison-5-f/LucidRead-5-AI-covers.zip)
- [封面总览](../../output/book-catalog-v1.2.0/comparison-5-f/cover-gallery.jpg)
- [逐书检查与校验和](../../output/book-catalog-v1.2.0/comparison-5-f/manifest.json)

| 书籍 | 风格 | EPUB |
| --- | --- | --- |
| Pride and Prejudice | 浪漫植物水彩 | [F 版](../../output/book-catalog-v1.2.0/comparison-5-f/pride-and-prejudice/pride-and-prejudice-F-ai.epub) |
| The Adventures of Sherlock Holmes | 电影黑色悬疑 | [F 版](../../output/book-catalog-v1.2.0/comparison-5-f/sherlock-holmes/sherlock-holmes-F-ai.epub) |
| Alice’s Adventures in Wonderland | 童话雕版，沿用 E 版新设计 | [F 版](../../output/book-catalog-v1.2.0/comparison-5-f/alice-in-wonderland/alice-in-wonderland-F-ai.epub) |
| Meditations | 极简几何 | [F 版](../../output/book-catalog-v1.2.0/comparison-5-f/meditations/meditations-F-ai.epub) |
| Middlemarch | 剪纸拼贴 | [F 版](../../output/book-catalog-v1.2.0/comparison-5-f/middlemarch/middlemarch-F-ai.epub) |

## 封面交付

各书 `catalog-covers/<slug>/` 包含 AI 原图 PNG、JPEG master（1024×1536）、web（700×1050）、thumb（280×420）。EPUB 中唯一 cover-image 与 master 逐字节相同，并保留 EPUB2 封面元数据；没有新增独立封面阅读页。原 SVG 封面作为未使用历史资产保留，不再标记为封面。

内置 imagegen 生成素材，精确提示词与来源路径记录于 `cover-generation.json`。Pride 的整图含字生成与加字编辑被工具返回输出审核错误；水彩原画生成成功，书名作者用可编辑 SVG 单独排版，组合为最终封面。该 SVG 和水彩原画随封面包提供。其余新图直接使用工具输出。封面文字已人工目视核对；AI 封面不冒充原出版社设计。

## 附页处理

- 删除 Alice 的 List of Illustrations 索引页及目录/landmark 入口；保留正文插图、图注、frontispiece 及其有效引用。
- 五本删除独立 Colophon 与 Uncopyright 页面，原出版信息改为一份简短的 Source & License，放在书末；保留作者、译者/插画者、转录/扫描来源、原版来源链接、美国公版范围和 CC0 链接。
- 清理对应 manifest、spine、目录入口；残余许可链接改到简短声明。目录中被删节点若包含正文子章节，提升子章节，防止误删章节导航。
- 沿用 D 版正文及紧凑前置排版；诗歌、序言、正文、后记、注释及全部其他图像资源保持。F 使用独立标识和 `[LucidRead AI F]` 书架标题，旧书不覆盖。

## 验证与使用

23 项作者工具测试通过。5 本通过结构检查和 EPUBCheck 5.4.0，零错误、零警告。独立复核正文/诗歌/注释、原插图字节、阅读顺序、目录顺序、所有 XHTML 本地链接和锚点、来源文件校验和、封面与导出一致性，以及两个 ZIP 完整性。

在简声中导入 F 版作为新书体验。尚未执行真机阅读、封面显示或 VoiceOver 验收；一份来源说明在极大字号下仍可能占多屏，不承诺固定一屏。未改 App 代码、试用订阅、系统语音或生产服务。

后续书城封面按内容类别与作品气质选择风格，避免整批同一种模板；统一封面比例、文字可读性、缩略图规格和质量门槛即可。
