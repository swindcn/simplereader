# 5 本 A/B 排版对照样书

日期：2026-12-09。状态：文件样书已准备，尚未进行简声真机视觉/VoiceOver 验收。

[下载全部 10 个 EPUB 的压缩包](../../output/book-catalog-v1.2.0/comparison-5/LucidRead-5-books-A-B.zip) · [详细对比说明](../../output/book-catalog-v1.2.0/comparison-5/README.md)

| 书籍 | A 当前版 | B 紧凑版 | 用途 |
| --- | --- | --- | --- |
| Pride and Prejudice | [A](../../output/book-catalog-v1.2.0/comparison-5/pride-and-prejudice/pride-and-prejudice-A-current.epub) | [B](../../output/book-catalog-v1.2.0/comparison-5/pride-and-prejudice/pride-and-prejudice-B-compact.epub) | 普通英文小说 |
| The Adventures of Sherlock Holmes | [A](../../output/book-catalog-v1.2.0/comparison-5/sherlock-holmes/sherlock-holmes-A-current.epub) | [B](../../output/book-catalog-v1.2.0/comparison-5/sherlock-holmes/sherlock-holmes-B-compact.epub) | 短篇合集 |
| Alice’s Adventures in Wonderland | [A](../../output/book-catalog-v1.2.0/comparison-5/alice-in-wonderland/alice-in-wonderland-A-current.epub) | [B](../../output/book-catalog-v1.2.0/comparison-5/alice-in-wonderland/alice-in-wonderland-B-compact.epub) | 插图、诗歌 |
| Meditations | [A](../../output/book-catalog-v1.2.0/comparison-5/meditations/meditations-A-current.epub) | [B](../../output/book-catalog-v1.2.0/comparison-5/meditations/meditations-B-compact.epub) | 注释及返回链接 |
| Middlemarch | [A](../../output/book-catalog-v1.2.0/comparison-5/middlemarch/middlemarch-A-current.epub) | [B](../../output/book-catalog-v1.2.0/comparison-5/middlemarch/middlemarch-B-compact.epub) | 长篇、分卷页 |

## 改动

B 版新增独立样式文件：普通正文段前后各 0.18em、首行缩进 1.2em，开篇首段不缩进；普通英文两端对齐并允许自动断词；压缩章节标题留白；图片限宽并取消整页插图的强制前后分页。诗歌、引用及图片说明另设规则，诗节间距保留。字体、字号、行高和主题继续由阅读器决定。

B 的包级标题添加 `[LucidRead Compact B]`，使用独立唯一标识。原有正文元素、ID、章节顺序、注释和图片均保留。A 为原文件逐字节副本；现有 120 本书及其目录未替换。

## 在简声中对比的限制

请使用同一字体/字号/行距/主题，从目录进入同一章。优先观察第一章正文、章节标题和插图前后，单独分卷页仍然保留，不把所有留白都删除。

分页模式的 `publisherStyles=false` 可能覆盖部分书内规则；上下滚动的原生段落视图不读取书内 CSS。样书本身无法改变原生滚动每侧 48 点边距和段距，后续若要改善该模式，需修改 App 并完成构建与回归。本次没有修改 App，也没有将 EPUBCheck 通过等同于真机阅读效果通过。

## 验证与追溯

生成脚本：`tools/book-catalog/make_comparison_samples.py`；样式：`tools/book-catalog/compact-sample.css`。每对样书比较原始元素、属性、正文、链接、spine、图片及原有 CSS；另运行结构检查与 EPUBCheck 5.4.0。结果与 SHA-256 见本地 `comparison-manifest.json` 和逐书校验日志。原始版及候选版都按美国优先选书，许可随包保留。
