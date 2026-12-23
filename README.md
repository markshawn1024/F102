# F102 · Mac 人物纪录片制作工具

F102 是一款面向人物纪录片制作的原生 Mac 应用，支持创作、分镜、拍摄安排、素材筛选与剪辑交接。

Apple Silicon，部署目标 macOS 14，实际构建环境 macOS 27.3、Xcode 27.3、Swift 6.4.4。采用本机临时签名，未公证或发布。工程和界面为原生 SwiftUI 与 AppKit。四个版本共用应用标识，使用时只打开一个版本，日常使用 D。

## 从源码运行

在 Xcode 中打开 [F102.xcodeproj](F102.xcodeproj)，选择共享方案 F102，按 ⌘R 运行。也可在仓库根目录执行以下命令，构建、测试并打开应用。

```sh
scripts/check.sh D
open artifacts/D/F102.app
```

仓库包含[开发任务书](F102-Codex-macOS-Full.zh-CN.md)和合成测试素材。应用、构建日志、测试资料库和导出样张保留在本地。

## 第一次试用

1. 打开「素材」，选择「打开素材文件夹」，指向 [测试素材 B](artifacts/Samples/B)。不必建立项目或前期稿件。
2. 选择 Jack 的 C0041.MP4，源起始码显示 01:00:00:00。按 I，播放一小段，暂停后按 O。O 包含当前帧，保存的终点是下一帧边界。用逐帧按钮可精确微调。光标在文本框中时请点击文件行或播放器后再按键。
3. 从「保存选段」选「保存并加入精选」，修改选段名与标签。退出重开，在选段中点「回看」，或在「精选」调整顺序、连续预览并导出 CSV。
4. 需要剪辑工程时选「交给剪辑师」，选择软件和范围，再选原片目录之外的位置。拖出原片只传整个文件，时间线才保留入出点。不要将同名文件按文件名自动重连。
5. 运行测试后，可在本地查看六份 A4 样张 `artifacts/Samples/A`、三段精选清单 `artifacts/Samples/精选.csv` 和两款软件的交接样张 `artifacts/Samples/C`。样张引用本机绝对路径，移动工程后请重新扫描和生成。

## 独立操作

- 创作稿可逐块输入、粘贴、拖入 JPG 或 PNG。选中文字后创建镜头，或选择 AI 辅助。点击图片可放大、打印、导出单张俯视图。图片主动复制至应用目录，新文件名使用 UUID。
- 分镜表和故事板共用镜头。点击画面替换参考图，俯视图用单独菜单关联。删除已排期的镜头时可取消，或将安排转成自由事项。
- 拍摄日可单独开空白通告。计划右侧镜头可重复添加或拖入指定位置。生成通告会创建新草稿，旧稿保留。各稿件右上角单独导出 PDF，系统面板选择路径并确认同名覆盖。
- 扫描只引用文件。按来源、相对路径和卷、文件编号、大小、修改时间复核。目录离线请在「来源」菜单重新选择。身份冲突不会自动继承编辑。移出素材库只隐藏来源，可从来源菜单重新打开。筛选同类取并集，跨类取交集，智能集合保存规则，精选保存手工顺序。
- 拍摄记录允许先粘贴再断句。空字段待确认，人工核对路径、摄影师、日期和冲突后再确认关联。建议和保存原文都不会自动关联。
- 视频逐帧读取呈现样本时间，长片生成索引需要等待。LUT 仅读取标准 0…1 输入域的 3D .cube，尺寸 2 至 128。Sony 输入选项关闭 Core Image 工作空间转换，需自行提供匹配输入的 LUT。仅供视频预览，不约定监看色准。无时间码时标示相对位置。
- 整条评价、时间点、选段各自独立。文件搜索和选段搜索可切换。照片和视频可共同筛选，整条加入精选仅针对有时长的视频。批量标签、场景和记录关联分别提供最近一次撤销。

## 数据与开发

默认目录为 ~/Library/Application Support/F102。drafts.json 保存稿件、引用和当前页面，Images 存参考图，index.sqlite 为素材索引及人工整理记录。建议退出后备份整个目录。请勿同时运行不同阶段对同一库写入。没有对原有数据库做迁移。A 不认识后续的「素材」页面状态，需试用旧版本时建议使用独立目录。

```sh
open -n --env F102_HOME="$(mktemp -d)" "$PWD/artifacts/D/F102.app"
```

使用 Xcode 打开 F102.xcodeproj 并选共享 F102 Scheme。无第三方运行时依赖。完整工程随附测试片，若缺失则开发机用装有 libx264 的 ffmpeg 运行 scripts/fixtures.sh 生成。测试库使用临时目录，PDF、CSV 和 XML 样张写入本工程的 artifacts/Samples。执行如下命令复验。

```sh
scripts/fixtures.sh
xcodebuild -project F102.xcodeproj -scheme F102 -configuration Debug -destination 'platform=macOS,arch=arm64' -derivedDataPath "$PWD/.build" clean build test
scripts/validate.sh
```

阶段脚本为 scripts/check.sh A、B、C、D，分别在各阶段源码完成时执行。脚本中的字母只决定归档目录，重建历史版本请先解压对应的 source.zip 到新目录。用 scripts/check.sh dev 复测当前代码可避免更新归档。每个阶段保存日志、源码和 F102.app，归档应用移出了测试插件并重新签名。命令行如出现 AppIntents 元数据跳过提示，工程未使用 AppIntents。

## 交接复核

每次输出新目录，内含 XML、素材.csv、选段.csv、标记.csv 及说明。源时间保留有理数。精选时间线仅传递同帧率、帧边界明确、无偏移的常规视频及单轨单声道或双声道音频。可变帧率可在应用内按样本标记，时间线交接拒绝不规则采样、帧尾不完整、多音轨、混合帧率等情况。请按帧率拆单，或显式排除并查看报告。FCP 时间线默认 1080p，源文件仍为原分辨率。两端均不烘焙 LUT。

- Final Cut Pro 13.0.1 已用指定隔离库导入 25 fps 和 30000/1001 fps 的精选时间线。初次导入出现项目格式和 DF 属性警告，修复后使用独立 1080p 序列预设。复核脚本 [check-import.py](scripts/check-import.py) 依赖本地隔离测试资料库。测试副本添加了 [Apple 的导入选项](https://developer.apple.com/documentation/professional-video-applications/import-options) 指向独立资料库。新建空资源库，选择文件、导入、XML，再选 F102.fcpxml。确认素材路径、范围关键词、时间点标记和原片可延展性。不要把测试 XML 导入工作库。
- Resolve 采用 [Final Cut Pro 7 XML](https://developer.apple.com/library/archive/documentation/AppleApplications/Reference/FinalCutPro_XML/Basics/Basics.html)，依据 [Resolve 20 手册的 XML 套底说明](https://documents.blackmagicdesign.com/UserManuals/DaVinci_Resolve_20_Reference_Manual.pdf#page=155)。本机未检测到 Resolve，未做应用内导入。请在新建的空项目中设定 25 fps，导入时间线 F102.xml，选择从原路径导入素材。遇同名片先按完整路径逐一核对。媒体池可按素材.csv 手工匹配字段，范围、标记和标签以 CSV 为准，不能保证直接映射。项目级 XML 不含剪辑序列。
- 25 fps 样张应为 Jack 第 25–124 帧、Mark 第 100–149 帧、Mark 第 50–124 帧，帧号从零起。检查切点 100、150 和总长 225 帧（9 秒）。Jack 源首帧从 1 小时起。29.97 样张独立导入另一空项目，应为 60 帧（2.002 秒）。测试轨道是双声道 AAC 静音，不能据此确认可听声音、口型同步或实片色彩。

## 可选 AI

无需密钥可完成全部手动流程。选择一段创作稿文字、填写镜头描述或打开拍摄记录后，从对应的 AI 按钮进入「服务设置」。填写含 /v1 的 HTTPS 服务地址、账户可用的文本模型和图片模型名称，以及密钥。默认服务地址为 https://api.openai.com/v1，未内置密钥、模型名称或价格。模型名请按服务商当前支持范围填写。

- 文本使用 [Responses](https://developers.openai.com/api/docs/guides/text) 和 [JSON 对象模式](https://developers.openai.com/api/docs/guides/structured-outputs)，图片使用 [Images Generations](https://developers.openai.com/api/reference/resources/images/methods/generate)，要求模型支持 low / high 及 Base64 PNG 返回。按地址在 macOS 钥匙串保存或移除密钥。地址与模型名保存在本机偏好设置中。
- 确认发送前核对每一行并去除私人资料。只发送展示的任务文本与指令，不读取微信、不上传图片、原片或整个库。匹配只选本地候选的 ID 和必要描述，建议需再确认。原稿和旧图保留。记录分行请求，失败项可单独重试。超时或取消无法保证服务端未计费。
- 验收采用内存模拟响应，没有使用真实密钥或进行付费调用。网络服务、钥匙串跨重签名访问、真实 Sony 4K 10-bit 4:2:2、ARW、S-Log3 监看、真实移动盘性能、实体打印和 Resolve 导入仍待验证。
