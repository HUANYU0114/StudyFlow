using System.Text;

namespace StudyFlow.Widget.Shell;

/// <summary>
/// 只读探测桌面窗口结构：Progman / WorkerW / SHELLDLL_DefView 与顶层 Z 序。
///
/// <para>用途是让"挂桌面层"这件事可被外部核对——集成方在别的机器上跑
/// <c>--diag</c>，把输出贴回来就能判断该走哪条路径，不需要看代码。</para>
///
/// <para>本类只做 <c>EnumWindows</c> / <c>GetClassName</c> / <c>GetWindow</c>：
/// **不创建 WorkerW、不发未公开消息、不注入 Explorer**。</para>
/// </summary>
public sealed class DesktopWindowProbe
{
    private const int ZOrderPreview = 12;

    /// <summary>
    /// 报告某个窗口在顶层 Z 序里的位置，以及它上下各若干邻居。
    /// 这是"到底有没有被压在桌面视图下面"唯一可信的判据——
    /// 截图只能证明"现在看不见"，Z 序位置才能说明为什么。
    /// </summary>
    public static string Neighborhood(IntPtr hwnd, int radius = 3)
    {
        var handles = new List<IntPtr>();
        var buffer = new StringBuilder(128);
        NativeMethods.EnumWindows((h, _) =>
        {
            handles.Add(h);
            return true;
        }, IntPtr.Zero);

        var index = handles.IndexOf(hwnd);
        if (index < 0)
        {
            return $"0x{hwnd.ToInt64():X} 不在顶层窗口列表中（共 {handles.Count} 个）";
        }

        var text = new StringBuilder();
        text.Append($"Z 序第 {index}/{handles.Count} 位（0=最上层）");
        for (var i = Math.Max(0, index - radius); i <= Math.Min(handles.Count - 1, index + radius); i++)
        {
            buffer.Clear();
            NativeMethods.GetClassName(handles[i], buffer, buffer.Capacity);
            var mark = i == index ? " ←本窗口" : string.Empty;
            text.Append($"; [{i}] {buffer} 0x{handles[i].ToInt64():X} vis={NativeMethods.IsWindowVisible(handles[i])}{mark}");
        }

        return text.ToString();
    }

    public List<string> Lines { get; } = new();

    public void Run()
    {
        var desktop = NativeMethods.GetDesktopWindow();
        var shell = NativeMethods.GetShellWindow();

        Lines.Add($"桌面窗口 hwnd    = 0x{desktop.ToInt64():X}");
        Lines.Add($"Shell 窗口 hwnd  = 0x{shell.ToInt64():X}（{ClassName(shell)}）");
        Lines.Add($"Progman 含 DefView = {HasDefView(shell)}");

        var workerWs = new List<(IntPtr Handle, bool Visible, bool HasView, string Title)>();
        var buffer = new StringBuilder(256);

        NativeMethods.EnumWindows((hwnd, _) =>
        {
            buffer.Clear();
            if (NativeMethods.GetClassName(hwnd, buffer, buffer.Capacity) <= 0)
            {
                return true;
            }

            if (!buffer.ToString().Equals("WorkerW", StringComparison.Ordinal))
            {
                return true;
            }

            workerWs.Add((hwnd, NativeMethods.IsWindowVisible(hwnd), HasDefView(hwnd), string.Empty));
            return true;
        }, IntPtr.Zero);

        Lines.Add($"WorkerW 数量     = {workerWs.Count}");
        foreach (var worker in workerWs)
        {
            Lines.Add(
                $"  WorkerW 0x{worker.Handle.ToInt64():X} visible={worker.Visible} 含DefView={worker.HasView}");
        }

        Lines.Add("顶层 Z 序（前 " + ZOrderPreview + " 个，自上而下）：");
        var current = NativeMethods.GetTopWindow(desktop);
        var index = 0;

        while (current != IntPtr.Zero && index < ZOrderPreview)
        {
            buffer.Clear();
            NativeMethods.GetClassName(current, buffer, buffer.Capacity);
            NativeMethods.GetWindowThreadProcessId(current, out var pid);

            Lines.Add(
                $"  [{index:00}] 0x{current.ToInt64():X} class={buffer} pid={pid} " +
                $"visible={NativeMethods.IsWindowVisible(current)}");

            current = NativeMethods.GetWindow(current, NativeMethods.GW_HWNDNEXT);
            index++;
        }
    }

    private static bool HasDefView(IntPtr parent) =>
        parent != IntPtr.Zero
        && NativeMethods.FindWindowEx(parent, IntPtr.Zero, "SHELLDLL_DefView", null) != IntPtr.Zero;

    private static string ClassName(IntPtr hwnd)
    {
        var buffer = new StringBuilder(256);
        if (hwnd == IntPtr.Zero || NativeMethods.GetClassName(hwnd, buffer, buffer.Capacity) <= 0)
        {
            return "未知";
        }

        return buffer.ToString();
    }
}
