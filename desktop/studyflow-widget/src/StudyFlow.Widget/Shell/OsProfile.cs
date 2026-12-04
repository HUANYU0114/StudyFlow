using System.Runtime.InteropServices;

namespace StudyFlow.Widget.Shell;

/// <summary>桌面层挂载策略。选择依据是版本号 + SKU，不是本地化的版本名称。</summary>
public enum LayerStrategy
{
    /// <summary>未探测。</summary>
    Unknown = 0,

    /// <summary>路径一：owner = Progman，Z 序压到最底。Win11 (build ≥ 22000) 主力路径。</summary>
    ShellOwner = 1,

    /// <summary>路径二：Win10 桌面视图迁到独立 WorkerW 时，owner 重解析到该 WorkerW。</summary>
    WorkerWOwner = 2,

    /// <summary>路径三：Win11 23H2 Pro Workstation 专用——不设 owner，插在桌面视图之上并持续维护。</summary>
    InsertBeforeDesktopView = 3,

    /// <summary>降级：版本未覆盖时退回普通置底窗口，功能可用但不保证 Win+D 存活。</summary>
    FallbackBottom = 4,
}

/// <summary>运行环境探测结果。</summary>
public sealed record OsProfile(
    int Major,
    int Minor,
    int Build,
    uint ProductType,
    LayerStrategy Strategy,
    string StrategyReason)
{
    /// <summary>
    /// 读真实版本号。不用 <see cref="Environment.OSVersion"/>：它对 Win10 以上会按
    /// 应用清单的 supportedOS 做兼容性谎报（报 6.2/9200）。
    /// </summary>
    public static OsProfile Detect()
    {
        var info = new NativeMethods.OSVERSIONINFOEXW
        {
            dwOSVersionInfoSize = Marshal.SizeOf<NativeMethods.OSVERSIONINFOEXW>(),
            szCSDVersion = string.Empty,
        };

        var hr = NativeMethods.RtlGetVersion(ref info);
        if (hr != 0)
        {
            return new OsProfile(0, 0, 0, 0, LayerStrategy.FallbackBottom,
                $"RtlGetVersion 失败 hr=0x{hr:X8}");
        }

        uint productType = 0;
        try
        {
            NativeMethods.GetProductInfo(
                (uint)info.dwMajorVersion,
                (uint)info.dwMinorVersion,
                info.wServicePackMajor,
                info.wServicePackMinor,
                out productType);
        }
        catch (DllNotFoundException)
        {
            productType = 0;
        }

        var (strategy, reason) = Choose(info.dwBuildNumber, productType);
        return new OsProfile(info.dwMajorVersion, info.dwMinorVersion, info.dwBuildNumber,
            productType, strategy, reason);
    }

    /// <summary>
    /// 策略判定。条件必须与报告一致，且**宁可退回保守路径**：
    /// 判错到 FallbackBottom 只是"Win+D 后不可见"，判错到路径三可能让窗口跑到置顶带里。
    /// 纯函数，供自检逐分支覆盖。
    /// </summary>
    public static (LayerStrategy Strategy, string Reason) Choose(int build, uint productType)
    {
        // 路径三的判定窗口很窄：23H2（22631）且 SKU 是 Pro Workstation / Pro Workstation N。
        // 注意 23H2 Professional（0x30）**不**在此列——本机实测就是这样，走路径一。
        if (build == 22631
            && (productType == NativeMethods.PRODUCT_PRO_WORKSTATION
                || productType == NativeMethods.PRODUCT_PRO_WORKSTATION_N))
        {
            return (LayerStrategy.InsertBeforeDesktopView,
                $"build {build} + SKU 0x{productType:X2}（Pro Workstation）→ 路径三");
        }

        if (build >= 22000)
        {
            return (LayerStrategy.ShellOwner, $"build {build} ≥ 22000 → 路径一（owner=Progman）");
        }

        if (build >= 10240)
        {
            return (LayerStrategy.WorkerWOwner,
                $"build {build} 属 Win10 区间 → 路径二（owner 重解析到 WorkerW）");
        }

        return (LayerStrategy.FallbackBottom, $"build {build} 未覆盖 → 降级为置底窗口");
    }

    public string DisplayName => Build >= 22000 ? $"Windows 11 build {Build}" : $"Windows build {Build}";

    public string SkuName => ProductType switch
    {
        0x30 => "Professional",
        0x31 => "Professional N",
        0xA1 => "Pro Workstation",
        0xA2 => "Pro Workstation N",
        0x65 => "Education",
        0x66 => "Education N",
        0x48 => "Enterprise",
        0x04 => "Enterprise N",
        0x6B => "Enterprise LTSC",
        0x03 => "Home",
        0x62 => "Home N",
        0x63 => "Home Single Language",
        _ => $"0x{ProductType:X2}",
    };

    public override string ToString() =>
        $"{DisplayName} · {SkuName} · 策略={Strategy}（{StrategyReason}）";
}
