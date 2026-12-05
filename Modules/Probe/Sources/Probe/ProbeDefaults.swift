import IstatusCore

extension ProbeTarget {
    /// 新建拨测展示块 / 下拉条目的默认目标：icmp 119.29.29.29 / 30 秒 / 超时 5 秒。
    /// 「拨测默认目标怎么选」的知识收拢于此（原 IstatusCore ProbeTarget.defaultTargets）；
    /// 每次调用返回新实例（各自独立 id，与设置页追加目标的既有做法一致），持久化仍由 IstatusCore 的配置模型负责。
    public static func defaultTarget() -> ProbeTarget {
        ProbeTarget(host: "119.29.29.29")
    }
}
