# 英文书库准备结果

- 本地取得：120 本；获取失败：0。
- 结构检查通过：120；失败：0。
- EPUBCheck 5.4.0：通过 120，失败 0，未运行 0。
- EPUB 总大小：149.5 MiB（不含源码、封面及证据）。
- 目标发行范围：美国优先；未批准其他地区。
- 120 本目标为人工按标题挑选，实际元数据从官方源码取得，并非随机取热门榜前 120 本。

| 分类 | 数量 |
| --- | ---: |
| 经典小说 | 20 |
| 悬疑推理 | 20 |
| 科幻与幻想 | 16 |
| 冒险与旅行 | 15 |
| 儿童与成长 | 20 |
| 哥特与奇谭 | 9 |
| 短篇与中篇 | 10 |
| 回忆录与思想 | 10 |

## 权利与版本证据

每本保留完整 LICENSE、OPF 权利声明、来源仓库、固定 commit、源码与 EPUB SHA-256。核对的是来源明确声明的美国公版与 SE 贡献 CC0，不声称完成独立法律鉴定，也不把美国公版扩展为全球授权。

## 发布前门槛

- 本次文件为保留正文的源码 OCF 打包版；仅对目录 nav 的 aria-labelledby 转为同名 title（保留被引用标题，逐书记录 normalizations），解决 EPUBCheck 的导航文档属性兼容问题。该版本不是 Standard Ebooks 官网兼容性构建成品；EPUBCheck 结果见上方，实际 Readium/VoiceOver 验收仍需完成，必要时使用官方工具链生成兼容版。
- 逐本 App 打开、首中末章、目录定位、恢复进度、系统语音、VoiceOver 尚未验收。
- 内容适宜性、历史偏见/暴力提示、译本和封面权利需完成上架编辑复核；分类并非年龄评级。
- 所有条目 publication_status=draft，download_url=null；尚未部署存储、公开下载或修改 App。
- 书籍下载免费，读听沿用现有 3 天试用/订阅；内容来源不重置试用。

## 本地资源

`output/book-catalog-v1.2.0/books/<id>/`：book.epub、封面、LICENSE.md、content.opf、record.json。
`output/book-catalog-v1.2.0/sources/`：官方源码 ZIP。

## 重新执行

`python3 tools/book-catalog/prepare_catalog.py`；已有源码缓存会复用，不重新获取浮动分支。更新来源需另建版本目录。

## 最终独立复核

独立校验 120 本、360 个源码/EPUB/封面 SHA-256，逐资源与原始源码比较，通过；正文和资源除已记录的目录标签兼容转换外未改写。120 份 EPUBCheck 报告与当前文件 SHA-256 对应。校验结果保存在 `output/book-catalog-v1.2.0/verification.json`；工具回归 9 项通过。
