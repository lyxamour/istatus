# 磁盘 IO 与容量调研

读者下一步：按本报告选择 v1 磁盘采集口径并实现。

## 结论与推荐

- **代码事实：推荐 Stats 的按卷找到驱动并定时读取方案。** 它基于驱动 registry ID 保存上次样本，按实际单调时钟间隔计算字节每秒；首次采样、计数器回退或无效时间间隔返回零，重复映射到同一驱动的卷复用同一结果。注意同一物理驱动上的多个卷显示的是相同驱动活动，不是各卷独立 IO。来源：[Stats ActivityReader，固定版本](https://github.com/exelban/stats/blob/0e6bdcc4e38ad31bc57564177e95d3cb32b03cb1/Modules/Disk/readers.swift#L195-L320)。
- **代码事实：MenuMeters 的通知只用于设备发现和失效，不是每次 IO 的事件。** `IOServiceAddMatchingNotification` 监听驱动发布和终止；定时器调用 `diskIOActivity`，轮询驱动累计读写字节，跨驱动求和后仅判断是否变化，以显示读写活动，而非计算速率。来源：[MenuMeterDiskIO.m](https://github.com/yujitach/MenuMeters/blob/3b8d75fd4990b3dc2cb400452917f031b3393505/MenuExtras/MenuMeterDisk/MenuMeterDiskIO.m#L50-L190)、[MenuMeterDiskExtra.m](https://github.com/yujitach/MenuMeters/blob/3b8d75fd4990b3dc2cb400452917f031b3393505/MenuExtras/MenuMeterDisk/MenuMeterDiskExtra.m#L294-L300)。
- **代码事实：两种路径最终读取同一 `IOBlockStorageDriver` 的 `Statistics` 字典。** Stats 按挂载卷经 Disk Arbitration 找驱动，MenuMeters 枚举全部匹配驱动；两者展示范围因此不同。两份代码读取字节字段；操作数字段是否存在取决于驱动，不能假定所有设备都提供。来源：上述两份固定版本源码及下列本机实测。
- **建议：** v1 以驱动 ID 去重，保存各驱动的上次样本和单调时间，计算 `max(0, current - previous) / elapsed`；首次、设备替换、计数器回退或缺字段时标记无样本或不可用。系统总速率先对去重后的驱动速率求和。不要把设备插拔时的累计值变化当速率。

## 本机实测

**代码事实：** 一次性 Swift 程序用 `IOServiceGetMatchingServices` 匹配 `kIOBlockStorageDriverClass`，以 `IORegistryEntryCreateCFProperty` 读取 `kIOBlockStorageDriverStatisticsKey`；`xcrun swiftc -O /tmp/istatus-test/probe.swift -o /tmp/istatus-test/probe` 后执行，退出码 0，匹配结果 0。一个驱动返回 `Bytes (Read)=1281993433088`、`Bytes (Write)=825150001152`、`Operations (Read)=46888891`、`Operations (Write)=15735310`；另一个匹配驱动全为零。这些是累计计数，单次采样不证明速率或操作数属于某一卷。测试前向临时文件写入 64 MiB。`diskutil info disk0` 显示 `APPLE SSD AP0512Z`、`Protocol: Apple Fabric`、`Solid State: Yes`；根 APFS 容器物理存储是 `disk0s2`。**未证实：** 本次没有将非零驱动 registry ID 与该物理存储逐层关联，也没有验证设备的 NVMe 类型，因此不能宣称两路线已各自完成本机 NVMe 端到端测试。

**代码事实：** 根目录 `URL.resourceValues` 同时请求 `.volumeTotalCapacityKey`、`.volumeAvailableCapacityKey`、`.volumeAvailableCapacityForImportantUsageKey` 和 `.volumeAvailableCapacityForOpportunisticUsageKey` 成功：total `494384795648`，available `163455164416`，important `165606214628` 字节。important 比 available 多 `2151050212` 字节；该值是单次快照，可能随系统状态变化。输出的 opportunistic 数值被运行环境脱敏，未记录其数值。

**官方契约：** Foundation 将普通可用容量与供重要用途可用的容量作为不同资源键；后者可能包括可回收空间，不能把二者当同一口径。[普通可用容量](https://developer.apple.com/documentation/foundation/urlresourcekey/volumeavailablecapacitykey)、[重要用途可用容量](https://developer.apple.com/documentation/foundation/urlresourcekey/volumeavailablecapacityforimportantusagekey)。容量使用率建议明确显示定义，例如 `(total - available) / total`；如果改用 important，名称必须注明可回收空间口径。容器共享空间和快照使其不等于逐文件大小之和。

## 限制

本次没有独立运行 Stats 的卷到驱动路径、MenuMeters 的插拔通知回调，也未测两次样本的速率、外接盘插拔或权限差异。容量结果只覆盖根路径。`swiftc` 直接调用时因未选择 macOS SDK 报 `no such module 'Foundation'`；使用 `xcrun swiftc` 成功。

