# C 版：精简独立页面的 5 本样书

[下载全部 C 版](../../output/book-catalog-v1.2.0/comparison-5-c/LucidRead-5-books-C-streamlined.zip) · [详细说明](../../output/book-catalog-v1.2.0/comparison-5-c/README.md)

| 书籍 | 文件 | 阅读资源净减少 |
| --- | --- | ---: |
| Pride and Prejudice | [C 版](../../output/book-catalog-v1.2.0/comparison-5-c/pride-and-prejudice/pride-and-prejudice-C-streamlined.epub) | 1 |
| The Adventures of Sherlock Holmes | [C 版](../../output/book-catalog-v1.2.0/comparison-5-c/sherlock-holmes/sherlock-holmes-C-streamlined.epub) | 1 |
| Alice’s Adventures in Wonderland | [C 版](../../output/book-catalog-v1.2.0/comparison-5-c/alice-in-wonderland/alice-in-wonderland-C-streamlined.epub) | 2 |
| Meditations | [C 版](../../output/book-catalog-v1.2.0/comparison-5-c/meditations/meditations-C-streamlined.epub) | 1 |
| Middlemarch | [C 版](../../output/book-catalog-v1.2.0/comparison-5-c/middlemarch/middlemarch-C-streamlined.epub) | 10 |

扉页、半扉页与出版说明合并到书末 Publication Information，并从目录进入；纯卷名页并入后续章节开头，其目录项指向保留的卷名锚点。原始文件及 A/B 版均保留，C 使用独立书籍标识。

截图对应的 Alice 半扉页不再是开篇独立阅读页；开篇诗歌、卷首插图、序言/献词、注释与版权来源信息保留。

5 本 C 文件通过结构/EPUBCheck 校验（零错误、零警告）；目录目标均在 reading order 中，锚点存在。共净减少 15 个独立阅读资源，不等于在每台设备上固定减少 15 屏。尚未进行简声真机视觉/VoiceOver 验收。

验证报告：本地 `output/book-catalog-v1.2.0/comparison-5-c/verification.json`。生成脚本：`tools/book-catalog/make_streamlined_samples.py`，工具回归共 17 项通过。
