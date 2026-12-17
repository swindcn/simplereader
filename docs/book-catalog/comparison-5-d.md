# D 版样书、完整封面与 AI 封面试用

日期：2026-12-09。范围：5 本样书；保留原 A/B/C 与 120 本候选文件。

[5 本 D 版 EPUB](../../output/book-catalog-v1.2.0/comparison-5-d/LucidRead-5-books-D-refined.zip) · [5 本书城完整封面包](../../output/book-catalog-v1.2.0/comparison-5-d/LucidRead-5-catalog-covers.zip)

| 书籍 | D 版 | 完整封面 | 书城缩略图 |
| --- | --- | --- | --- |
| Pride and Prejudice | [EPUB](../../output/book-catalog-v1.2.0/comparison-5-d/pride-and-prejudice/pride-and-prejudice-D-refined.epub) | [2100×3150](../../output/book-catalog-v1.2.0/comparison-5-d/catalog-covers/pride-and-prejudice/cover-master.jpg) | ![封面](../../output/book-catalog-v1.2.0/comparison-5-d/catalog-covers/pride-and-prejudice/cover-thumb.jpg) |
| The Adventures of Sherlock Holmes | [EPUB](../../output/book-catalog-v1.2.0/comparison-5-d/sherlock-holmes/sherlock-holmes-D-refined.epub) | [2100×3150](../../output/book-catalog-v1.2.0/comparison-5-d/catalog-covers/sherlock-holmes/cover-master.jpg) | ![封面](../../output/book-catalog-v1.2.0/comparison-5-d/catalog-covers/sherlock-holmes/cover-thumb.jpg) |
| Alice’s Adventures in Wonderland | [EPUB](../../output/book-catalog-v1.2.0/comparison-5-d/alice-in-wonderland/alice-in-wonderland-D-refined.epub) | [2100×3150](../../output/book-catalog-v1.2.0/comparison-5-d/catalog-covers/alice-in-wonderland/cover-master.jpg) | ![封面](../../output/book-catalog-v1.2.0/comparison-5-d/catalog-covers/alice-in-wonderland/cover-thumb.jpg) |
| Meditations | [EPUB](../../output/book-catalog-v1.2.0/comparison-5-d/meditations/meditations-D-refined.epub) | [2100×3150](../../output/book-catalog-v1.2.0/comparison-5-d/catalog-covers/meditations/cover-master.jpg) | ![封面](../../output/book-catalog-v1.2.0/comparison-5-d/catalog-covers/meditations/cover-thumb.jpg) |
| Middlemarch | [EPUB](../../output/book-catalog-v1.2.0/comparison-5-d/middlemarch/middlemarch-D-refined.epub) | [2100×3150](../../output/book-catalog-v1.2.0/comparison-5-d/catalog-covers/middlemarch/cover-master.jpg) | ![封面](../../output/book-catalog-v1.2.0/comparison-5-d/catalog-covers/middlemarch/cover-thumb.jpg) |

## 本轮改动

- 保留 C 版的前置页合并、卷名并入后章与目录重定向。
- 前置诗歌/题记取消 80% 限宽、接近整屏的最小高度及垂直居中；保留原文、换行和诗节，收紧诗节间距及交替行缩进。普通序言段距也按紧凑规则处理。
- 从顺序阅读的书末合并信息页中移除两段志愿者/项目宣传；保留转录与扫描来源、美国公版范围、CC0、完整许可链接。归档内的原始来源资源仍可追溯。
- 将原始完整封面 SVG 渲染为 JPEG，保留书名、作者和设计，设为唯一 cover-image 并加兼容元数据；不增加整页封面或改变章节顺序。
- 导出 2100×3150 master、700×1050 web、280×420 thumbnail；EPUB 内嵌图片与 master 字节一致，可作为书城封面复用。

## Alice 的 AI 新封面 E 版

[下载 E 版 EPUB](../../output/book-catalog-v1.2.0/comparison-5-d/ai-cover-preview/alice-in-wonderland-E-ai-cover.epub) · [查看生成原图](../../output/book-catalog-v1.2.0/comparison-5-d/ai-cover-preview/alice-new-cover.png) · [提取封面 JPEG](../../output/book-catalog-v1.2.0/comparison-5-d/ai-cover-preview/cover-master.jpg) · [提示词与生成记录](../../output/book-catalog-v1.2.0/comparison-5-d/ai-cover-preview/generation.json)

新封面由内置 image_gen.imagegen 生成，采用白兔、怀表、植物与深蓝底的文学书封方案。已目视核对标题和作者拼写。E 版排版与 D 相同，使用独立标识；其 JPEG 封面也有 web/thumbnail 导出。D 版继续采用原设计完整封面，方便比较。

## 验证

5 本 D 与 1 本 E 均通过结构和 EPUBCheck 5.4.0，零错误、零警告；独立核对封面声明、导出图片尺寸、嵌入/导出字节一致性、原 C 不变、诗歌/正文及 reading order 保留。工具回归 21 项通过。详细结果在本地 verification.json。

未进行简声真机视觉、VoiceOver、书架封面与锁屏封面验收。已导入旧书不自动刷新；请导入 Refined D 或 AI Cover E 作为新书比较。原生上下滚动仍不读取书内 CSS。

## 工具与资源

本地目录：output/book-catalog-v1.2.0/comparison-5-d。作者工具：make_refined_samples.py、make_ai_cover_sample.py、verify_refined_samples.py；样式 refined-frontmatter.css；封面渲染依赖版本见 requirements-cover-renderer.txt（Python 3.12 arm64 / Cairo）。
原设计封面为 SVG 原样栅格化，未调用生成模型重绘；新封面使用内置 imagegen，没有使用 API/CLI fallback。
