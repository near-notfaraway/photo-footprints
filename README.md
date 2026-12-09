# Photo Footprints

基于现有 iCloud 照片库的 Mac 地图足迹浏览工具，通过地点和时间回看照片。

- 在地图上按城市查看照片。
- 将同一城市的照片按多次到访分开浏览。
- 通过时间轮选择起止日期，联动地图与照片列表。
- 按拍摄时间连接地点，回看一段时间的照片足迹。
- 查看大图后返回原来的地图与时间选择。
- 查看 Live Photo 动态并播放视频。

照片来源为 Mac「照片」App 中同步的 iCloud 照片库。日期筛选与到访分组使用 Mac 当前时区。

## 浏览与查看

已实现授权和拍摄信息读取、城市识别、原生地图、月份时间轮、到访分组和时间足迹。年份来自照片库中的已知拍摄日期；浏览月份不改变筛选，点击日期或“选择整月”才设置范围。

城市和时间共同筛选右侧记录。分别清除城市或时间会保留另一项选择；“日期未知”进入全库未知日期记录。足迹只使用已完成的日期范围，不因选择城市缩短；点击地图标记中的编号按钮或下方足迹节点可查看该次停留，清除节点恢复此前的城市和时间。

城市识别在本机串行查询随应用打包的离线边界，不使用 Apple 地理编码。精确坐标的成功结果缓存到 `~/Library/Application Support/PhotoFootprints/cities-v2.json`，记录数据与归组规则版本；旧 `cities-v1.json` 不读取、不覆盖，供旧应用回退。应用不在前台时暂停；未覆盖或有歧义的记录仍可按时间浏览。边界包读取失败会提示，不阻止照片与时间浏览。MapKit 底图与 iCloud 媒体仍各自使用网络。

城市身份只取国家代码与公开城市实体，不取名称或行政区标签。归组使用最高级的已关联城市行政范围，国内和海外规则一致。主源为 Overture Divisions；仅主源完全未命中时查询固定 Who's On First 补充，多城市共同边界或重叠范围不猜测归属。地图传入原始系统坐标，不另作坐标转换。

列表按显示像素加载缩略图，点击记录查看大图、实况照片或视频。上一条和下一条沿用当前筛选及拍摄排序；关闭后保留城市、时间、足迹节点和地图视野。照片与实况照片使用当前编辑版本，实况照片提供播放、停止和声音按钮，视频使用系统播放器的播放、暂停、声音与拖动控制。

媒体按需从 PhotoKit 加载，iCloud 资源可能需要网络下载。加载失败可重试当前资源，切换或关闭会取消请求并停止播放。只有成功读取照片库确认资源不再可访问时才关闭查看；授权或读取失败会保留当前查看选择。真实媒体、iCloud、地图位置和前台交互仍需本机验证。

## 构建并运行

需要 macOS 14 或更新系统、Swift 6.0 或兼容工具链，以及 Apple Command Line Tools。

在仓库目录执行：

```bash
bash scripts/build-app.sh /tmp/PhotoFootprints.app
open /tmp/PhotoFootprints.app
```

输出路径须尚不存在；已有同名应用时，指定另一个 `.app` 路径。脚本构建 arm64 和 x86_64，合并为 Universal 应用并进行本地 ad-hoc 签名，不执行安装。

构建应用前需生成一次城市资源；普通应用构建复用生成结果，双架构共用一份资源。运行时只依赖系统 SQLite，不需要 Python 或 GIS 库。

已有应用包含已确认的城市资源和 `city_point` 代表点表时，可直接复用，不必在源码目录保存数据库。旧资源仍可识别坐标，但不能用于人工城市选择：

```bash
PHOTO_FOOTPRINTS_CITY_RESOURCES=/absolute/path/to/existing/PhotoFootprints.app/Contents/Resources \
  bash scripts/build-app.sh /tmp/PhotoFootprints.app
```

## 城市资源

源码保存固定来源清单、构建脚本与完整署名，不提交大型边界资源。已有来源时，复用 `Resources/city-sources.json` 中固定的四份 Parquet 和 WOF 主 GeoJSON；WOF 文件位于来源目录的 `wof-primary-system-cert-candidates/`，两份署名快照从源码 `Resources/` 复制到来源目录。离线打包脚本不联网、不接受照片坐标。

缺少本地来源时，以下命令从固定 Overture 官方发布生成四份投影，并下载清单中的固定 WOF commit 文件。该命令需要网络；`--plan` 只列来源，不下载或创建目录。

```bash
python3 scripts/fetch-city-inputs.py --output-dir /absolute/path/to/new-city-inputs
```

随后离线生成资源：

```bash
python3 scripts/build-city-data.py --source-dir /absolute/path/to/city-inputs --output Resources/cities.sqlite --rebuild
cp /absolute/path/to/city-inputs/overture-attribution.html Resources/
cp /absolute/path/to/city-inputs/wof-source-readme.md Resources/
```

`--rebuild` 使用 DuckDB 与 Shapely，从固定原始数据重建，无需原型 SQLite。来源目录有清单中的原型时，额外逐项比较几何、来源和身份；不指定该参数时转换该原型。Parquet 校验按有序逻辑行计算摘要，允许压缩和写入顺序不同；WOF 原文件与署名快照校验字节摘要。两条路径均要求输出路径尚不存在，并使用 Shapely 为有边界的城市生成地图代表点。版本改变后应重新核对生成结果。来源与原型都不包含照片信息。

数据更新随应用更新生效；更新来源前需重新确认许可、覆盖与行政层级。署名与分发义务见 [城市数据许可](Resources/CITY-DATA-LICENSES.md)。`city-sources.json` 记录所有补充 URL、commit、SHA256、当前性与几何来源，SQLite 中保留原始边界署名。

首次打开应用后，点击“访问照片库”，在系统提示中允许访问。应用读取的是系统照片库；请先在 Mac「照片」中启用并同步 iCloud 照片。应用不会修改照片。

在「日期未知」或「地点未知」中打开一项，点「补标」可补记缺失的拍摄日期或城市，也可再编辑或清除。补标保存在 `~/Library/Application Support/PhotoFootprints/manual-tags-v1.json`，仅在本机使用；照片原始信息始终优先。

## 测试

```bash
swift test --disable-xctest -Xswiftc -warnings-as-errors
```

测试使用 Swift Testing、虚构元数据和媒体请求，不读取或修改私人照片。`CITY_DATA_TEST_PATH` 指定公开边界 SQLite，`CITY_DIRECTORY_TEST_PATH` 指定带代表点表的 SQLite。不指定时仅运行小型夹具。原生 MapKit 和媒体控件测试仍须与真实前台交互、播放和声音验证区分。

离线重建测试使用 `CITY_SOURCE_TEST_PATH=/absolute/path/to/city-inputs python3 scripts/test-city-build.py`，验证没有原型 SQLite 时仍可由固定公开输入重建。来源再获取入口须在联网环境独立验证；构建与单测不代表远程下载已成功。
